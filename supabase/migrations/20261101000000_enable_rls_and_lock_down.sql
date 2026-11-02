-- ============================================================================
-- Alumni AI — enable RLS and least-privilege access
-- Project: augxohaetaarsydxqhcd (Supabase Postgres)
--
-- IMPORTANT
--   * Run this AFTER the application has created its tables (app.database.init_db).
--   * Run as the table owner (`postgres`) — the SQL editor / `supabase db push`
--     uses that role. The FastAPI server also connects as `postgres`, which
--     bypasses RLS by design; only PostgREST roles (`anon`, `authenticated`)
--     are restricted by these policies.
--   * No client code talks to Supabase directly. The browser only calls the
--     FastAPI `/api/*` routes, so these policies are defence-in-depth and do not
--     change the application's server-side behaviour.
-- ============================================================================

-- ---------------------------------------------------------------------------
-- 0. Preflight: fail loudly instead of silently leaving a table unprotected.
-- ---------------------------------------------------------------------------
do $preflight$
declare
    missing text;
begin
    select string_agg(t, ', ' order by t)
      into missing
      from unnest(array[
          'users', 'auth_tokens', 'sessions', 'messages',
          'analytics_events', 'user_memories', 'visitor_events', 'account_removals'
      ]) as t
     where to_regclass('public.' || t) is null;

    if missing is not null then
        raise exception
            'Missing table(s): %. Start the Alumni AI app once so init_db() creates the schema, then re-run this migration.',
            missing;
    end if;
end
$preflight$;

-- ---------------------------------------------------------------------------
-- 1. Enable RLS on every table in the finding.
-- ---------------------------------------------------------------------------
alter table public.users            enable row level security;
alter table public.auth_tokens      enable row level security;
alter table public.sessions         enable row level security;
alter table public.messages         enable row level security;
alter table public.analytics_events enable row level security;
alter table public.user_memories    enable row level security;
alter table public.visitor_events   enable row level security;
alter table public.account_removals enable row level security;

-- Remove any legacy/permissive policies so the policies below are the only
-- ones that can grant access. RLS-disabled tables should not have any, but this
-- makes the migration safe to re-run and immune to older ad-hoc policies.
do $drop_legacy$
declare
    pol record;
begin
    for pol in
        select schemaname, tablename, policyname
          from pg_policies
         where schemaname = 'public'
           and tablename in (
               'users', 'auth_tokens', 'sessions', 'messages',
               'analytics_events', 'user_memories', 'visitor_events', 'account_removals'
           )
    loop
        execute format('drop policy %I on %I.%I',
                       pol.policyname, pol.schemaname, pol.tablename);
    end loop;
end
$drop_legacy$;

-- ---------------------------------------------------------------------------
-- 2. Policies
--
--    auth_tokens, sessions, account_removals, visitor_events and
--    analytics_events intentionally have NO policies. The FastAPI server owns
--    those tables and talks to Postgres with the owner role; no client path
--    needs them.
--
--    messages has no user_id column, so ownership is derived from its session.
--    The helper is SECURITY DEFINER so it can check sessions (which has RLS
--    enabled and no client policy) without granting clients access to sessions.
-- ---------------------------------------------------------------------------
create or replace function public.is_session_owner(p_session_id text)
returns boolean
language sql
stable
security definer
set search_path = ''
as $fn$
    select exists (
        select 1
          from public.sessions s
         where s.id = p_session_id
           and s.user_id = (select auth.uid())::text
    );
$fn$;

revoke all on function public.is_session_owner(text) from public, anon;
grant execute on function public.is_session_owner(text) to authenticated, service_role;

-- users: own row only. No client insert/delete.
-- NOTE: public.users.id is Alumni AI's own UUID (issued by the FastAPI auth
-- layer), not auth.users.id. These policies only match if the project later
-- moves to Supabase Auth and keeps the same IDs. Today no browser client talks
-- to PostgREST; FastAPI remains the authentication boundary.
drop policy if exists users_select_own on public.users;
create policy users_select_own
    on public.users
    for select
    to authenticated
    using (id = (select auth.uid())::text);

drop policy if exists users_update_own on public.users;
create policy users_update_own
    on public.users
    for update
    to authenticated
    using (id = (select auth.uid())::text)
    with check (id = (select auth.uid())::text);

-- user_memories: full CRUD, own rows only.
drop policy if exists user_memories_select_own on public.user_memories;
create policy user_memories_select_own
    on public.user_memories
    for select
    to authenticated
    using (user_id = (select auth.uid())::text);

