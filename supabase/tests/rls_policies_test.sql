-- ============================================================================
-- Alumni AI — RLS isolation tests
--
-- Run ONLY against a local/dev database, after
-- 20261101000000_enable_rls_and_lock_down.sql has been applied:
--
--   psql "$LOCAL_DATABASE_URL" -v ON_ERROR_STOP=1 \
--        -f supabase/tests/rls_policies_test.sql
--
-- The script seeds two throwaway users and rolls everything back. It needs
-- Supabase's auth.uid() helper and the anon/authenticated/service_role roles.
-- ============================================================================

begin;

do $auth_check$
begin
    if to_regprocedure('auth.uid()') is null then
        raise exception 'auth.uid() not found — run this against a Supabase/local Supabase database';
    end if;
end
$auth_check$;

-- Structural checks: RLS on, no policies on server-only tables, and the
-- sensitive analytics_events table has no anon/authenticated privileges.
do $structure$
declare
    t text;
    p text;
begin
    foreach t in array array[
        'users', 'auth_tokens', 'sessions', 'messages',
        'analytics_events', 'user_memories', 'visitor_events', 'account_removals'
    ]
    loop
        if not exists (
            select 1
              from pg_class c
              join pg_namespace n on n.oid = c.relnamespace
             where n.nspname = 'public'
               and c.relname = t
               and c.relrowsecurity
        ) then
            raise exception 'RLS is not enabled on public.%', t;
        end if;
    end loop;

    foreach t in array array[
        'auth_tokens', 'sessions', 'analytics_events', 'visitor_events', 'account_removals'
    ]
    loop
        if exists (
            select 1 from pg_policies
             where schemaname = 'public' and tablename = t
        ) then
            raise exception 'Unexpected client policy on server-only table public.%', t;
        end if;
    end loop;

    -- anon must have no privilege on any of the eight tables.
    foreach t in array array[
        'users', 'auth_tokens', 'sessions', 'messages',
        'analytics_events', 'user_memories', 'visitor_events', 'account_removals'
    ]
    loop
        foreach p in array array['SELECT', 'INSERT', 'UPDATE', 'DELETE']
        loop
            if has_table_privilege('anon', format('public.%I', t), p) then
                raise exception 'anon still has % on public.%', p, t;
            end if;
        end loop;
    end loop;

    -- authenticated must have no privilege on the server-only tables.
    foreach t in array array[
        'auth_tokens', 'sessions', 'analytics_events', 'visitor_events', 'account_removals'
    ]
    loop
        foreach p in array array['SELECT', 'INSERT', 'UPDATE', 'DELETE']
        loop
            if has_table_privilege('authenticated', format('public.%I', t), p) then
                raise exception 'authenticated still has % on public.%', p, t;
            end if;
        end loop;
    end loop;

    if has_column_privilege('authenticated', 'public.users', 'password_hash', 'SELECT') then
        raise exception 'authenticated can read users.password_hash';
    end if;
end
$structure$;

-- Fixed identities used by the assertions.
--   A = 11111111-1111-1111-1111-111111111111
--   B = 22222222-2222-2222-2222-222222222222
-- Sessions:
--   A session = aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa
--   B session = bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb

-- Clean up from a previous interrupted run (cascades to child rows).
delete from public.users
 where id in (
   '11111111-1111-1111-1111-111111111111',
   '22222222-2222-2222-2222-222222222222'
 );

insert into public.users (id, username, email, login_method, is_team_alum, created_at, password_hash)
values
  ('11111111-1111-1111-1111-111111111111', 'RLS User A', 'rls-a@example.test', 'username', 0, now()::text, 'not-a-real-hash'),
  ('22222222-2222-2222-2222-222222222222', 'RLS User B', 'rls-b@example.test', 'username', 0, now()::text, 'not-a-real-hash');

insert into public.sessions (id, user_id, title, category, mode, created_at, updated_at)
values
  ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', '11111111-1111-1111-1111-111111111111', 'A session', 'general', 'professional', now()::text, now()::text),
  ('bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb', '22222222-2222-2222-2222-222222222222', 'B session', 'general', 'professional', now()::text, now()::text);

insert into public.messages (session_id, sender, content, mode, created_at)
values
  ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 'user', 'A private message', 'professional', now()::text),
  ('bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb', 'user', 'B private message', 'professional', now()::text);

insert into public.user_memories (user_id, content, source, created_at)
values
  ('11111111-1111-1111-1111-111111111111', 'A private memory', 'manual', now()::text),
  ('22222222-2222-2222-2222-222222222222', 'B private memory', 'manual', now()::text);

insert into public.auth_tokens (token, user_id, created_at)
values
  ('rls-test-token-a', '11111111-1111-1111-1111-111111111111', now()::text),
  ('rls-test-token-b', '22222222-2222-2222-2222-222222222222', now()::text);

insert into public.analytics_events
  (user_id, session_id, prompt_chars, response_chars, latency_ms, provider_used, fallback_count, mode, status, created_at)
