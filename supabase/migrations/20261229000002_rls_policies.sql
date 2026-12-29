-- Budgely Row-Level Security (RLS) Policies & Least-Privilege Grants
-- NOTE: Do NOT use FORCE ROW LEVEL SECURITY so SECURITY DEFINER ACID RPCs
-- owned by the migration role can safely post/reverse immutable ledger entries
-- while authenticated/anon roles strictly obey RLS.

ALTER TABLE public.accounts ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.journal_entries ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.journal_lines ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.budgets ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.savings_goals ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.recurring_bills ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.split_groups ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.split_participants ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.sync_outbox_audit ENABLE ROW LEVEL SECURITY;

-- Recursion-safe SECURITY DEFINER helper functions for shared split tables
CREATE OR REPLACE FUNCTION public.is_split_group_owner(p_group_id UUID)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
    SELECT EXISTS (
        SELECT 1
        FROM public.split_groups sg
        WHERE sg.id = p_group_id
          AND sg.owner_user_id = auth.uid()
    );
$$;

CREATE OR REPLACE FUNCTION public.is_split_group_participant(p_group_id UUID)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
    SELECT EXISTS (
        SELECT 1
        FROM public.split_participants sp
        WHERE sp.split_group_id = p_group_id
          AND sp.user_id = auth.uid()
    );
$$;

REVOKE ALL ON FUNCTION public.is_split_group_owner(UUID) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.is_split_group_participant(UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.is_split_group_owner(UUID) TO authenticated;
GRANT EXECUTE ON FUNCTION public.is_split_group_participant(UUID) TO authenticated;

-- Reset table grants to strict least privilege
REVOKE ALL ON ALL TABLES IN SCHEMA public FROM anon, authenticated;

-- Mutable personal tables: SELECT, INSERT, UPDATE, DELETE strictly own rows
GRANT SELECT, INSERT, UPDATE, DELETE ON public.accounts TO authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.budgets TO authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.savings_goals TO authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.recurring_bills TO authenticated;

-- accounts
CREATE POLICY accounts_select_own ON public.accounts
    FOR SELECT TO authenticated
    USING (auth.uid() = user_id);

CREATE POLICY accounts_insert_own ON public.accounts
    FOR INSERT TO authenticated
    WITH CHECK (auth.uid() = user_id);

CREATE POLICY accounts_update_own ON public.accounts
    FOR UPDATE TO authenticated
    USING (auth.uid() = user_id)
    WITH CHECK (auth.uid() = user_id);

CREATE POLICY accounts_delete_own ON public.accounts
    FOR DELETE TO authenticated
    USING (auth.uid() = user_id);

-- budgets
CREATE POLICY budgets_select_own ON public.budgets
    FOR SELECT TO authenticated
    USING (auth.uid() = user_id);

CREATE POLICY budgets_insert_own ON public.budgets
    FOR INSERT TO authenticated
    WITH CHECK (auth.uid() = user_id);

CREATE POLICY budgets_update_own ON public.budgets
    FOR UPDATE TO authenticated
    USING (auth.uid() = user_id)
    WITH CHECK (auth.uid() = user_id);

CREATE POLICY budgets_delete_own ON public.budgets
    FOR DELETE TO authenticated
    USING (auth.uid() = user_id);

-- savings_goals
CREATE POLICY savings_goals_select_own ON public.savings_goals
    FOR SELECT TO authenticated
    USING (auth.uid() = user_id);

CREATE POLICY savings_goals_insert_own ON public.savings_goals
    FOR INSERT TO authenticated
    WITH CHECK (auth.uid() = user_id);

CREATE POLICY savings_goals_update_own ON public.savings_goals
    FOR UPDATE TO authenticated
    USING (auth.uid() = user_id)
    WITH CHECK (auth.uid() = user_id);

CREATE POLICY savings_goals_delete_own ON public.savings_goals
    FOR DELETE TO authenticated
    USING (auth.uid() = user_id);

-- recurring_bills
CREATE POLICY recurring_bills_select_own ON public.recurring_bills
    FOR SELECT TO authenticated
    USING (auth.uid() = user_id);

CREATE POLICY recurring_bills_insert_own ON public.recurring_bills
    FOR INSERT TO authenticated
    WITH CHECK (auth.uid() = user_id);

CREATE POLICY recurring_bills_update_own ON public.recurring_bills
    FOR UPDATE TO authenticated
    USING (auth.uid() = user_id)
    WITH CHECK (auth.uid() = user_id);

CREATE POLICY recurring_bills_delete_own ON public.recurring_bills
    FOR DELETE TO authenticated
    USING (auth.uid() = user_id);

-- Shared split tables: owner can mutate; owner & participant can read
GRANT SELECT, INSERT, UPDATE, DELETE ON public.split_groups TO authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.split_participants TO authenticated;

-- split_groups
CREATE POLICY split_groups_select_member ON public.split_groups
    FOR SELECT TO authenticated
    USING (owner_user_id = auth.uid() OR public.is_split_group_participant(id));

CREATE POLICY split_groups_insert_owner ON public.split_groups
    FOR INSERT TO authenticated
    WITH CHECK (owner_user_id = auth.uid());

CREATE POLICY split_groups_update_owner ON public.split_groups
    FOR UPDATE TO authenticated
    USING (owner_user_id = auth.uid())
    WITH CHECK (owner_user_id = auth.uid());

CREATE POLICY split_groups_delete_owner ON public.split_groups
    FOR DELETE TO authenticated
    USING (owner_user_id = auth.uid());

-- split_participants
CREATE POLICY split_participants_select_member ON public.split_participants
    FOR SELECT TO authenticated
    USING (user_id = auth.uid() OR public.is_split_group_owner(split_group_id));

CREATE POLICY split_participants_insert_owner ON public.split_participants
    FOR INSERT TO authenticated
    WITH CHECK (public.is_split_group_owner(split_group_id));

CREATE POLICY split_participants_update_owner ON public.split_participants
    FOR UPDATE TO authenticated
    USING (public.is_split_group_owner(split_group_id))
    WITH CHECK (public.is_split_group_owner(split_group_id));

CREATE POLICY split_participants_delete_owner ON public.split_participants
    FOR DELETE TO authenticated
    USING (public.is_split_group_owner(split_group_id));

-- Immutable ledger tables: SELECT ONLY for authenticated; all writes go through ACID RPCs
GRANT SELECT ON public.journal_entries TO authenticated;
GRANT SELECT ON public.journal_lines TO authenticated;
GRANT SELECT ON public.sync_outbox_audit TO authenticated;

CREATE POLICY journal_entries_select_own ON public.journal_entries
    FOR SELECT TO authenticated
    USING (auth.uid() = user_id);

CREATE POLICY journal_lines_select_own ON public.journal_lines
    FOR SELECT TO authenticated
    USING (auth.uid() = user_id);

CREATE POLICY sync_outbox_audit_select_own ON public.sync_outbox_audit
    FOR SELECT TO authenticated
    USING (auth.uid() = user_id);