drop policy if exists user_memories_insert_own on public.user_memories;
create policy user_memories_insert_own
    on public.user_memories
    for insert
    to authenticated
    with check (user_id = (select auth.uid())::text);

drop policy if exists user_memories_update_own on public.user_memories;
create policy user_memories_update_own
    on public.user_memories
    for update
    to authenticated
    using (user_id = (select auth.uid())::text)
    with check (user_id = (select auth.uid())::text);

drop policy if exists user_memories_delete_own on public.user_memories;
create policy user_memories_delete_own
    on public.user_memories
    for delete
    to authenticated
    using (user_id = (select auth.uid())::text);

-- messages: full CRUD, but only inside a session owned by the caller.
drop policy if exists messages_select_own on public.messages;
create policy messages_select_own
    on public.messages
    for select
    to authenticated
    using (public.is_session_owner(session_id));

drop policy if exists messages_insert_own on public.messages;
create policy messages_insert_own
    on public.messages
    for insert
    to authenticated
    with check (public.is_session_owner(session_id));

drop policy if exists messages_update_own on public.messages;
create policy messages_update_own
    on public.messages
    for update
    to authenticated
    using (public.is_session_owner(session_id))
    with check (public.is_session_owner(session_id));

drop policy if exists messages_delete_own on public.messages;
create policy messages_delete_own
    on public.messages
    for delete
    to authenticated
    using (public.is_session_owner(session_id));

-- ---------------------------------------------------------------------------
-- 3. Table/column privileges — least privilege, and clear the
--    "Sensitive Columns Exposed" finding on analytics_events.
--
--    The application never reads these tables from the browser through
--    PostgREST, so anon/authenticated get no privileges on the server-only
--    tables. analytics_events is revoked completely (not just SELECT): that
--    removes every column from the exposed API surface regardless of which
--    columns the live table contains.
-- ---------------------------------------------------------------------------
revoke all on table public.users            from public, anon, authenticated;
revoke all on table public.auth_tokens      from public, anon, authenticated;
revoke all on table public.sessions         from public, anon, authenticated;
revoke all on table public.messages         from public, anon, authenticated;
revoke all on table public.analytics_events from public, anon, authenticated;
revoke all on table public.user_memories    from public, anon, authenticated;
revoke all on table public.visitor_events   from public, anon, authenticated;
revoke all on table public.account_removals from public, anon, authenticated;

-- users: authenticated may read their own profile, but never password_hash.
grant select (id, username, email, login_method, is_team_alum, created_at)
    on public.users to authenticated;
-- Deliberately exclude email, login_method, is_team_alum and password_hash:
-- email is the admin-allowlist source of truth in app/security.py, so a client
-- must not be able to rewrite it and self-promote.
grant update (username) on public.users to authenticated;

-- messages: authenticated may CRUD their own rows. id/created_at are not
-- client-writable; session ownership is enforced by the policies above.
grant select on public.messages to authenticated;
grant insert (session_id, sender, content, mode, attachments, created_at)
    on public.messages to authenticated;
grant update (content, mode, attachments) on public.messages to authenticated;
grant delete on public.messages to authenticated;

-- user_memories: authenticated may CRUD their own rows.
grant select on public.user_memories to authenticated;
grant insert (user_id, content, source, created_at)
    on public.user_memories to authenticated;
grant update (content, source) on public.user_memories to authenticated;
grant delete on public.user_memories to authenticated;

-- Identity columns need their sequences for client-side INSERTs.
do $sequences$
declare
    seq text;
begin
    foreach seq in array array[
        pg_get_serial_sequence('public.messages', 'id'),
        pg_get_serial_sequence('public.user_memories', 'id')
    ]
    loop
        if seq is not null then
            execute format('grant usage, select on sequence %s to authenticated', seq);
        end if;
    end loop;
end
$sequences$;

-- ---------------------------------------------------------------------------
-- 4. Indexes used by policy checks (idempotent; init_db already creates most).
-- ---------------------------------------------------------------------------
create index if not exists idx_auth_tokens_user   on public.auth_tokens (user_id);
create index if not exists idx_sessions_user      on public.sessions (user_id);
create index if not exists idx_messages_session   on public.messages (session_id);
create index if not exists idx_memories_user      on public.user_memories (user_id);
create index if not exists idx_analytics_user     on public.analytics_events (user_id);