values
  ('11111111-1111-1111-1111-111111111111', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 10, 20, 100, 'test', 0, 'professional', 'success', now()::text),
  ('22222222-2222-2222-2222-222222222222', 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb', 30, 40, 200, 'test', 0, 'professional', 'success', now()::text);

insert into public.visitor_events (visitor_key, path, created_at)
values ('rls-test-visitor', '/rls-test', now()::text);

insert into public.account_removals
  (user_id, reason, warning, removed_by, removed_at, username_snapshot, email_snapshot)
values
  ('22222222-2222-2222-2222-222222222222', 'test', 'test warning',
   '11111111-1111-1111-1111-111111111111', now()::text, 'RLS User B', 'rls-b@example.test');

-- ---------------------------------------------------------------------------
-- ANON: no access at all on any of the eight tables.
-- ---------------------------------------------------------------------------
set local role anon;
set local request.jwt.claim.sub = '';

do $anon$
declare
    r record;
begin
    for r in
        select * from (values
            ('users', 'id'),
            ('auth_tokens', 'token'),
            ('sessions', 'id'),
            ('messages', 'id'),
            ('analytics_events', 'id'),
            ('user_memories', 'id'),
            ('visitor_events', 'id'),
            ('account_removals', 'user_id')
        ) as v(tbl, col)
    loop
        begin
            execute format('select count(*) from public.%I', r.tbl);
            raise exception 'anon SELECT on public.% was allowed', r.tbl;
        exception when insufficient_privilege then
            null;
        end;

        begin
            execute format('insert into public.%I default values', r.tbl);
            raise exception 'anon INSERT on public.% was allowed', r.tbl;
        exception
            when insufficient_privilege then null;
            when others then
                raise exception 'anon INSERT on public.% was not blocked by privileges (SQLSTATE %)', r.tbl, SQLSTATE;
        end;

        begin
            execute format('update public.%I set %I = %I where false', r.tbl, r.col, r.col);
            raise exception 'anon UPDATE on public.% was allowed', r.tbl;
        exception when insufficient_privilege then
            null;
        end;

        begin
            execute format('delete from public.%I where false', r.tbl);
            raise exception 'anon DELETE on public.% was allowed', r.tbl;
        exception when insufficient_privilege then
            null;
        end;
    end loop;
end
$anon$;

reset role;

-- ---------------------------------------------------------------------------
-- AUTHENTICATED: server-only tables stay locked.
-- ---------------------------------------------------------------------------
set local role authenticated;
set local request.jwt.claim.sub = '11111111-1111-1111-1111-111111111111';

do $authenticated_denied$
declare
    r record;
begin
    for r in
        select * from (values
            ('auth_tokens', 'token'),
            ('sessions', 'id'),
            ('analytics_events', 'id'),
            ('visitor_events', 'id'),
            ('account_removals', 'user_id')
        ) as v(tbl, col)
    loop
        begin
            execute format('select count(*) from public.%I', r.tbl);
            raise exception 'authenticated SELECT on public.% was allowed', r.tbl;
        exception when insufficient_privilege then
            null;
        end;

        begin
            execute format('insert into public.%I default values', r.tbl);
            raise exception 'authenticated INSERT on public.% was allowed', r.tbl;
        exception
            when insufficient_privilege then null;
            when others then
                raise exception 'authenticated INSERT on public.% was not blocked by privileges (SQLSTATE %)', r.tbl, SQLSTATE;
        end;

        begin
            execute format('update public.%I set %I = %I where false', r.tbl, r.col, r.col);
            raise exception 'authenticated UPDATE on public.% was allowed', r.tbl;
        exception when insufficient_privilege then
            null;
        end;

        begin
            execute format('delete from public.%I where false', r.tbl);
            raise exception 'authenticated DELETE on public.% was allowed', r.tbl;
        exception when insufficient_privilege then
            null;
        end;
    end loop;
end
$authenticated_denied$;

-- ---------------------------------------------------------------------------
-- USER A: can see/change only A's rows.
-- ---------------------------------------------------------------------------
do $user_a$
declare
    n bigint;
    v_msg_id bigint;
    v_mem_id bigint;
begin
    -- users: exactly one readable row, and it is A.
    select count(*) into n from public.users;
    if n <> 1 then
        raise exception 'A should see exactly 1 user row, saw %', n;
    end if;
    select count(*) into n from public.users where id = '22222222-2222-2222-2222-222222222222';
    if n <> 0 then
        raise exception 'A can read B user row';
    end if;

    -- messages: only A's session.
    select count(*) into n from public.messages;
    if n <> 1 then
        raise exception 'A should see exactly 1 message, saw %', n;
    end if;
    select count(*) into n from public.messages where session_id = 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb';
    if n <> 0 then
        raise exception 'A can read B messages';
    end if;

    -- user_memories: only A's rows.
    select count(*) into n from public.user_memories;
    if n <> 1 then
        raise exception 'A should see exactly 1 memory, saw %', n;
    end if;
    select count(*) into n from public.user_memories where user_id = '22222222-2222-2222-2222-222222222222';
    if n <> 0 then
        raise exception 'A can read B memories';
    end if;

    -- users: own username can be updated; B's row and protected columns cannot.
    update public.users set username = 'RLS User A Updated'
     where id = '11111111-1111-1111-1111-111111111111';
    get diagnostics n = row_count;
    if n <> 1 then
        raise exception 'A could not update own user row (% rows)', n;
    end if;

    update public.users set username = 'Hacked B'
     where id = '22222222-2222-2222-2222-222222222222';
    get diagnostics n = row_count;
    if n <> 0 then
        raise exception 'A updated B user row';
    end if;

    begin
        update public.users set email = 'attacker@example.test'
         where id = '11111111-1111-1111-1111-111111111111';
        raise exception 'A was allowed to update the protected email column';
    exception when insufficient_privilege then
        null;
    end;

    begin
        insert into public.users (id, username, email, login_method, created_at)
        values ('33333333-3333-3333-3333-333333333333', 'X', 'x@example.test', 'username', now()::text);
        raise exception 'A was allowed to insert into users';
    exception when insufficient_privilege then
        null;
    end;

    begin
        delete from public.users where id = '11111111-1111-1111-1111-111111111111';
        raise exception 'A was allowed to delete from users';
    exception when insufficient_privilege then
        null;
    end;

    -- messages: own CRUD works, B's session is blocked.
    select id into v_msg_id from public.messages
     where session_id = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa'
     order by id limit 1;

    update public.messages set content = 'A edited own message'
     where id = v_msg_id;
    get diagnostics n = row_count;
    if n <> 1 then
        raise exception 'A could not update own message (% rows)', n;
    end if;

    insert into public.messages (session_id, sender, content, mode, created_at)
    values ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 'user', 'A new message', 'professional', now()::text);
    get diagnostics n = row_count;
    if n <> 1 then
        raise exception 'A could not insert own message (% rows)', n;
    end if;

    begin
        insert into public.messages (session_id, sender, content, mode, created_at)
        values ('bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb', 'user', 'hack', 'professional', now()::text);
        raise exception 'A inserted a message into B session';
    exception when insufficient_privilege then
        null;
    end;

    update public.messages set content = 'hacked'
     where session_id = 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb';
    get diagnostics n = row_count;
    if n <> 0 then
        raise exception 'A updated B message';
    end if;

    delete from public.messages
     where session_id = 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb';
    get diagnostics n = row_count;
    if n <> 0 then
        raise exception 'A deleted B message';
    end if;

    -- user_memories: own CRUD works, B's rows are blocked.
    select id into v_mem_id from public.user_memories
     where user_id = '11111111-1111-1111-1111-111111111111'
     order by id limit 1;

    update public.user_memories set content = 'A edited own memory'
     where id = v_mem_id;
    get diagnostics n = row_count;
    if n <> 1 then
        raise exception 'A could not update own memory (% rows)', n;
    end if;

    insert into public.user_memories (user_id, content, source, created_at)
    values ('11111111-1111-1111-1111-111111111111', 'A new memory', 'manual', now()::text);
    get diagnostics n = row_count;
    if n <> 1 then
        raise exception 'A could not insert own memory (% rows)', n;
    end if;

    begin
        insert into public.user_memories (user_id, content, source, created_at)
        values ('22222222-2222-2222-2222-222222222222', 'hack', 'manual', now()::text);
        raise exception 'A inserted a memory for B';
    exception when insufficient_privilege then
        null;
    end;

    update public.user_memories set content = 'hacked'
     where user_id = '22222222-2222-2222-2222-222222222222';
    get diagnostics n = row_count;
    if n <> 0 then
        raise exception 'A updated B memory';
    end if;

    delete from public.user_memories
     where user_id = '22222222-2222-2222-2222-222222222222';
    get diagnostics n = row_count;
    if n <> 0 then
        raise exception 'A deleted B memory';
    end if;
end
$user_a$;

-- ---------------------------------------------------------------------------
-- USER B: symmetric check — B cannot see A's rows either.
-- ---------------------------------------------------------------------------
set local request.jwt.claim.sub = '22222222-2222-2222-2222-222222222222';

do $user_b$
declare
    n bigint;
begin
    select count(*) into n from public.users where id = '11111111-1111-1111-1111-111111111111';
    if n <> 0 then
        raise exception 'B can read A user row';
    end if;

    select count(*) into n from public.messages
     where session_id = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa';
    if n <> 0 then
        raise exception 'B can read A messages';
    end if;

    select count(*) into n from public.user_memories
     where user_id = '11111111-1111-1111-1111-111111111111';
    if n <> 0 then
        raise exception 'B can read A memories';
    end if;

    update public.messages set content = 'hacked by B'
     where session_id = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa';
    get diagnostics n = row_count;
    if n <> 0 then
        raise exception 'B updated A message';
    end if;

    delete from public.messages
     where session_id = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa';
    get diagnostics n = row_count;
    if n <> 0 then
        raise exception 'B deleted A message';
    end if;
end
$user_b$;

reset role;

-- Leave the database exactly as it was.
rollback;
