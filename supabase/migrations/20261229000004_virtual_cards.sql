-- Budgely Virtual Card Vault Metadata Schema & RLS
-- SECURITY INVARIANT: Stores strictly masked metadata (last4 + expiry).
-- ZERO PAN (full card number), ZERO CVV/CVC columns permitted in PostgreSQL.

CREATE TABLE public.virtual_cards (
    id                 UUID PRIMARY KEY,
    user_id            UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
    linked_account_id  UUID NOT NULL REFERENCES public.accounts(id) ON DELETE RESTRICT,
    display_name       TEXT NOT NULL CHECK (char_length(display_name) BETWEEN 1 AND 80),
    issuer_name        TEXT NOT NULL CHECK (char_length(issuer_name) BETWEEN 1 AND 60),
    cardholder_name    TEXT NOT NULL DEFAULT '' CHECK (char_length(cardholder_name) <= 80),
    card_kind          TEXT NOT NULL CHECK (card_kind IN ('debit', 'credit', 'ewallet', 'virtual', 'emoney', 'prepaid')),
    network            TEXT NOT NULL CHECK (network IN ('visa', 'mastercard', 'gpn', 'jcb', 'amex', 'qris', 'other')),
    last4              CHAR(4) NOT NULL CHECK (last4 ~ '^[0-9]{4}$'),
    expiry_month       SMALLINT NOT NULL CHECK (expiry_month BETWEEN 1 AND 12),
    expiry_year        SMALLINT NOT NULL CHECK (expiry_year BETWEEN 2020 AND 2099),
    theme_style        TEXT NOT NULL CHECK (theme_style IN ('midnightIndigo', 'oceanBlue', 'emeraldClay', 'obsidianGold', 'crimsonMetal', 'frostedGlass')),
    credit_limit_minor BIGINT CHECK (credit_limit_minor IS NULL OR credit_limit_minor > 0),
    billing_cycle_day  SMALLINT CHECK (billing_cycle_day IS NULL OR billing_cycle_day BETWEEN 1 AND 31),
    is_frozen          BOOLEAN NOT NULL DEFAULT false,
    sort_order         INTEGER NOT NULL DEFAULT 0,
    created_at         TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at         TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX idx_virtual_cards_user_sort_order ON public.virtual_cards (user_id, sort_order);
CREATE INDEX idx_virtual_cards_user_updated_at ON public.virtual_cards (user_id, updated_at);

CREATE TRIGGER trg_virtual_cards_set_updated_at
    BEFORE UPDATE ON public.virtual_cards
    FOR EACH ROW
    EXECUTE FUNCTION public.set_updated_at();

-- Cross-tenant FK ownership guard verifying linked_account_id belongs to NEW.user_id
CREATE OR REPLACE FUNCTION public.enforce_virtual_card_account_owner()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
    IF NOT EXISTS (
        SELECT 1
        FROM public.accounts a
        WHERE a.id = NEW.linked_account_id
          AND a.user_id = NEW.user_id
    ) THEN
        RAISE EXCEPTION 'OWNERSHIP_MISMATCH: virtual_card linked_account_id % does not belong to user %',
            NEW.linked_account_id, NEW.user_id
            USING ERRCODE = '42501';
    END IF;
    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_virtual_cards_enforce_account_owner
    BEFORE INSERT OR UPDATE ON public.virtual_cards
    FOR EACH ROW
    EXECUTE FUNCTION public.enforce_virtual_card_account_owner();

ALTER TABLE public.virtual_cards ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON public.virtual_cards FROM anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.virtual_cards TO authenticated;

CREATE POLICY virtual_cards_select_own ON public.virtual_cards
    FOR SELECT TO authenticated
    USING (auth.uid() = user_id);

CREATE POLICY virtual_cards_insert_own ON public.virtual_cards
    FOR INSERT TO authenticated
    WITH CHECK (auth.uid() = user_id);

CREATE POLICY virtual_cards_update_own ON public.virtual_cards
    FOR UPDATE TO authenticated
    USING (auth.uid() = user_id)
    WITH CHECK (auth.uid() = user_id);

CREATE POLICY virtual_cards_delete_own ON public.virtual_cards
    FOR DELETE TO authenticated
    USING (auth.uid() = user_id);
