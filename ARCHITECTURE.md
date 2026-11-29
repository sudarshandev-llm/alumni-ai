# Architecture — Alumni AI

## 1. Architectural Overview & Design Goals

Alumni AI is structured as a modular FastAPI monolith (`app.main:app`) optimized for serverless deployment on Vercel (`pyproject.toml`, `vercel.json` Python 3.12 runtime, `60s` max duration) with zero-configuration local execution via SQLite WAL.

---

## 2. Technology Choices & Rationale

| Component | Selected Technology | Alternative Considered | Rationale & Trade-off |
| :--- | :--- | :--- | :--- |
| **API Framework** | FastAPI + Uvicorn | Flask / Django / Express.js | Native `async`/`await` for concurrent `httpx` upstream LLM/TTS calls and Pydantic v2 validation without separate Node/Python services. |
| **Database Layer** | Raw `sqlite3` (WAL) + `psycopg` v3 (`_exec()` `%s`/`?` adapter) | SQLAlchemy / Prisma ORM | Eliminates ORM schema-sync overhead on cold starts and enables the single-round-trip `_pg_schema_ready()` probe; trade-off is maintaining parameterized SQL strings manually across SQLite and PostgreSQL dialects. |
| **Styling & Frontend** | Precompiled Tailwind CSS + single-file HTML/Vanilla JS + self-hosted `marked`/`DOMPurify` | Next.js / React SPA + runtime Tailwind CDN | Removing runtime `cdn.tailwindcss.com` and bundling `logo-256.webp` cut first-load transfer from `1,040 KB` to `53 KB` (~0.87s LCP), though a 488 KB single HTML file grows monotonically as UI modes expand. |
| **Failover Routing** | Custom 10-tier async chain + 42s deadline clamp | LangChain / LiteLLM proxy | Zero external proxy hop and deterministic budget clamping under Vercel's 60s execution cap; lacks distributed Redis-backed rate-limit tracking across concurrent lambdas. |
| **Authentication** | `PBKDF2-SHA256` (260k iters) + server-verified Google OAuth + Supabase RLS | Cookie sessions / client-trusted JWT | Bearer tokens avoid CSRF surface on wildcard CORS (`allow_credentials=False`), and Postgres RLS policies enforce row isolation even if an application query misses a `WHERE user_id = ...` filter. |

---

## 3. Request & Data Flows

### 3.1 Multi-Tier Inference Fallback
1. `chat.py` loads bounded conversation history (`_recent_history`: <=12 msgs, <=16K chars) and optional persistent `user_memories`.
2. `generate_ai_response()` sets `chain_deadline = now + 42.0`.
3. Each tier checks `_TIER_CIRCUIT_BREAKERS[tier]` and `_can(min_needed)`. On HTTP `429` or quota errors, the breaker opens for `60s` (`900s` for OpenCode Zen policy limits) and advances to the next tier.
4. `clean_ai_response()` strips leaked `<think>`, `<thought>`, `<reasoning>`, and `<scratchpad>` blocks prior to persistence and delivery.

### 3.2 Security Boundaries
- **SSRF Defense (`app/services/browser_service.py`)**: `_validate_public_http_url()` restricts schemes to `http`/`https`, resolves DNS via `socket.getaddrinfo()`, rejects private/loopback/link-local/multicast IPs, disables automatic redirects (`follow_redirects=False`), and re-validates up to 3 redirect hops manually.
- **Database Isolation**: Production tables (`users`, `auth_tokens`, `sessions`, `messages`, `analytics_events`, `user_memories`, `visitor_events`, `account_removals`) have Supabase RLS migrations (`supabase/migrations/20261101000000_enable_rls_and_lock_down.sql`), and `/api/analytics/*` gates on `is_team_alum` + admin allowlist returning `HTTP 403`.
- **Anti-Impersonation Guest Guard**: `POST /api/auth/guest` strips digits/symbols, caps names at 32 chars, rejects reserved founder/admin/system strings, deduplicates collisions, and mints server-controlled `@guest.alumni.ai` emails.

---

## 4. Production Deployment Topology

- **Primary Production**: Vercel (`alumni-ai-teamalum.vercel.app`, `hnd1` region, `maxDuration: 60` in `vercel.json`) backed by Supabase PostgreSQL.
- **Secondary Mirror Scripts**: `deploy_nest.sh` / `update_to_nest.bat` for LXC container hosting under PM2 + SQLite WAL (`SESSION_CHECKPOINT.md` notes Hack Club Nest mirror requires manual code sync/PM2 restore when offline).
