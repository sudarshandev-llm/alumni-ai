"""
Alumni AI — Supabase RLS Regression Test for public.user_memories
Validates that:
1. RLS is enabled on public.user_memories
2. Unauthenticated / anon access is completely denied (SELECT, INSERT, UPDATE, DELETE)
3. Authenticated owners can perform full CRUD on their own memories
4. Authenticated users CANNOT read, update, or delete other users' memories
5. Authenticated users CANNOT forge memories for other users or reassign ownership
"""

import os
import psycopg
from psycopg.errors import InsufficientPrivilege, CheckViolation, Error

DATABASE_URL = os.getenv(
    "DATABASE_URL",
    "postgresql://postgres.augxohaetaarsydxqhcd:%40COPNERSLAB2026@aws-0-ap-northeast-1.pooler.supabase.com:6543/postgres"
)

def test_user_memories_rls():
    user_a = "11111111-1111-1111-1111-111111111111"
    user_b = "22222222-2222-2222-2222-222222222222"

    # Step 1: Verify RLS is enabled and policies exist
    with psycopg.connect(DATABASE_URL) as conn:
        with conn.cursor() as cur:
            cur.execute("RESET ROLE;")
            cur.execute("SELECT relrowsecurity FROM pg_class WHERE relname = 'user_memories';")
            rls_enabled = cur.fetchone()[0]
            assert rls_enabled is True, "RLS must be enabled on public.user_memories"

            cur.execute("SELECT policyname FROM pg_policies WHERE tablename = 'user_memories' ORDER BY policyname;")
            policies = [r[0] for r in cur.fetchall()]
            assert "user_memories_select_own" in policies
            assert "user_memories_insert_own" in policies
            assert "user_memories_update_own" in policies
            assert "user_memories_delete_own" in policies

            # Prepare test fixture users
            cur.execute("DELETE FROM public.user_memories WHERE user_id IN (%s, %s);", (user_a, user_b))
            cur.execute("DELETE FROM public.users WHERE id IN (%s, %s);", (user_a, user_b))
            cur.execute("""
                INSERT INTO public.users (id, username, email, login_method, created_at)
                VALUES 
                    (%s, 'Test User A', 'test_a@example.com', 'test', 'now()'),
                    (%s, 'Test User B', 'test_b@example.com', 'test', 'now()');
            """, (user_a, user_b))
            conn.commit()

    # Step 2: Anonymous access denied
    with psycopg.connect(DATABASE_URL) as conn:
        with conn.cursor() as cur:
            try:
                cur.execute("SET ROLE anon;")
                cur.execute("SELECT set_config('request.jwt.claim.sub', '', false);")

                for op, q in [
                    ("SELECT", "SELECT * FROM public.user_memories;"),
                    ("INSERT", "INSERT INTO public.user_memories (user_id, content, created_at) VALUES ('any', 'test', 'now()');"),
                    ("UPDATE", "UPDATE public.user_memories SET content = 'hack';"),
                    ("DELETE", "DELETE FROM public.user_memories;")
                ]:
                    try:
                        cur.execute("SAVEPOINT sp;")
                        cur.execute(q)
                        raise AssertionError(f"anon {op} should have failed!")
                    except InsufficientPrivilege:
                        cur.execute("ROLLBACK TO SAVEPOINT sp;")
            finally:
                cur.execute("RESET ROLE;")
                conn.commit()

    # Step 3: Owner User A operations & cross-user write rejection
    mem_a_id = None
    with psycopg.connect(DATABASE_URL) as conn:
        with conn.cursor() as cur:
            try:
                cur.execute("SET ROLE authenticated;")
                cur.execute("SELECT set_config('request.jwt.claim.sub', %s, false);", (user_a,))

                # Insert own memory
                cur.execute("""
                    INSERT INTO public.user_memories (user_id, content, source, created_at)
                    VALUES (%s, 'User A secret memory', 'manual', 'now()') RETURNING id;
                """, (user_a,))
                mem_a_id = cur.fetchone()[0]

                # Select own memory
                cur.execute("SELECT id, content FROM public.user_memories WHERE user_id = %s;", (user_a,))
                rows = cur.fetchall()
                assert len(rows) == 1 and rows[0][0] == mem_a_id

                # Update own memory
                cur.execute("UPDATE public.user_memories SET content = 'User A updated memory' WHERE id = %s;", (mem_a_id,))
                assert cur.rowcount == 1

                # Reassignment of ownership must fail
                try:
                    cur.execute("SAVEPOINT sp;")
                    cur.execute("UPDATE public.user_memories SET user_id = %s WHERE id = %s;", (user_b, mem_a_id))
                    raise AssertionError("Changing user_id should be rejected!")
                except (InsufficientPrivilege, CheckViolation, Error):
                    cur.execute("ROLLBACK TO SAVEPOINT sp;")

                # Inserting row for another user must fail
                try:
                    cur.execute("SAVEPOINT sp;")
                    cur.execute("""
                        INSERT INTO public.user_memories (user_id, content, source, created_at)
                        VALUES (%s, 'Forged by A', 'manual', 'now()');
                    """, (user_b,))
                    raise AssertionError("Forging row for another user should be rejected!")
                except (InsufficientPrivilege, CheckViolation, Error):
                    cur.execute("ROLLBACK TO SAVEPOINT sp;")

                conn.commit()
            finally:
                cur.execute("RESET ROLE;")
                conn.commit()

    # Step 4: User B isolation (cannot see, modify, or delete User A's row)
    with psycopg.connect(DATABASE_URL) as conn:
        with conn.cursor() as cur:
            try:
                cur.execute("SET ROLE authenticated;")
                cur.execute("SELECT set_config('request.jwt.claim.sub', %s, false);", (user_b,))

                # Read test: User B cannot see A's row
                cur.execute("SELECT * FROM public.user_memories WHERE id = %s;", (mem_a_id,))
                assert len(cur.fetchall()) == 0

                # Update test: User B cannot modify A's row
                cur.execute("UPDATE public.user_memories SET content = 'B hack' WHERE id = %s;", (mem_a_id,))
                assert cur.rowcount == 0

                # Delete test: User B cannot delete A's row
                cur.execute("DELETE FROM public.user_memories WHERE id = %s;", (mem_a_id,))
                assert cur.rowcount == 0

                # User B can manage own row
                cur.execute("""
                    INSERT INTO public.user_memories (user_id, content, source, created_at)
                    VALUES (%s, 'User B private fact', 'manual', 'now()') RETURNING id;
                """, (user_b,))
                mem_b_id = cur.fetchone()[0]

                cur.execute("SELECT id FROM public.user_memories WHERE id = %s;", (mem_b_id,))
                assert len(cur.fetchall()) == 1

                cur.execute("DELETE FROM public.user_memories WHERE id = %s;", (mem_b_id,))
                assert cur.rowcount == 1

                conn.commit()
            finally:
                cur.execute("RESET ROLE;")
                conn.commit()

    # Step 5: Clean up
    with psycopg.connect(DATABASE_URL) as conn:
        with conn.cursor() as cur:
            cur.execute("RESET ROLE;")
            cur.execute("DELETE FROM public.user_memories WHERE user_id IN (%s, %s);", (user_a, user_b))
            cur.execute("DELETE FROM public.users WHERE id IN (%s, %s);", (user_a, user_b))
            conn.commit()

    print("All Supabase RLS tests passed successfully!")

if __name__ == '__main__':
    test_user_memories_rls()
