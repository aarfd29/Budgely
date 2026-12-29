-- Budgely Supabase RLS, Immutability, & ACID Ledger RPC Verification Suite
-- Covers all 10 mandatory assertions under postgres:16-alpine.

DO $$
DECLARE
    v_user_a UUID := '11111111-1111-7111-8111-111111111111';
    v_user_b UUID := '22222222-2222-7222-8222-222222222222';
    v_user_c UUID := '33333333-3333-7333-8333-333333333333';

    -- User A accounts
    v_a_bca      UUID := 'a0000000-0000-7000-8000-000000000001';
    v_a_gopay    UUID := 'a0000000-0000-7000-8000-000000000002';
    v_a_food     UUID := 'a0000000-0000-7000-8000-000000000003';
    v_a_fee      UUID := 'a0000000-0000-7000-8000-000000000004';
    v_a_usd_visa UUID := 'a0000000-0000-7000-8000-000000000005';
    v_a_usd_food UUID := 'a0000000-0000-7000-8000-000000000006';
    v_a_budget   UUID := 'a0000000-0000-7000-8000-000000000010';

    -- User B account
    v_b_cash     UUID := 'b0000000-0000-7000-8000-000000000001';
    v_b_food     UUID := 'b0000000-0000-7000-8000-000000000002';

    -- Entry & idempotency UUIDs
    v_entry_exp       UUID := 'e0000000-0000-7000-8000-000000000001';
    v_key_exp         UUID := 'f0000000-0000-7000-8000-000000000001';
    v_entry_xfer      UUID := 'e0000000-0000-7000-8000-000000000002';
    v_key_xfer        UUID := 'f0000000-0000-7000-8000-000000000002';
    v_entry_fx        UUID := 'e0000000-0000-7000-8000-000000000003';
    v_key_fx          UUID := 'f0000000-0000-7000-8000-000000000003';
    v_rev_entry_exp   UUID := 'e0000000-0000-7000-8000-000000000099';
    v_rev_key_exp     UUID := 'f0000000-0000-7000-8000-000000000099';

    -- Shared split IDs
    v_split_group     UUID := 'd0000000-0000-7000-8000-000000000001';
    v_split_part_a    UUID := 'd0000000-0000-7000-8000-000000000002';
    v_split_part_b    UUID := 'd0000000-0000-7000-8000-000000000003';

    v_returned_id     UUID;
    v_count           BIGINT;
    v_failed          BOOLEAN;
    v_status          TEXT;
    v_debit_sum       NUMERIC;
    v_credit_sum      NUMERIC;
    v_tbl             TEXT;
    v_expected_tables TEXT[] := ARRAY[
        'accounts', 'journal_entries', 'journal_lines',
        'budgets', 'savings_goals', 'recurring_bills',
        'split_groups', 'split_participants', 'sync_outbox_audit',
        'virtual_cards'
    ];
