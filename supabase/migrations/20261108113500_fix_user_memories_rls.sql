-- ============================================================================
-- Alumni AI — Fix Supabase Lint: Enable RLS and Least-Privilege Policies for public.user_memories
-- Project: augxohaetaarsydxqhcd (Supabase Postgres)
-- Description:
--   Resolves "RLS Disabled in Public" lint issue on public.user_memories.
--   Enables Row Level Security (RLS) on public.user_memories, establishes
--   strict least-privilege CRUD policies bound to auth.uid(), and locks down
--   table/column privileges from public and anon roles.
-- ============================================================================

-- 1. Enable Row Level Security
ALTER TABLE public.user_memories ENABLE ROW LEVEL SECURITY;

-- 2. Drop existing / legacy policies on user_memories if any exist
DROP POLICY IF EXISTS user_memories_select_own ON public.user_memories;
DROP POLICY IF EXISTS user_memories_insert_own ON public.user_memories;
DROP POLICY IF EXISTS user_memories_update_own ON public.user_memories;
DROP POLICY IF EXISTS user_memories_delete_own ON public.user_memories;

-- 3. Add least-privilege RLS policies bound strictly to auth.uid()
-- SELECT: Users may only read memories they own
CREATE POLICY user_memories_select_own
    ON public.user_memories
    FOR SELECT
    TO authenticated
    USING (user_id = (SELECT auth.uid())::text);

-- INSERT: Users may only create memories for themselves
CREATE POLICY user_memories_insert_own
    ON public.user_memories
    FOR INSERT
    TO authenticated
    WITH CHECK (user_id = (SELECT auth.uid())::text);

-- UPDATE: Users may only update their own memories, and cannot reassign user_id
CREATE POLICY user_memories_update_own
    ON public.user_memories
    FOR UPDATE
    TO authenticated
    USING (user_id = (SELECT auth.uid())::text)
    WITH CHECK (user_id = (SELECT auth.uid())::text);

-- DELETE: Users may only delete their own memories
CREATE POLICY user_memories_delete_own
    ON public.user_memories
    FOR DELETE
    TO authenticated
    USING (user_id = (SELECT auth.uid())::text);

-- 4. Least-privilege Grants: Revoke open access from public and anon
REVOKE ALL ON TABLE public.user_memories FROM public, anon;
REVOKE ALL ON TABLE public.user_memories FROM authenticated;

-- Grant authenticated role permissions for only required operations/columns
GRANT SELECT, DELETE ON TABLE public.user_memories TO authenticated;
GRANT INSERT (user_id, content, source, created_at) ON TABLE public.user_memories TO authenticated;
GRANT UPDATE (content, source) ON TABLE public.user_memories TO authenticated;

-- Identity sequence usage for client-side INSERTs
DO $$
DECLARE
    seq text;
BEGIN
    seq := pg_get_serial_sequence('public.user_memories', 'id');
    IF seq IS NOT NULL THEN
        EXECUTE format('GRANT USAGE, SELECT ON SEQUENCE %s TO authenticated', seq);
    END IF;
END $$;

-- 5. Ensure lookup index exists on user_id
CREATE INDEX IF NOT EXISTS idx_memories_user ON public.user_memories (user_id);
