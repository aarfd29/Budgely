-- Budgely Initial Double-Entry Ledger & Collaboration Schema
-- Matches docs/02-DOUBLE-ENTRY-AND-SYNC.md and CoreContracts DTOs.
-- Monetary quantities strictly use BIGINT minor units (> 0 on journal_lines).

CREATE TABLE public.accounts (
    id                UUID PRIMARY KEY,
    user_id           UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
    name              TEXT NOT NULL CHECK (char_length(name) BETWEEN 1 AND 80),
    type              TEXT NOT NULL CHECK (type IN ('ASSET', 'LIABILITY', 'EQUITY', 'INCOME', 'EXPENSE')),
    subtype           TEXT NOT NULL,
    institution_code  TEXT,
    currency_code     CHAR(3) NOT NULL CHECK (currency_code ~ '^[A-Z]{3}$'),
    currency_exponent SMALLINT NOT NULL DEFAULT 0 CHECK (currency_exponent BETWEEN 0 AND 4),
    is_archived       BOOLEAN NOT NULL DEFAULT false,
    created_at        TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at        TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE public.journal_entries (
    id                   UUID PRIMARY KEY,
    user_id              UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
    idempotency_key      UUID NOT NULL UNIQUE,
    occurred_at          TIMESTAMPTZ NOT NULL,
    posted_at            TIMESTAMPTZ NOT NULL DEFAULT now(),
    memo                 TEXT NOT NULL DEFAULT '' CHECK (char_length(memo) <= 500),
    source               TEXT NOT NULL CHECK (source IN ('manual', 'ocr', 'voice', 'chat', 'shortcut', 'import', 'split', 'reversal')),
    status               TEXT NOT NULL CHECK (status IN ('posted', 'reversed')),
    reversal_of_id       UUID REFERENCES public.journal_entries(id),
    external_fingerprint TEXT,
    updated_at           TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE public.journal_lines (
    id                 UUID PRIMARY KEY,
    entry_id           UUID NOT NULL REFERENCES public.journal_entries(id) ON DELETE RESTRICT,
    user_id            UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
    account_id         UUID NOT NULL REFERENCES public.accounts(id) ON DELETE RESTRICT,
    side               TEXT NOT NULL CHECK (side IN ('DEBIT', 'CREDIT')),
    amount_minor       BIGINT NOT NULL CHECK (amount_minor > 0),
    currency_code      CHAR(3) NOT NULL CHECK (currency_code ~ '^[A-Z]{3}$'),
    currency_exponent  SMALLINT NOT NULL DEFAULT 0 CHECK (currency_exponent BETWEEN 0 AND 4),
    base_currency_code CHAR(3) NOT NULL CHECK (base_currency_code ~ '^[A-Z]{3}$'),
    base_amount_minor  BIGINT NOT NULL CHECK (base_amount_minor > 0),
    fx_rate            NUMERIC(20, 10) NOT NULL DEFAULT 1.0 CHECK (fx_rate > 0)
);

CREATE TABLE public.budgets (
    id                  UUID PRIMARY KEY,
    user_id             UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
    category_account_id UUID NOT NULL REFERENCES public.accounts(id) ON DELETE CASCADE,
    period              TEXT NOT NULL CHECK (period IN ('weekly', 'monthly', 'yearly')),
    limit_minor         BIGINT NOT NULL CHECK (limit_minor > 0),
    currency_code       CHAR(3) NOT NULL CHECK (currency_code ~ '^[A-Z]{3}$'),
    rollover_enabled    BOOLEAN NOT NULL DEFAULT false,
    updated_at          TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE public.savings_goals (
    id                UUID PRIMARY KEY,
    user_id           UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
    linked_account_id UUID NOT NULL REFERENCES public.accounts(id) ON DELETE RESTRICT,
    name              TEXT NOT NULL CHECK (char_length(name) BETWEEN 1 AND 80),
    target_minor      BIGINT NOT NULL CHECK (target_minor > 0),
    currency_code     CHAR(3) NOT NULL CHECK (currency_code ~ '^[A-Z]{3}$'),
    target_date       DATE,
    updated_at        TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE public.recurring_bills (
    id                  UUID PRIMARY KEY,
    user_id             UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
    title               TEXT NOT NULL CHECK (char_length(title) BETWEEN 1 AND 120),
    amount_minor        BIGINT NOT NULL CHECK (amount_minor > 0),
    currency_code       CHAR(3) NOT NULL CHECK (currency_code ~ '^[A-Z]{3}$'),
    category_account_id UUID NOT NULL REFERENCES public.accounts(id),
    source_account_id   UUID NOT NULL REFERENCES public.accounts(id),
    rrule               TEXT NOT NULL,
    next_due_at         TIMESTAMPTZ NOT NULL,
    remind_days_before  SMALLINT NOT NULL DEFAULT 3 CHECK (remind_days_before >= 0),
    updated_at          TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE public.split_groups (
    id              UUID PRIMARY KEY,
    owner_user_id   UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
    title           TEXT NOT NULL CHECK (char_length(title) BETWEEN 1 AND 120),
    source_entry_id UUID REFERENCES public.journal_entries(id),
    split_mode      TEXT NOT NULL CHECK (split_mode IN ('equal', 'exact', 'percent', 'itemized')),
    total_minor     BIGINT NOT NULL CHECK (total_minor > 0),
    currency_code   CHAR(3) NOT NULL CHECK (currency_code ~ '^[A-Z]{3}$'),
    created_at      TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE public.split_participants (
    id             UUID PRIMARY KEY,
    split_group_id UUID NOT NULL REFERENCES public.split_groups(id) ON DELETE CASCADE,
    user_id        UUID REFERENCES auth.users(id),
    display_name   TEXT NOT NULL CHECK (char_length(display_name) BETWEEN 1 AND 80),
    owed_minor     BIGINT NOT NULL CHECK (owed_minor >= 0),
    settled_minor  BIGINT NOT NULL DEFAULT 0 CHECK (settled_minor >= 0),
    status         TEXT NOT NULL CHECK (status IN ('pending', 'partial', 'settled')),
    CONSTRAINT chk_split_participants_settled_le_owed CHECK (settled_minor <= owed_minor)
);

CREATE TABLE public.sync_outbox_audit (
    idempotency_key UUID PRIMARY KEY,
    user_id         UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
    processed_at    TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- Performance indexes for delta sync & ledger queries
CREATE INDEX idx_accounts_user_updated_at ON public.accounts (user_id, updated_at);
CREATE INDEX idx_journal_entries_user_updated_at ON public.journal_entries (user_id, updated_at);
CREATE INDEX idx_journal_entries_user_occurred_at ON public.journal_entries (user_id, occurred_at);
CREATE INDEX idx_journal_lines_entry_id ON public.journal_lines (entry_id);
CREATE INDEX idx_journal_lines_account_id ON public.journal_lines (account_id);
CREATE INDEX idx_budgets_user_updated_at ON public.budgets (user_id, updated_at);
CREATE INDEX idx_savings_goals_user_updated_at ON public.savings_goals (user_id, updated_at);
CREATE INDEX idx_recurring_bills_user_updated_at ON public.recurring_bills (user_id, updated_at);
CREATE INDEX idx_split_groups_owner_user_id ON public.split_groups (owner_user_id);
CREATE INDEX idx_split_participants_group_user ON public.split_participants (split_group_id, user_id);

-- Automatic updated_at timestamp trigger for mutable/delta-synced tables
CREATE OR REPLACE FUNCTION public.set_updated_at()
RETURNS TRIGGER
LANGUAGE plpgsql
SET search_path = public, pg_temp
AS $$
BEGIN
    NEW.updated_at := clock_timestamp();
    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_accounts_set_updated_at
    BEFORE UPDATE ON public.accounts
    FOR EACH ROW
    EXECUTE FUNCTION public.set_updated_at();

CREATE TRIGGER trg_journal_entries_set_updated_at
    BEFORE UPDATE ON public.journal_entries
    FOR EACH ROW
    EXECUTE FUNCTION public.set_updated_at();

CREATE TRIGGER trg_budgets_set_updated_at
    BEFORE UPDATE ON public.budgets
    FOR EACH ROW
    EXECUTE FUNCTION public.set_updated_at();

CREATE TRIGGER trg_savings_goals_set_updated_at
    BEFORE UPDATE ON public.savings_goals
    FOR EACH ROW
    EXECUTE FUNCTION public.set_updated_at();

CREATE TRIGGER trg_recurring_bills_set_updated_at
    BEFORE UPDATE ON public.recurring_bills
    FOR EACH ROW
    EXECUTE FUNCTION public.set_updated_at();

-- Immutability guard: block changing core accounting identity of an account
-- once any journal_lines row references it.
CREATE OR REPLACE FUNCTION public.prevent_referenced_account_core_mutation()
RETURNS TRIGGER
LANGUAGE plpgsql
SET search_path = public, pg_temp
AS $$
BEGIN
    IF (NEW.user_id IS DISTINCT FROM OLD.user_id
        OR NEW.type IS DISTINCT FROM OLD.type
        OR NEW.currency_code IS DISTINCT FROM OLD.currency_code
        OR NEW.currency_exponent IS DISTINCT FROM OLD.currency_exponent)
       AND EXISTS (
           SELECT 1
           FROM public.journal_lines jl
           WHERE jl.account_id = OLD.id
       )
    THEN
        RAISE EXCEPTION 'ACCOUNT_IMMUTABLE: Cannot change user_id, type, currency_code, or currency_exponent on referenced account %', OLD.id
            USING ERRCODE = '23514';
    END IF;

    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_accounts_prevent_core_mutation
    BEFORE UPDATE ON public.accounts
    FOR EACH ROW
    EXECUTE FUNCTION public.prevent_referenced_account_core_mutation();

-- Cross-tenant FK ownership guards (defense in depth alongside RLS)
CREATE OR REPLACE FUNCTION public.enforce_budget_account_owner()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM public.accounts a
        WHERE a.id = NEW.category_account_id
          AND a.user_id = NEW.user_id
    ) THEN
        RAISE EXCEPTION 'OWNERSHIP_MISMATCH: budget category_account_id % does not belong to user %',
            NEW.category_account_id, NEW.user_id
            USING ERRCODE = '42501';
    END IF;
    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_budgets_enforce_account_owner
    BEFORE INSERT OR UPDATE ON public.budgets
    FOR EACH ROW
    EXECUTE FUNCTION public.enforce_budget_account_owner();

CREATE OR REPLACE FUNCTION public.enforce_savings_goal_account_owner()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM public.accounts a
        WHERE a.id = NEW.linked_account_id
          AND a.user_id = NEW.user_id
    ) THEN
        RAISE EXCEPTION 'OWNERSHIP_MISMATCH: savings_goal linked_account_id % does not belong to user %',
            NEW.linked_account_id, NEW.user_id
            USING ERRCODE = '42501';
    END IF;
    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_savings_goals_enforce_account_owner
    BEFORE INSERT OR UPDATE ON public.savings_goals
    FOR EACH ROW
    EXECUTE FUNCTION public.enforce_savings_goal_account_owner();

CREATE OR REPLACE FUNCTION public.enforce_recurring_bill_account_owners()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM public.accounts a
        WHERE a.id = NEW.category_account_id
          AND a.user_id = NEW.user_id
    ) THEN
        RAISE EXCEPTION 'OWNERSHIP_MISMATCH: recurring_bill category_account_id % does not belong to user %',
            NEW.category_account_id, NEW.user_id
            USING ERRCODE = '42501';
    END IF;
    IF NOT EXISTS (
        SELECT 1 FROM public.accounts a
        WHERE a.id = NEW.source_account_id
          AND a.user_id = NEW.user_id
    ) THEN
        RAISE EXCEPTION 'OWNERSHIP_MISMATCH: recurring_bill source_account_id % does not belong to user %',
            NEW.source_account_id, NEW.user_id
            USING ERRCODE = '42501';
    END IF;
    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_recurring_bills_enforce_account_owners
    BEFORE INSERT OR UPDATE ON public.recurring_bills
    FOR EACH ROW
    EXECUTE FUNCTION public.enforce_recurring_bill_account_owners();

CREATE OR REPLACE FUNCTION public.enforce_split_group_entry_owner()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
    IF NEW.source_entry_id IS NOT NULL AND NOT EXISTS (
        SELECT 1 FROM public.journal_entries je
        WHERE je.id = NEW.source_entry_id
          AND je.user_id = NEW.owner_user_id
    ) THEN
        RAISE EXCEPTION 'OWNERSHIP_MISMATCH: split_group source_entry_id % does not belong to owner %',
            NEW.source_entry_id, NEW.owner_user_id
            USING ERRCODE = '42501';
    END IF;
    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_split_groups_enforce_entry_owner
    BEFORE INSERT OR UPDATE ON public.split_groups
    FOR EACH ROW
    EXECUTE FUNCTION public.enforce_split_group_entry_owner();