BEGIN
    -- Seed mock auth users
    INSERT INTO auth.users (id) VALUES (v_user_a), (v_user_b), (v_user_c)
    ON CONFLICT (id) DO NOTHING;

    -- =========================================================================
    -- Assertion 1: All 10 tables have relrowsecurity = true
    -- =========================================================================
    FOREACH v_tbl IN ARRAY v_expected_tables LOOP
        SELECT COUNT(*) INTO v_count
        FROM pg_class c
        JOIN pg_namespace n ON n.oid = c.relnamespace
        WHERE n.nspname = 'public'
          AND c.relname = v_tbl
          AND c.relrowsecurity = true;

        IF v_count <> 1 THEN
            RAISE EXCEPTION 'FAIL [1]: Table public.% does not have RLS enabled', v_tbl;
        END IF;
    END LOOP;
    RAISE NOTICE 'PASS [1]: All 10 tables have RLS enabled.';

    -- =========================================================================
    -- Assertion 2: Zero USING (true) or WITH CHECK (true) policies in public
    -- =========================================================================
    SELECT COUNT(*) INTO v_count
    FROM pg_policies
    WHERE schemaname = 'public'
      AND (btrim(COALESCE(qual, '')) = 'true' OR btrim(COALESCE(with_check, '')) = 'true');

    IF v_count <> 0 THEN
        RAISE EXCEPTION 'FAIL [2]: Found % permissive true policies in public schema', v_count;
    END IF;
    RAISE NOTICE 'PASS [2]: Zero permissive true policies found.';

    -- =========================================================================
    -- Assertion 3: User A creates accounts and posts expense, transfer+fee, FX
    -- =========================================================================
    PERFORM set_config('request.jwt.claim.sub', v_user_a::text, true);
    SET LOCAL ROLE authenticated;

    INSERT INTO public.accounts (id, user_id, name, type, subtype, currency_code, currency_exponent)
    VALUES
        (v_a_bca,      v_user_a, 'BCA Checking', 'ASSET',     'bank',       'IDR', 0),
        (v_a_gopay,    v_user_a, 'GoPay',        'ASSET',     'ewallet',    'IDR', 0),
        (v_a_food,     v_user_a, 'Food',         'EXPENSE',   'food',       'IDR', 0),
        (v_a_fee,      v_user_a, 'Transfer Fee', 'EXPENSE',   'transferFee','IDR', 0),
        (v_a_usd_visa, v_user_a, 'USD Visa',     'LIABILITY', 'creditCard', 'USD', 2),
        (v_a_usd_food, v_user_a, 'USD Food',     'EXPENSE',   'food',       'USD', 2);

    INSERT INTO public.budgets (id, user_id, category_account_id, period, limit_minor, currency_code)
    VALUES (v_a_budget, v_user_a, v_a_food, 'monthly', 2000000, 'IDR');

    -- Expense: Kopi Rp 35.000 via GoPay
    v_returned_id := public.post_journal_entry(
        v_entry_exp,
        v_key_exp,
        '2026-12-29T10:00:00Z'::timestamptz,
        'Kopi susu',
        'manual',
        'fp-kopi-1',
        jsonb_build_array(
            jsonb_build_object(
                'id', '01000000-0000-7000-8000-000000000001',
                'account_id', v_a_food, 'side', 'DEBIT',
                'amount_minor', 35000, 'currency_code', 'IDR', 'currency_exponent', 0,
                'base_currency_code', 'IDR', 'base_amount_minor', 35000, 'fx_rate', 1
            ),
            jsonb_build_object(
                'id', '01000000-0000-7000-8000-000000000002',
                'account_id', v_a_gopay, 'side', 'CREDIT',
                'amount_minor', 35000, 'currency_code', 'IDR', 'currency_exponent', 0,
                'base_currency_code', 'IDR', 'base_amount_minor', 35000, 'fx_rate', 1
            )
        )
    );
    IF v_returned_id <> v_entry_exp THEN
        RAISE EXCEPTION 'FAIL [3]: Expense entry id mismatch';
    END IF;

    -- Transfer + fee: Top-up GoPay Rp 500.000 from BCA, fee Rp 1.000
    v_returned_id := public.post_journal_entry(
        v_entry_xfer,
        v_key_xfer,
        '2026-12-29T10:05:00Z'::timestamptz,
        'Top-up GoPay',
        'manual',
        NULL,
        jsonb_build_array(
            jsonb_build_object(
                'id', '01000000-0000-7000-8000-000000000003',
                'account_id', v_a_gopay, 'side', 'DEBIT',
                'amount_minor', 500000, 'currency_code', 'IDR', 'currency_exponent', 0,
                'base_currency_code', 'IDR', 'base_amount_minor', 500000, 'fx_rate', 1
            ),
            jsonb_build_object(
                'id', '01000000-0000-7000-8000-000000000004',
                'account_id', v_a_fee, 'side', 'DEBIT',
                'amount_minor', 1000, 'currency_code', 'IDR', 'currency_exponent', 0,
                'base_currency_code', 'IDR', 'base_amount_minor', 1000, 'fx_rate', 1
            ),
            jsonb_build_object(
                'id', '01000000-0000-7000-8000-000000000005',
                'account_id', v_a_bca, 'side', 'CREDIT',
                'amount_minor', 501000, 'currency_code', 'IDR', 'currency_exponent', 0,
                'base_currency_code', 'IDR', 'base_amount_minor', 501000, 'fx_rate', 1
            )
        )
    );
    IF v_returned_id <> v_entry_xfer THEN
        RAISE EXCEPTION 'FAIL [3]: Transfer entry id mismatch';
    END IF;

    -- Multi-currency FX entry: $10 USD coffee via Visa, base IDR 160.000
    v_returned_id := public.post_journal_entry(
        v_entry_fx,
        v_key_fx,
        '2026-12-29T10:10:00Z'::timestamptz,
        'USD coffee',
        'manual',
        NULL,
        jsonb_build_array(
            jsonb_build_object(
                'id', '01000000-0000-7000-8000-000000000006',
                'account_id', v_a_usd_food, 'side', 'DEBIT',
                'amount_minor', 1000, 'currency_code', 'USD', 'currency_exponent', 2,
                'base_currency_code', 'IDR', 'base_amount_minor', 160000, 'fx_rate', 16000.0
            ),
            jsonb_build_object(
                'id', '01000000-0000-7000-8000-000000000007',
                'account_id', v_a_usd_visa, 'side', 'CREDIT',
                'amount_minor', 1000, 'currency_code', 'USD', 'currency_exponent', 2,
                'base_currency_code', 'IDR', 'base_amount_minor', 160000, 'fx_rate', 16000.0
            )
        )
    );
    IF v_returned_id <> v_entry_fx THEN
        RAISE EXCEPTION 'FAIL [3]: FX entry id mismatch';
    END IF;
    RAISE NOTICE 'PASS [3]: Expense, transfer+fee, and FX entries posted.';

    -- =========================================================================
    -- Assertion 4: Idempotency replay by A succeeds; same key by B conflicts
    -- =========================================================================
    v_returned_id := public.post_journal_entry(
        gen_random_uuid(),
        v_key_exp,
        '2026-12-29T10:00:00Z'::timestamptz,
        'Kopi susu retry',
        'manual',
        'fp-kopi-1',
        jsonb_build_array(
            jsonb_build_object(
                'id', gen_random_uuid(),
                'account_id', v_a_food, 'side', 'DEBIT',
                'amount_minor', 35000, 'currency_code', 'IDR', 'currency_exponent', 0,
                'base_currency_code', 'IDR', 'base_amount_minor', 35000, 'fx_rate', 1
            ),
            jsonb_build_object(
                'id', gen_random_uuid(),
                'account_id', v_a_gopay, 'side', 'CREDIT',
                'amount_minor', 35000, 'currency_code', 'IDR', 'currency_exponent', 0,
                'base_currency_code', 'IDR', 'base_amount_minor', 35000, 'fx_rate', 1
            )
        )
    );
    IF v_returned_id <> v_entry_exp THEN
        RAISE EXCEPTION 'FAIL [4]: Idempotency replay returned wrong id %', v_returned_id;
    END IF;

    SELECT COUNT(*) INTO v_count FROM public.journal_entries;
    IF v_count <> 3 THEN
        RAISE EXCEPTION 'FAIL [4]: Expected 3 journal entries after replay, got %', v_count;
    END IF;

    -- Switch to User B and verify cross-tenant idempotency conflict
    RESET ROLE;
    PERFORM set_config('request.jwt.claim.sub', v_user_b::text, true);
    SET LOCAL ROLE authenticated;

    INSERT INTO public.accounts (id, user_id, name, type, subtype, currency_code, currency_exponent)
    VALUES
        (v_b_cash, v_user_b, 'Cash B', 'ASSET',   'cash', 'IDR', 0),
        (v_b_food, v_user_b, 'Food B', 'EXPENSE', 'food', 'IDR', 0);

    v_failed := false;
    BEGIN
        PERFORM public.post_journal_entry(
            gen_random_uuid(),
            v_key_exp,
            '2026-12-29T10:00:00Z'::timestamptz,
            'Hijack attempt',
            'manual',
            NULL,
            jsonb_build_array(
                jsonb_build_object(
                    'id', gen_random_uuid(),
                    'account_id', v_b_food, 'side', 'DEBIT',
                    'amount_minor', 1000, 'currency_code', 'IDR', 'currency_exponent', 0,
                    'base_currency_code', 'IDR', 'base_amount_minor', 1000, 'fx_rate', 1
                ),
                jsonb_build_object(
                    'id', gen_random_uuid(),
                    'account_id', v_b_cash, 'side', 'CREDIT',
                    'amount_minor', 1000, 'currency_code', 'IDR', 'currency_exponent', 0,
                    'base_currency_code', 'IDR', 'base_amount_minor', 1000, 'fx_rate', 1
                )
            )
        );
    EXCEPTION WHEN OTHERS THEN
        IF SQLERRM LIKE '%IDEMPOTENCY_CONFLICT%' THEN
            v_failed := true;
        ELSE
            RAISE EXCEPTION 'FAIL [4]: Unexpected error on cross-tenant replay: %', SQLERRM;
        END IF;
    END;
    IF NOT v_failed THEN
        RAISE EXCEPTION 'FAIL [4]: Cross-tenant idempotency conflict did not raise';
    END IF;
    RAISE NOTICE 'PASS [4]: Idempotency replay & cross-tenant conflict verified.';

    -- =========================================================================
    -- Assertion 5: Duplicate entry_id with different idempotency_key rejected
    -- =========================================================================
    RESET ROLE;
    PERFORM set_config('request.jwt.claim.sub', v_user_a::text, true);
    SET LOCAL ROLE authenticated;

    v_failed := false;
    BEGIN
        PERFORM public.post_journal_entry(
            v_entry_exp,
            gen_random_uuid(),
            '2026-12-29T10:00:00Z'::timestamptz,
            'Dup entry id',
            'manual',
            NULL,
            jsonb_build_array(
                jsonb_build_object(
                    'id', gen_random_uuid(),
                    'account_id', v_a_food, 'side', 'DEBIT',
                    'amount_minor', 1000, 'currency_code', 'IDR', 'currency_exponent', 0,
                    'base_currency_code', 'IDR', 'base_amount_minor', 1000, 'fx_rate', 1
                ),
                jsonb_build_object(
                    'id', gen_random_uuid(),
                    'account_id', v_a_gopay, 'side', 'CREDIT',
                    'amount_minor', 1000, 'currency_code', 'IDR', 'currency_exponent', 0,
                    'base_currency_code', 'IDR', 'base_amount_minor', 1000, 'fx_rate', 1
                )
            )
        );
    EXCEPTION WHEN OTHERS THEN
        IF SQLERRM LIKE '%DUPLICATE_ENTRY_ID%' THEN
            v_failed := true;
        ELSE
            RAISE EXCEPTION 'FAIL [5]: Unexpected error on duplicate entry_id: %', SQLERRM;
        END IF;
    END;
    IF NOT v_failed THEN
        RAISE EXCEPTION 'FAIL [5]: Duplicate entry_id did not raise';
    END IF;
    RAISE NOTICE 'PASS [5]: Duplicate entry_id rejected.';

    -- =========================================================================
    -- Assertion 6: Unbalanced, FX mismatch, FX base imbalance, forged reversal, cross-user account
    -- =========================================================================
    -- 6a. Unbalanced entry
    v_failed := false;
    BEGIN
        PERFORM public.post_journal_entry(
            gen_random_uuid(), gen_random_uuid(), now(), 'Unbalanced', 'manual', NULL,
            jsonb_build_array(
                jsonb_build_object('id', gen_random_uuid(), 'account_id', v_a_food, 'side', 'DEBIT', 'amount_minor', 35000, 'currency_code', 'IDR', 'currency_exponent', 0, 'base_currency_code', 'IDR', 'base_amount_minor', 35000, 'fx_rate', 1),
                jsonb_build_object('id', gen_random_uuid(), 'account_id', v_a_gopay, 'side', 'CREDIT', 'amount_minor', 34000, 'currency_code', 'IDR', 'currency_exponent', 0, 'base_currency_code', 'IDR', 'base_amount_minor', 34000, 'fx_rate', 1)
            )
        );
    EXCEPTION WHEN OTHERS THEN
        IF SQLERRM LIKE '%UNBALANCED_ENTRY%' THEN v_failed := true; END IF;
    END;
    IF NOT v_failed THEN RAISE EXCEPTION 'FAIL [6a]: Unbalanced entry was not rejected'; END IF;

    -- 6b. FX identity mismatch (base_currency == currency but fx_rate != 1)
    v_failed := false;
    BEGIN
        PERFORM public.post_journal_entry(
            gen_random_uuid(), gen_random_uuid(), now(), 'Bad identity FX', 'manual', NULL,
            jsonb_build_array(
                jsonb_build_object('id', gen_random_uuid(), 'account_id', v_a_food, 'side', 'DEBIT', 'amount_minor', 1000, 'currency_code', 'IDR', 'currency_exponent', 0, 'base_currency_code', 'IDR', 'base_amount_minor', 1000, 'fx_rate', 2),
                jsonb_build_object('id', gen_random_uuid(), 'account_id', v_a_gopay, 'side', 'CREDIT', 'amount_minor', 1000, 'currency_code', 'IDR', 'currency_exponent', 0, 'base_currency_code', 'IDR', 'base_amount_minor', 1000, 'fx_rate', 1)
            )
        );
    EXCEPTION WHEN OTHERS THEN
        IF SQLERRM LIKE '%INVALID_FX_SNAPSHOT%' THEN v_failed := true; END IF;
    END;
    IF NOT v_failed THEN RAISE EXCEPTION 'FAIL [6b]: Identity FX mismatch was not rejected'; END IF;

    -- 6c. FX base-currency imbalance (transaction currency USD balanced, base IDR unbalanced)
    v_failed := false;
    BEGIN
        PERFORM public.post_journal_entry(
            gen_random_uuid(), gen_random_uuid(), now(), 'Base imbalance', 'manual', NULL,
            jsonb_build_array(
                jsonb_build_object('id', gen_random_uuid(), 'account_id', v_a_usd_food, 'side', 'DEBIT', 'amount_minor', 1000, 'currency_code', 'USD', 'currency_exponent', 2, 'base_currency_code', 'IDR', 'base_amount_minor', 160000, 'fx_rate', 16000.0),
                jsonb_build_object('id', gen_random_uuid(), 'account_id', v_a_usd_visa, 'side', 'CREDIT', 'amount_minor', 1000, 'currency_code', 'USD', 'currency_exponent', 2, 'base_currency_code', 'IDR', 'base_amount_minor', 159000, 'fx_rate', 15900.0)
            )
        );
    EXCEPTION WHEN OTHERS THEN
        IF SQLERRM LIKE '%UNBALANCED_BASE_ENTRY%' THEN v_failed := true; END IF;
    END;
    IF NOT v_failed THEN RAISE EXCEPTION 'FAIL [6c]: FX base-currency imbalance was not rejected'; END IF;

    -- 6d. Forged source = 'reversal'
    v_failed := false;
    BEGIN
        PERFORM public.post_journal_entry(
            gen_random_uuid(), gen_random_uuid(), now(), 'Forged reversal', 'reversal', NULL,
            jsonb_build_array(
                jsonb_build_object('id', gen_random_uuid(), 'account_id', v_a_food, 'side', 'DEBIT', 'amount_minor', 1000, 'currency_code', 'IDR', 'currency_exponent', 0, 'base_currency_code', 'IDR', 'base_amount_minor', 1000, 'fx_rate', 1),
                jsonb_build_object('id', gen_random_uuid(), 'account_id', v_a_gopay, 'side', 'CREDIT', 'amount_minor', 1000, 'currency_code', 'IDR', 'currency_exponent', 0, 'base_currency_code', 'IDR', 'base_amount_minor', 1000, 'fx_rate', 1)
            )
        );
    EXCEPTION WHEN OTHERS THEN
        IF SQLERRM LIKE '%INVALID_REVERSAL%' THEN v_failed := true; END IF;
    END;
    IF NOT v_failed THEN RAISE EXCEPTION 'FAIL [6d]: Forged reversal was not rejected'; END IF;

    -- 6e. Cross-user account access
    v_failed := false;
    BEGIN
        PERFORM public.post_journal_entry(
            gen_random_uuid(), gen_random_uuid(), now(), 'Cross user', 'manual', NULL,
            jsonb_build_array(
                jsonb_build_object('id', gen_random_uuid(), 'account_id', v_a_food, 'side', 'DEBIT', 'amount_minor', 1000, 'currency_code', 'IDR', 'currency_exponent', 0, 'base_currency_code', 'IDR', 'base_amount_minor', 1000, 'fx_rate', 1),
                jsonb_build_object('id', gen_random_uuid(), 'account_id', v_b_cash, 'side', 'CREDIT', 'amount_minor', 1000, 'currency_code', 'IDR', 'currency_exponent', 0, 'base_currency_code', 'IDR', 'base_amount_minor', 1000, 'fx_rate', 1)
            )
        );
    EXCEPTION WHEN OTHERS THEN
        IF SQLERRM LIKE '%OWNERSHIP_MISMATCH%' THEN v_failed := true; END IF;
    END;
    IF NOT v_failed THEN RAISE EXCEPTION 'FAIL [6e]: Cross-user account posting was not rejected'; END IF;
    RAISE NOTICE 'PASS [6]: All invalid ledger postings rejected.';

    -- =========================================================================
    -- Assertion 7: Direct INSERT/UPDATE/DELETE on journal_lines & journal_entries fail
    -- =========================================================================
    v_failed := false;
    BEGIN
        INSERT INTO public.journal_entries (id, user_id, idempotency_key, occurred_at, memo, source, status)
        VALUES (gen_random_uuid(), v_user_a, gen_random_uuid(), now(), 'Direct', 'manual', 'posted');
    EXCEPTION WHEN insufficient_privilege THEN
        v_failed := true;
    END;
    IF NOT v_failed THEN RAISE EXCEPTION 'FAIL [7a]: Direct INSERT into journal_entries succeeded'; END IF;

    v_failed := false;
    BEGIN
        UPDATE public.journal_entries SET memo = 'Tampered' WHERE id = v_entry_exp;
    EXCEPTION WHEN insufficient_privilege THEN
        v_failed := true;
    END;
    IF NOT v_failed THEN RAISE EXCEPTION 'FAIL [7b]: Direct UPDATE on journal_entries succeeded'; END IF;

    v_failed := false;
    BEGIN
        DELETE FROM public.journal_entries WHERE id = v_entry_exp;
    EXCEPTION WHEN insufficient_privilege THEN
        v_failed := true;
    END;
    IF NOT v_failed THEN RAISE EXCEPTION 'FAIL [7c]: Direct DELETE on journal_entries succeeded'; END IF;

    v_failed := false;
    BEGIN
        INSERT INTO public.journal_lines (id, entry_id, user_id, account_id, side, amount_minor, currency_code, currency_exponent, base_currency_code, base_amount_minor, fx_rate)
        VALUES (gen_random_uuid(), v_entry_exp, v_user_a, v_a_food, 'DEBIT', 100, 'IDR', 0, 'IDR', 100, 1);
    EXCEPTION WHEN insufficient_privilege THEN
        v_failed := true;
    END;
    IF NOT v_failed THEN RAISE EXCEPTION 'FAIL [7d]: Direct INSERT into journal_lines succeeded'; END IF;

    v_failed := false;
    BEGIN
        UPDATE public.journal_lines SET amount_minor = 1 WHERE entry_id = v_entry_exp;
    EXCEPTION WHEN insufficient_privilege THEN
        v_failed := true;
    END;
    IF NOT v_failed THEN RAISE EXCEPTION 'FAIL [7e]: Direct UPDATE on journal_lines succeeded'; END IF;

    v_failed := false;
    BEGIN
        DELETE FROM public.journal_lines WHERE entry_id = v_entry_exp;
    EXCEPTION WHEN insufficient_privilege THEN
        v_failed := true;
    END;
    IF NOT v_failed THEN RAISE EXCEPTION 'FAIL [7f]: Direct DELETE on journal_lines succeeded'; END IF;
    RAISE NOTICE 'PASS [7]: Direct DML on journal_entries and journal_lines forbidden.';

    -- =========================================================================
    -- Assertion 8: RLS isolation — User B sees 0 rows of User A's data
    -- =========================================================================
    RESET ROLE;
    PERFORM set_config('request.jwt.claim.sub', v_user_b::text, true);
    SET LOCAL ROLE authenticated;

    SELECT COUNT(*) INTO v_count FROM public.accounts WHERE user_id = v_user_a;
    IF v_count <> 0 THEN RAISE EXCEPTION 'FAIL [8]: User B saw % of User A accounts', v_count; END IF;

    SELECT COUNT(*) INTO v_count FROM public.journal_entries WHERE user_id = v_user_a;
    IF v_count <> 0 THEN RAISE EXCEPTION 'FAIL [8]: User B saw % of User A journal_entries', v_count; END IF;

    SELECT COUNT(*) INTO v_count FROM public.journal_lines WHERE user_id = v_user_a;
    IF v_count <> 0 THEN RAISE EXCEPTION 'FAIL [8]: User B saw % of User A journal_lines', v_count; END IF;

    SELECT COUNT(*) INTO v_count FROM public.budgets WHERE user_id = v_user_a;
    IF v_count <> 0 THEN RAISE EXCEPTION 'FAIL [8]: User B saw % of User A budgets', v_count; END IF;

    SELECT COUNT(*) INTO v_count FROM public.sync_outbox_audit WHERE user_id = v_user_a;
    IF v_count <> 0 THEN RAISE EXCEPTION 'FAIL [8]: User B saw % of User A sync_outbox_audit', v_count; END IF;
    RAISE NOTICE 'PASS [8]: Complete RLS isolation verified for User B.';

    -- =========================================================================
    -- Assertion 9: Shared split_groups / split_participants without recursion
    -- =========================================================================
    RESET ROLE;
    PERFORM set_config('request.jwt.claim.sub', v_user_a::text, true);
    SET LOCAL ROLE authenticated;

    INSERT INTO public.split_groups (id, owner_user_id, title, source_entry_id, split_mode, total_minor, currency_code)
    VALUES (v_split_group, v_user_a, 'Dinner', v_entry_exp, 'equal', 200000, 'IDR');

    INSERT INTO public.split_participants (id, split_group_id, user_id, display_name, owed_minor, settled_minor, status)
    VALUES
        (v_split_part_a, v_split_group, v_user_a, 'Alice', 100000, 100000, 'settled'),
        (v_split_part_b, v_split_group, v_user_b, 'Budi',  100000, 0,      'pending');

    -- User B (participant) CAN read shared group and own participant row without recursion
    RESET ROLE;
    PERFORM set_config('request.jwt.claim.sub', v_user_b::text, true);
    SET LOCAL ROLE authenticated;

    SELECT COUNT(*) INTO v_count FROM public.split_groups WHERE id = v_split_group;
    IF v_count <> 1 THEN RAISE EXCEPTION 'FAIL [9]: Participant B expected 1 split_group, got %', v_count; END IF;

    SELECT COUNT(*) INTO v_count FROM public.split_participants WHERE split_group_id = v_split_group;
    IF v_count <> 1 THEN RAISE EXCEPTION 'FAIL [9]: Participant B expected 1 own participant row, got %', v_count; END IF;

    -- User C (outsider) sees 0 rows
    RESET ROLE;
    PERFORM set_config('request.jwt.claim.sub', v_user_c::text, true);
    SET LOCAL ROLE authenticated;

    SELECT COUNT(*) INTO v_count FROM public.split_groups WHERE id = v_split_group;
    IF v_count <> 0 THEN RAISE EXCEPTION 'FAIL [9]: Outsider C saw % split_groups', v_count; END IF;

    SELECT COUNT(*) INTO v_count FROM public.split_participants WHERE split_group_id = v_split_group;
    IF v_count <> 0 THEN RAISE EXCEPTION 'FAIL [9]: Outsider C saw % split_participants', v_count; END IF;
    RAISE NOTICE 'PASS [9]: Shared split tables recursion-safe RLS verified.';

    -- =========================================================================
    -- Assertion 10: reverse_journal_entry & accounts immutability trigger
    -- =========================================================================
    RESET ROLE;
    PERFORM set_config('request.jwt.claim.sub', v_user_a::text, true);
    SET LOCAL ROLE authenticated;

    v_returned_id := public.reverse_journal_entry(
        v_entry_exp,
        v_rev_entry_exp,
        v_rev_key_exp,
        '2026-12-29T11:00:00Z'::timestamptz,
        'Cancel kopi'
    );
    IF v_returned_id <> v_rev_entry_exp THEN
        RAISE EXCEPTION 'FAIL [10]: Reversal returned wrong id';
    END IF;

    SELECT status INTO v_status FROM public.journal_entries WHERE id = v_entry_exp;
    IF v_status <> 'reversed' THEN
        RAISE EXCEPTION 'FAIL [10]: Original entry status expected reversed, got %', v_status;
    END IF;

    -- Verify original lines untouched and combined net is zero per account/side
    SELECT
        SUM(CASE WHEN side = 'DEBIT' THEN amount_minor ELSE 0 END),
        SUM(CASE WHEN side = 'CREDIT' THEN amount_minor ELSE 0 END)
    INTO v_debit_sum, v_credit_sum
    FROM public.journal_lines
    WHERE entry_id IN (v_entry_exp, v_rev_entry_exp)
      AND account_id = v_a_food;

    IF v_debit_sum <> 35000 OR v_credit_sum <> 35000 THEN
        RAISE EXCEPTION 'FAIL [10]: Expected 35000 debit & 35000 credit on food after reversal, got % / %', v_debit_sum, v_credit_sum;
    END IF;

    -- Idempotent replay of reversal returns existing reversal id
    v_returned_id := public.reverse_journal_entry(
        v_entry_exp,
        gen_random_uuid(),
        v_rev_key_exp,
        '2026-12-29T11:00:00Z'::timestamptz,
        'Cancel kopi replay'
    );
    IF v_returned_id <> v_rev_entry_exp THEN
        RAISE EXCEPTION 'FAIL [10]: Reversal replay returned wrong id';
    END IF;

    -- Reject double-reversal
    v_failed := false;
    BEGIN
        PERFORM public.reverse_journal_entry(v_entry_exp, gen_random_uuid(), gen_random_uuid(), now(), 'Double reverse');
    EXCEPTION WHEN OTHERS THEN
        IF SQLERRM LIKE '%ALREADY_REVERSED%' THEN v_failed := true; END IF;
    END;
    IF NOT v_failed THEN RAISE EXCEPTION 'FAIL [10]: Double reversal was not rejected'; END IF;

    -- Reject reverse-of-reversal
    v_failed := false;
    BEGIN
        PERFORM public.reverse_journal_entry(v_rev_entry_exp, gen_random_uuid(), gen_random_uuid(), now(), 'Reverse reversal');
    EXCEPTION WHEN OTHERS THEN
        IF SQLERRM LIKE '%INVALID_REVERSAL%' THEN v_failed := true; END IF;
    END;
    IF NOT v_failed THEN RAISE EXCEPTION 'FAIL [10]: Reverse-of-reversal was not rejected'; END IF;

    -- Accounts immutability trigger blocks changing currency_code/type after posting
    v_failed := false;
    BEGIN
        UPDATE public.accounts SET currency_code = 'USD' WHERE id = v_a_food;
    EXCEPTION WHEN OTHERS THEN
        IF SQLERRM LIKE '%ACCOUNT_IMMUTABLE%' THEN v_failed := true; END IF;
    END;
    IF NOT v_failed THEN RAISE EXCEPTION 'FAIL [10]: Changing currency_code on referenced account was allowed'; END IF;

    v_failed := false;
    BEGIN
        UPDATE public.accounts SET type = 'ASSET' WHERE id = v_a_food;
    EXCEPTION WHEN OTHERS THEN
        IF SQLERRM LIKE '%ACCOUNT_IMMUTABLE%' THEN v_failed := true; END IF;
    END;
    IF NOT v_failed THEN RAISE EXCEPTION 'FAIL [10]: Changing type on referenced account was allowed'; END IF;

    -- Non-accounting metadata update (name) IS allowed
    UPDATE public.accounts SET name = 'Food & Drinks' WHERE id = v_a_food;

    -- Split participant settled_minor <= owed_minor check
    v_failed := false;
    BEGIN
        UPDATE public.split_participants SET settled_minor = 150000 WHERE id = v_split_part_b;
    EXCEPTION WHEN check_violation THEN
        v_failed := true;
    END;
    IF NOT v_failed THEN RAISE EXCEPTION 'FAIL [10]: settled_minor > owed_minor was allowed'; END IF;

    RESET ROLE;
    RAISE NOTICE 'PASS [10]: Reversal, idempotency, immutability trigger, and split constraint verified.';

    -- =========================================================================
    -- Assertion 11: Cross-tenant FK ownership guards & strict 3-char currency
    -- =========================================================================
    PERFORM set_config('request.jwt.claim.sub', v_user_a::text, true);
    SET LOCAL ROLE authenticated;

    -- 11a. 4-char currency code 'IDRX' rejected (not truncated to 'IDR')
    v_failed := false;
    BEGIN
        PERFORM public.post_journal_entry(
            gen_random_uuid(), gen_random_uuid(), now(), 'Bad currency len', 'manual', NULL,
            jsonb_build_array(
                jsonb_build_object('id', gen_random_uuid(), 'account_id', v_a_food, 'side', 'DEBIT', 'amount_minor', 1000, 'currency_code', 'IDRX', 'currency_exponent', 0, 'base_currency_code', 'IDR', 'base_amount_minor', 1000, 'fx_rate', 1),
                jsonb_build_object('id', gen_random_uuid(), 'account_id', v_a_gopay, 'side', 'CREDIT', 'amount_minor', 1000, 'currency_code', 'IDR', 'currency_exponent', 0, 'base_currency_code', 'IDR', 'base_amount_minor', 1000, 'fx_rate', 1)
            )
        );
    EXCEPTION WHEN OTHERS THEN
        IF SQLERRM LIKE '%INVALID_CURRENCY%' THEN v_failed := true; END IF;
    END;
    IF NOT v_failed THEN RAISE EXCEPTION 'FAIL [11a]: 4-char currency code IDRX was not rejected'; END IF;

    -- 11b. Cross-tenant budgets.category_account_id rejected
    v_failed := false;
    BEGIN
        INSERT INTO public.budgets (id, user_id, category_account_id, period, limit_minor, currency_code)
        VALUES (gen_random_uuid(), v_user_a, v_b_food, 'monthly', 500000, 'IDR');
    EXCEPTION WHEN OTHERS THEN
        IF SQLERRM LIKE '%OWNERSHIP_MISMATCH%' THEN v_failed := true; END IF;
    END;
    IF NOT v_failed THEN RAISE EXCEPTION 'FAIL [11b]: Cross-tenant budget account link was allowed'; END IF;

    -- 11c. Cross-tenant savings_goals.linked_account_id rejected
    v_failed := false;
    BEGIN
        INSERT INTO public.savings_goals (id, user_id, linked_account_id, name, target_minor, currency_code)
        VALUES (gen_random_uuid(), v_user_a, v_b_cash, 'Hijacked Goal', 1000000, 'IDR');
    EXCEPTION WHEN OTHERS THEN
        IF SQLERRM LIKE '%OWNERSHIP_MISMATCH%' THEN v_failed := true; END IF;
    END;
    IF NOT v_failed THEN RAISE EXCEPTION 'FAIL [11c]: Cross-tenant savings goal account link was allowed'; END IF;

    -- 11d. Cross-tenant recurring_bills.source_account_id rejected
    v_failed := false;
    BEGIN
        INSERT INTO public.recurring_bills (id, user_id, title, amount_minor, currency_code, category_account_id, source_account_id, rrule, next_due_at)
        VALUES (gen_random_uuid(), v_user_a, 'Hijacked Bill', 100000, 'IDR', v_a_food, v_b_cash, 'FREQ=MONTHLY', now());
    EXCEPTION WHEN OTHERS THEN
        IF SQLERRM LIKE '%OWNERSHIP_MISMATCH%' THEN v_failed := true; END IF;
    END;
    IF NOT v_failed THEN RAISE EXCEPTION 'FAIL [11d]: Cross-tenant recurring bill account link was allowed'; END IF;

    -- 11e. Cross-tenant split_groups.source_entry_id rejected
    RESET ROLE;
    PERFORM set_config('request.jwt.claim.sub', v_user_b::text, true);
    SET LOCAL ROLE authenticated;

    v_failed := false;
    BEGIN
        INSERT INTO public.split_groups (id, owner_user_id, title, source_entry_id, split_mode, total_minor, currency_code)
        VALUES (gen_random_uuid(), v_user_b, 'Hijacked Split', v_entry_exp, 'equal', 35000, 'IDR');
    EXCEPTION WHEN OTHERS THEN
        IF SQLERRM LIKE '%OWNERSHIP_MISMATCH%' THEN v_failed := true; END IF;
    END;
    IF NOT v_failed THEN RAISE EXCEPTION 'FAIL [11e]: Cross-tenant split group entry link was allowed'; END IF;

    RESET ROLE;
    RAISE NOTICE 'PASS [11]: Cross-tenant FK ownership guards and 3-char currency check verified.';

    -- =========================================================================
    -- Assertion 12: Virtual Card Vault RLS, ownership trigger, constraints & no PAN/CVV
    -- =========================================================================
    -- 12a. Verify ZERO PAN/CVV/CVC columns exist in public.virtual_cards
    SELECT COUNT(*) INTO v_count
    FROM information_schema.columns
    WHERE table_schema = 'public'
      AND table_name = 'virtual_cards'
      AND lower(column_name) IN ('pan', 'cvv', 'cvc', 'full_number', 'card_number');

    IF v_count <> 0 THEN
        RAISE EXCEPTION 'FAIL [12a]: Forbidden sensitive column detected on public.virtual_cards';
    END IF;

    -- 12b. User A inserts a virtual card and freezes it
    PERFORM set_config('request.jwt.claim.sub', v_user_a::text, true);
    SET LOCAL ROLE authenticated;

    INSERT INTO public.virtual_cards (
        id, user_id, linked_account_id, display_name, issuer_name, cardholder_name,
        card_kind, network, last4, expiry_month, expiry_year, theme_style,
        credit_limit_minor, billing_cycle_day, is_frozen, sort_order
    ) VALUES (
        'c0000000-0000-7000-8000-000000000001', v_user_a, v_a_bca,
        'BCA Everyday', 'BCA', 'Alice', 'debit', 'gpn', '4242', 8, 2029,
        'oceanBlue', NULL, NULL, false, 0
    );

    UPDATE public.virtual_cards
    SET is_frozen = true
    WHERE id = 'c0000000-0000-7000-8000-000000000001';

    -- 12c. Constraint rejections for invalid last4, expiry_month, credit_limit_minor, billing_cycle_day
    v_failed := false;
    BEGIN
        INSERT INTO public.virtual_cards (
            id, user_id, linked_account_id, display_name, issuer_name,
            card_kind, network, last4, expiry_month, expiry_year, theme_style
        ) VALUES (
            gen_random_uuid(), v_user_a, v_a_bca, 'Bad Last4', 'BCA',
            'debit', 'gpn', '12AB', 8, 2029, 'oceanBlue'
        );
    EXCEPTION WHEN check_violation THEN
        v_failed := true;
    END;
    IF NOT v_failed THEN RAISE EXCEPTION 'FAIL [12c]: Invalid last4 12AB was allowed'; END IF;

    v_failed := false;
    BEGIN
        INSERT INTO public.virtual_cards (
            id, user_id, linked_account_id, display_name, issuer_name,
            card_kind, network, last4, expiry_month, expiry_year, theme_style
        ) VALUES (
            gen_random_uuid(), v_user_a, v_a_bca, 'Bad Month', 'BCA',
            'debit', 'gpn', '1234', 13, 2029, 'oceanBlue'
        );
    EXCEPTION WHEN check_violation THEN
        v_failed := true;
    END;
    IF NOT v_failed THEN RAISE EXCEPTION 'FAIL [12c]: Invalid expiry_month 13 was allowed'; END IF;

    v_failed := false;
    BEGIN
        INSERT INTO public.virtual_cards (
            id, user_id, linked_account_id, display_name, issuer_name,
            card_kind, network, last4, expiry_month, expiry_year, theme_style, credit_limit_minor
        ) VALUES (
            gen_random_uuid(), v_user_a, v_a_usd_visa, 'Bad Limit', 'Visa',
            'credit', 'visa', '5678', 8, 2029, 'obsidianGold', 0
        );
    EXCEPTION WHEN check_violation THEN
        v_failed := true;
    END;
    IF NOT v_failed THEN RAISE EXCEPTION 'FAIL [12c]: Non-positive credit_limit_minor 0 was allowed'; END IF;

    v_failed := false;
    BEGIN
        INSERT INTO public.virtual_cards (
            id, user_id, linked_account_id, display_name, issuer_name,
            card_kind, network, last4, expiry_month, expiry_year, theme_style, billing_cycle_day
        ) VALUES (
            gen_random_uuid(), v_user_a, v_a_usd_visa, 'Bad Billing Day', 'Visa',
            'credit', 'visa', '5678', 8, 2029, 'obsidianGold', 32
        );
    EXCEPTION WHEN check_violation THEN
        v_failed := true;
    END;
    IF NOT v_failed THEN RAISE EXCEPTION 'FAIL [12c]: Invalid billing_cycle_day 32 was allowed'; END IF;

    -- 12d. User B sees 0 rows of User A virtual_cards & cannot link to User A account
    RESET ROLE;
    PERFORM set_config('request.jwt.claim.sub', v_user_b::text, true);
    SET LOCAL ROLE authenticated;

    SELECT COUNT(*) INTO v_count FROM public.virtual_cards WHERE user_id = v_user_a;
    IF v_count <> 0 THEN
        RAISE EXCEPTION 'FAIL [12d]: User B saw % of User A virtual_cards', v_count;
    END IF;

    v_failed := false;
    BEGIN
        INSERT INTO public.virtual_cards (
            id, user_id, linked_account_id, display_name, issuer_name,
            card_kind, network, last4, expiry_month, expiry_year, theme_style
        ) VALUES (
            gen_random_uuid(), v_user_b, v_a_bca, 'Hijacked Card', 'BCA',
            'debit', 'gpn', '9999', 8, 2029, 'midnightIndigo'
        );
    EXCEPTION WHEN OTHERS THEN
        IF SQLERRM LIKE '%OWNERSHIP_MISMATCH%' THEN v_failed := true; END IF;
    END;
    IF NOT v_failed THEN RAISE EXCEPTION 'FAIL [12d]: User B linked virtual_card to User A account'; END IF;

    RESET ROLE;
    RAISE NOTICE 'PASS [12]: Virtual Card Vault RLS, ownership trigger, constraints, and no-PAN/CVV verified.';
    RAISE NOTICE 'ALL 12 SUPABASE RLS & ACID RPC ASSERTIONS PASSED.';
END;
$$;
