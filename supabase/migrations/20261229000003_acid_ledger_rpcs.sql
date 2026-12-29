-- Budgely ACID Double-Entry Ledger RPCs
-- All ledger postings and compensating reversals MUST flow through these functions.

CREATE OR REPLACE FUNCTION public.post_journal_entry(
    p_entry_id             UUID,
    p_idempotency_key      UUID,
    p_occurred_at          TIMESTAMPTZ,
    p_memo                 TEXT,
    p_source               TEXT,
    p_external_fingerprint TEXT,
    p_lines                JSONB
)
RETURNS UUID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_user_id          UUID;
    v_existing_entry   RECORD;
    v_line             JSONB;
    v_line_id          UUID;
    v_seen_line_ids    UUID[] := ARRAY[]::UUID[];
    v_account_id       UUID;
    v_account          RECORD;
    v_side             TEXT;
    v_amount_minor     BIGINT;
    v_currency_code    CHAR(3);
    v_currency_exp     SMALLINT;
    v_base_currency    CHAR(3);
    v_base_amount      BIGINT;
    v_fx_rate          NUMERIC(20, 10);
    v_memo             TEXT;
    v_imbalance_record RECORD;
BEGIN
    -- 1. Require authenticated caller
    v_user_id := auth.uid();
    IF v_user_id IS NULL THEN
        RAISE EXCEPTION 'UNAUTHENTICATED: auth.uid() is required'
            USING ERRCODE = '28000';
    END IF;

    IF p_entry_id IS NULL OR p_idempotency_key IS NULL OR p_occurred_at IS NULL THEN
        RAISE EXCEPTION 'INVALID_PAYLOAD: entry_id, idempotency_key, and occurred_at are required'
            USING ERRCODE = '22023';
    END IF;

    -- 2. Reject forged reversal postings via post_journal_entry
    IF p_source IS NULL OR p_source = 'reversal' THEN
        RAISE EXCEPTION 'INVALID_REVERSAL: Reversal entries must be created via reverse_journal_entry'
            USING ERRCODE = '22023';
    END IF;

    IF p_source NOT IN ('manual', 'ocr', 'voice', 'chat', 'shortcut', 'import', 'split') THEN
        RAISE EXCEPTION 'INVALID_SOURCE: Unsupported entry source %', p_source
            USING ERRCODE = '22023';
    END IF;

    v_memo := COALESCE(p_memo, '');
    IF char_length(v_memo) > 500 THEN
        RAISE EXCEPTION 'INVALID_PAYLOAD: memo exceeds 500 characters'
            USING ERRCODE = '22023';
    END IF;

    -- Serialize concurrent retries sharing the same idempotency key
    PERFORM pg_advisory_xact_lock(hashtextextended(p_idempotency_key::text, 0));

    -- 3. Idempotency replay check (strict ownership isolation)
    SELECT id, user_id
    INTO v_existing_entry
    FROM public.journal_entries
    WHERE idempotency_key = p_idempotency_key;

    IF FOUND THEN
        IF v_existing_entry.user_id <> v_user_id THEN
            RAISE EXCEPTION 'IDEMPOTENCY_CONFLICT: idempotency_key already used by another user'
                USING ERRCODE = '23505';
        END IF;
        RETURN v_existing_entry.id;
    END IF;

    -- 4. Reject duplicate entry_id with a different idempotency_key
    IF EXISTS (SELECT 1 FROM public.journal_entries WHERE id = p_entry_id) THEN
        RAISE EXCEPTION 'DUPLICATE_ENTRY_ID: journal entry % already exists', p_entry_id
            USING ERRCODE = '23505';
    END IF;

    -- 5. Require JSON array with at least 2 lines
    IF p_lines IS NULL OR jsonb_typeof(p_lines) <> 'array' OR jsonb_array_length(p_lines) < 2 THEN
        RAISE EXCEPTION 'INSUFFICIENT_LINES: At least 2 journal lines are required'
            USING ERRCODE = '22023';
    END IF;

    -- 6. Validate each line, account ownership/status/currency, FX identity, and uniqueness
    FOR v_line IN SELECT value FROM jsonb_array_elements(p_lines)
    LOOP
        IF jsonb_typeof(v_line) <> 'object' THEN
            RAISE EXCEPTION 'INVALID_PAYLOAD: Each journal line must be a JSON object'
                USING ERRCODE = '22023';
        END IF;

        IF (v_line->>'id') IS NULL
           OR (v_line->>'account_id') IS NULL
           OR (v_line->>'side') IS NULL
           OR (v_line->>'amount_minor') IS NULL
           OR (v_line->>'currency_code') IS NULL
           OR (v_line->>'currency_exponent') IS NULL
           OR (v_line->>'base_currency_code') IS NULL
           OR (v_line->>'base_amount_minor') IS NULL
           OR (v_line->>'fx_rate') IS NULL
        THEN
            RAISE EXCEPTION 'INVALID_PAYLOAD: Missing required field on journal line'
                USING ERRCODE = '22023';
        END IF;

        IF char_length(v_line->>'currency_code') <> 3
           OR char_length(v_line->>'base_currency_code') <> 3
        THEN
            RAISE EXCEPTION 'INVALID_CURRENCY: Currency codes must be exactly 3 characters'
                USING ERRCODE = '22023';
        END IF;

        v_line_id       := (v_line->>'id')::UUID;
        v_account_id    := (v_line->>'account_id')::UUID;
        v_side          := v_line->>'side';
        v_amount_minor  := (v_line->>'amount_minor')::BIGINT;
        v_currency_code := (v_line->>'currency_code')::CHAR(3);
        v_currency_exp  := (v_line->>'currency_exponent')::SMALLINT;
        v_base_currency := (v_line->>'base_currency_code')::CHAR(3);
        v_base_amount   := (v_line->>'base_amount_minor')::BIGINT;
        v_fx_rate       := (v_line->>'fx_rate')::NUMERIC(20, 10);

        IF v_line_id = ANY (v_seen_line_ids) THEN
            RAISE EXCEPTION 'DUPLICATE_LINE_ID: Duplicate line id % in payload', v_line_id
                USING ERRCODE = '23505';
        END IF;
        v_seen_line_ids := array_append(v_seen_line_ids, v_line_id);

        IF v_side NOT IN ('DEBIT', 'CREDIT') THEN
            RAISE EXCEPTION 'INVALID_SIDE: Line side must be DEBIT or CREDIT'
                USING ERRCODE = '22023';
        END IF;

        IF v_amount_minor <= 0 THEN
            RAISE EXCEPTION 'NON_POSITIVE_AMOUNT: amount_minor must be > 0'
                USING ERRCODE = '22023';
        END IF;

        IF v_base_amount <= 0 OR v_fx_rate <= 0 THEN
            RAISE EXCEPTION 'INVALID_FX_SNAPSHOT: base_amount_minor and fx_rate must be > 0'
                USING ERRCODE = '22023';
        END IF;

        IF v_base_currency = v_currency_code AND (v_base_amount <> v_amount_minor OR v_fx_rate <> 1) THEN
            RAISE EXCEPTION 'INVALID_FX_SNAPSHOT: Identity currency requires base_amount_minor = amount_minor and fx_rate = 1'
                USING ERRCODE = '22023';
        END IF;

        SELECT id, user_id, currency_code, currency_exponent, is_archived
        INTO v_account
        FROM public.accounts
        WHERE id = v_account_id
        FOR SHARE;

        IF NOT FOUND THEN
            RAISE EXCEPTION 'UNKNOWN_ACCOUNT: Account % does not exist', v_account_id
                USING ERRCODE = '23503';
        END IF;

        IF v_account.user_id <> v_user_id THEN
            RAISE EXCEPTION 'OWNERSHIP_MISMATCH: Account % does not belong to caller', v_account_id
                USING ERRCODE = '42501';
        END IF;

        IF v_account.is_archived THEN
            RAISE EXCEPTION 'ARCHIVED_ACCOUNT: Cannot post to archived account %', v_account_id
                USING ERRCODE = '22023';
        END IF;

        IF v_account.currency_code <> v_currency_code OR v_account.currency_exponent <> v_currency_exp THEN
            RAISE EXCEPTION 'CURRENCY_MISMATCH: Line currency does not match account %', v_account_id
                USING ERRCODE = '22023';
        END IF;
    END LOOP;

    -- 7a. Zero-sum invariant grouped by transaction currency (NUMERIC accumulator prevents overflow)
    SELECT
        line_currency,
        SUM(CASE WHEN side = 'DEBIT' THEN amount_minor ELSE 0 END) AS total_debit,
        SUM(CASE WHEN side = 'CREDIT' THEN amount_minor ELSE 0 END) AS total_credit
    INTO v_imbalance_record
    FROM (
        SELECT
            (elem->>'currency_code')::CHAR(3) AS line_currency,
            elem->>'side' AS side,
            (elem->>'amount_minor')::NUMERIC AS amount_minor
        FROM jsonb_array_elements(p_lines) AS elem
    ) s
    GROUP BY line_currency
    HAVING SUM(CASE WHEN side = 'DEBIT' THEN amount_minor ELSE 0 END)
        <> SUM(CASE WHEN side = 'CREDIT' THEN amount_minor ELSE 0 END)
    LIMIT 1;

    IF FOUND THEN
        RAISE EXCEPTION 'UNBALANCED_ENTRY: Currency % debits (%) <> credits (%)',
            v_imbalance_record.line_currency,
            v_imbalance_record.total_debit,
            v_imbalance_record.total_credit
            USING ERRCODE = '23514';
    END IF;

    -- 7b. Zero-sum invariant grouped by base currency (NUMERIC accumulator prevents overflow)
    SELECT
        base_currency,
        SUM(CASE WHEN side = 'DEBIT' THEN base_amount_minor ELSE 0 END) AS total_debit,
        SUM(CASE WHEN side = 'CREDIT' THEN base_amount_minor ELSE 0 END) AS total_credit
    INTO v_imbalance_record
    FROM (
        SELECT
            (elem->>'base_currency_code')::CHAR(3) AS base_currency,
            elem->>'side' AS side,
            (elem->>'base_amount_minor')::NUMERIC AS base_amount_minor
        FROM jsonb_array_elements(p_lines) AS elem
    ) s
    GROUP BY base_currency
    HAVING SUM(CASE WHEN side = 'DEBIT' THEN base_amount_minor ELSE 0 END)
        <> SUM(CASE WHEN side = 'CREDIT' THEN base_amount_minor ELSE 0 END)
    LIMIT 1;

    IF FOUND THEN
        RAISE EXCEPTION 'UNBALANCED_BASE_ENTRY: Base currency % debits (%) <> credits (%)',
            v_imbalance_record.base_currency,
            v_imbalance_record.total_debit,
            v_imbalance_record.total_credit
            USING ERRCODE = '23514';
    END IF;

    -- 8. Atomically insert journal entry, lines, and idempotency audit row
    INSERT INTO public.journal_entries (
        id,
        user_id,
        idempotency_key,
        occurred_at,
        posted_at,
        memo,
        source,
        status,
        reversal_of_id,
        external_fingerprint
    ) VALUES (
        p_entry_id,
        v_user_id,
        p_idempotency_key,
        p_occurred_at,
        now(),
        v_memo,
        p_source,
        'posted',
        NULL,
        p_external_fingerprint
    );

    INSERT INTO public.journal_lines (
        id,
        entry_id,
        user_id,
        account_id,
        side,
        amount_minor,
        currency_code,
        currency_exponent,
        base_currency_code,
        base_amount_minor,
        fx_rate
    )
    SELECT
        (elem->>'id')::UUID,
        p_entry_id,
        v_user_id,
        (elem->>'account_id')::UUID,
        elem->>'side',
        (elem->>'amount_minor')::BIGINT,
        (elem->>'currency_code')::CHAR(3),
        (elem->>'currency_exponent')::SMALLINT,
        (elem->>'base_currency_code')::CHAR(3),
        (elem->>'base_amount_minor')::BIGINT,
        (elem->>'fx_rate')::NUMERIC(20, 10)
    FROM jsonb_array_elements(p_lines) AS elem;

    INSERT INTO public.sync_outbox_audit (idempotency_key, user_id, processed_at)
    VALUES (p_idempotency_key, v_user_id, now());

    RETURN p_entry_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.reverse_journal_entry(
    p_entry_id          UUID,
    p_reversal_entry_id UUID,
    p_idempotency_key   UUID,
    p_occurred_at       TIMESTAMPTZ,
    p_memo              TEXT
)
RETURNS UUID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_user_id        UUID;
    v_existing_entry RECORD;
    v_original       RECORD;
    v_memo           TEXT;
BEGIN
    -- 1. Require authenticated caller
    v_user_id := auth.uid();
    IF v_user_id IS NULL THEN
        RAISE EXCEPTION 'UNAUTHENTICATED: auth.uid() is required'
            USING ERRCODE = '28000';
    END IF;

    IF p_entry_id IS NULL OR p_reversal_entry_id IS NULL OR p_idempotency_key IS NULL OR p_occurred_at IS NULL THEN
        RAISE EXCEPTION 'INVALID_PAYLOAD: entry_id, reversal_entry_id, idempotency_key, and occurred_at are required'
            USING ERRCODE = '22023';
    END IF;

    IF p_reversal_entry_id = p_entry_id THEN
        RAISE EXCEPTION 'DUPLICATE_ENTRY_ID: reversal_entry_id must differ from original entry_id'
            USING ERRCODE = '23505';
    END IF;

    v_memo := COALESCE(p_memo, 'Reversal');
    IF char_length(v_memo) > 500 THEN
        RAISE EXCEPTION 'INVALID_PAYLOAD: memo exceeds 500 characters'
            USING ERRCODE = '22023';
    END IF;

    -- Serialize concurrent retries sharing the same idempotency key
    PERFORM pg_advisory_xact_lock(hashtextextended(p_idempotency_key::text, 0));

    -- 2. Idempotency replay check
    SELECT id, user_id, source, reversal_of_id
    INTO v_existing_entry
    FROM public.journal_entries
    WHERE idempotency_key = p_idempotency_key;

    IF FOUND THEN
        IF v_existing_entry.user_id <> v_user_id
           OR v_existing_entry.source <> 'reversal'
           OR v_existing_entry.reversal_of_id IS DISTINCT FROM p_entry_id
        THEN
            RAISE EXCEPTION 'IDEMPOTENCY_CONFLICT: idempotency_key does not match caller reversal'
                USING ERRCODE = '23505';
        END IF;
        RETURN v_existing_entry.id;
    END IF;

    -- 3. Lock and validate original entry
    SELECT id, user_id, status, source
    INTO v_original
    FROM public.journal_entries
    WHERE id = p_entry_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'ENTRY_NOT_FOUND: Journal entry % does not exist', p_entry_id
            USING ERRCODE = 'P0002';
    END IF;

    IF v_original.user_id <> v_user_id THEN
        RAISE EXCEPTION 'OWNERSHIP_MISMATCH: Journal entry % does not belong to caller', p_entry_id
            USING ERRCODE = '42501';
    END IF;

    IF v_original.source = 'reversal' THEN
        RAISE EXCEPTION 'INVALID_REVERSAL: Cannot reverse a reversal entry %', p_entry_id
            USING ERRCODE = '22023';
    END IF;

    IF v_original.status = 'reversed' THEN
        RAISE EXCEPTION 'ALREADY_REVERSED: Journal entry % is already reversed', p_entry_id
            USING ERRCODE = '23514';
    END IF;

    -- 4. Reject duplicate reversal entry id
    IF EXISTS (SELECT 1 FROM public.journal_entries WHERE id = p_reversal_entry_id) THEN
        RAISE EXCEPTION 'DUPLICATE_ENTRY_ID: journal entry % already exists', p_reversal_entry_id
            USING ERRCODE = '23505';
    END IF;

    -- 5. Insert compensating reversal entry, swapped lines, mark original reversed, and audit atomically
    INSERT INTO public.journal_entries (
        id,
        user_id,
        idempotency_key,
        occurred_at,
        posted_at,
        memo,
        source,
        status,
        reversal_of_id,
        external_fingerprint
    ) VALUES (
        p_reversal_entry_id,
        v_user_id,
        p_idempotency_key,
        p_occurred_at,
        now(),
        v_memo,
        'reversal',
        'posted',
        p_entry_id,
        NULL
    );

    INSERT INTO public.journal_lines (
        id,
        entry_id,
        user_id,
        account_id,
        side,
        amount_minor,
        currency_code,
        currency_exponent,
        base_currency_code,
        base_amount_minor,
        fx_rate
    )
    SELECT
        gen_random_uuid(),
        p_reversal_entry_id,
        v_user_id,
        jl.account_id,
        CASE WHEN jl.side = 'DEBIT' THEN 'CREDIT' ELSE 'DEBIT' END,
        jl.amount_minor,
        jl.currency_code,
        jl.currency_exponent,
        jl.base_currency_code,
        jl.base_amount_minor,
        jl.fx_rate
    FROM public.journal_lines jl
    WHERE jl.entry_id = p_entry_id;

    UPDATE public.journal_entries
    SET status = 'reversed'
    WHERE id = p_entry_id;

    INSERT INTO public.sync_outbox_audit (idempotency_key, user_id, processed_at)
    VALUES (p_idempotency_key, v_user_id, now());

    RETURN p_reversal_entry_id;
END;
$$;

REVOKE ALL ON FUNCTION public.post_journal_entry(UUID, UUID, TIMESTAMPTZ, TEXT, TEXT, TEXT, JSONB) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.post_journal_entry(UUID, UUID, TIMESTAMPTZ, TEXT, TEXT, TEXT, JSONB) TO authenticated;

REVOKE ALL ON FUNCTION public.reverse_journal_entry(UUID, UUID, UUID, TIMESTAMPTZ, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.reverse_journal_entry(UUID, UUID, UUID, TIMESTAMPTZ, TEXT) TO authenticated;
