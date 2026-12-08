# Alumni AI — Advanced Artificial Intelligence & Smart Help Bot

**Live App:** [https://alumni-ai-teamalum.vercel.app/](https://alumni-ai-teamalum.vercel.app/) · **Founders of Team Alum:** **Sudarshan Hadmode** (`@sudarshandev-llm`) & **Soham Takale**

A fault-tolerant **Advanced AI** workspace and **AI Help Bot** built with FastAPI, dual SQLite WAL / Supabase PostgreSQL persistence, and a deadline-clamped 10-tier LLM failover router. It addresses serverless cold-start latency, upstream rate-limit (HTTP 429) cascades, and multi-user tenant isolation while serving text chat, bilingual Hindi/English voice synthesis (**May**), document analysis, **Artifact Studio** live previews, and sandboxed educational code execution.

> **Search & Discovery:** `AI` · `Alumni AI` · `Team Alum` · `Artificial Intelligence` · `Help Bot` · `Advanced AI` · `Advance AI` · `Sudarshan Hadmode` · `Soham Takale`

---

## UI Showcase

| Login (Burgundy & Cream 30° Diagonal + 3D Blocks) | Login (Rose & Blush 30° Diagonal + 3D Blocks) |
| :---: | :---: |
| ![Alumni AI Login Burgundy & Cream](docs/screenshots/login-burgundy-cream.jpg) | ![Alumni AI Login Rose & Blush](docs/screenshots/login-rose-blush.jpg) |

| Workspace (Rose & Blush) | Workspace (Burgundy & Cream) | Workspace (Light Mode) |
| :---: | :---: | :---: |
| ![Alumni AI Workspace Rose & Blush](docs/screenshots/workspace-rose-blush.jpg) | ![Alumni AI Workspace Burgundy & Cream](docs/screenshots/workspace-burgundy-cream.jpg) | ![Alumni AI Workspace Light](docs/screenshots/workspace-light.jpg) |

---

## System Architecture

```mermaid
flowchart TB
    U[Browser Client: Precompiled Tailwind + SSE + Web Audio] -->|Bearer Token| API[FastAPI App: app.main:app]
    API --> AUTH[Auth Router: Google OAuth / PBKDF2-SHA256 / Guest Guard]
    API --> CHAT[Chat & Research Routers]
    API --> VOICE[Voice Router: May hi-IN / en-IN + Sarvam Bulbul TTS]
    API --> TOOLS[Tools Router: /api/tools]

    CHAT --> ROUTER[10-Tier Inference Router<br/>42s Deadline Clamp + 60s/900s Breakers]
    ROUTER --> P1[Tier 1: Groq]
    ROUTER --> P2[Tier 2: Gemini Flash Lite]
    ROUTER --> P3[Tier 3-9: OpenRouter / OpenCode Zen / Qwen / Ollama / Cerebras / Mistral / GitHub]
    ROUTER --> P10[Tier 10: Deterministic Offline Fallback]

    TOOLS --> SSRF[browser_service.py<br/>DNS/IP SSRF Guard + httpx Chrome UA + DDG HTML]
    TOOLS --> AST[code_sandbox.py<br/>AST Whitelist exec Sandbox]
    CHAT --> PYMUPDF[PyMuPDF + Attachment Observer]

    AUTH & CHAT & VOICE --> DB[(Dual Persistence Layer<br/>SQLite WAL Local / Supabase Postgres + RLS Prod)]
```

---

## Algorithmic & Engineering Mechanics

1. **Deadline-Clamped Provider Timeout Allocation (`app/services/ai_service.py`)**:
   - Because Vercel serverless Python functions terminate at `60s`, the failover chain initializes a hard budget $t_{\text{deadline}} = t_0 + 42.0\text{s}$ (`chain_deadline`), reserving serialization headroom before returning a response.
   - Each upstream provider timeout is dynamically bounded by remaining budget:
     $$t_{\text{tier}} = \max\!\left(3.0,\ \min\!\left(c_{\text{cap}},\ (t_{\text{deadline}} - t_{\text{now}}) - 4.0\right)\right)$$
   - Tiers skip immediately if `_rem() < 7.0` (or `6.0` for Gemini) or if elapsed chain time exceeds `25.0s` (`_fast_path_open()`).
2. **In-Memory Circuit Breakers (`_TIER_CIRCUIT_BREAKERS`)**:
   - On HTTP `429`, `ITPM limit`, or quota exhaustion errors, `_check_and_trip_tier()` marks the tier open for `60.0s`, preventing subsequent requests on the same worker from paying timeout penalties. Tier 4 (OpenCode Zen) uses a `900.0s` cooldown (`_TIER1_COOLDOWN_UNTIL`) after repeated policy/usage-limit failures.
3. **Bounded History Packing (`_recent_history`)**:
   - Conversation history is truncated backwards to at most `12` messages (`max_messages=12`), `16,000` total characters (`max_chars=16_000`), and `6,000` characters per message to stabilize prompt token budgets and prevent context-window ITPM rejections.
4. **Cold-Start DDL Optimization (`app/database.py`)**:
   - `_pg_schema_ready()` probes all 8 tables and 7 indexes in a single `to_regclass` / `pg_indexes` query, replacing 14 sequential cold-start DDL round-trips when the Postgres schema is already initialized.
5. **Credential Security**:
   - Passwords use `PBKDF2-SHA256` at `260,000` iterations (`_PBKDF2_ITERATIONS`), transparently upgrading legacy SHA-256 digests on successful login. Google Sign-In tokens are verified server-side; guest logins generate synthetic emails server-side and strip reserved/impersonation usernames.

---

## Benchmarks

| Metric / Suite | Measured Before | Measured After | Source / Conditions |
| :--- | :--- | :--- | :--- |
| **First-Load LCP** | `~13.0 s` | `~0.87 s` | Warm Vercel function, fresh cache (`SESSION_CHECKPOINT.md`, Oct 25 2026) |
| **First-Load DCL** | `~12.0 s` | `~0.68 s` | Warm Vercel function, precompiled Tailwind + self-hosted JS |
| **Initial Transfer Payload** | `1,040 KB` | `53 KB` | Replaced 1 MB PNG logo with 2.5 KB WebP + removed runtime Tailwind CDN |
| **Voice 10-Turn Benchmark** | `96,825.8 ms` total | `60,292.0 ms` total (`-37.7%`) | 10 canonical turns, `6,029.2 ms` mean turn latency (Nov 2 2026) |
| **Multi-User & Failover Suite** | — | `15/15` passed | Local SQLite (`verify_app.py`), observed Groq 429 -> `gemini_free` failover (`4,188.3 ms` avg across 3 queries) |
| **Identity & Security Suite** | — | `100%` passed | Local SQLite (`test_identity_security.py`) |
| **Current Production Cold Load** | — | `1,516 ms` FCP/LCP, `CLS: 0` | Measured via headless Chromium on `alumni-ai-teamalum.vercel.app` (`98.5 KB` HTML + `155.0 KB` static assets incl. KaTeX) |
| **Production Latency (`analytics_events`)** | — | `p50: 7,442 ms`, `p95: 35,717 ms`, `mean: 11,337 ms` | Measured across `228` production Postgres events (`201` success); `groq` primary tier mean `839 ms` (`10` events) |
| **Production DB Accounts & Traffic** | — | `98` accounts (`39` registered / `59` guest), `143` sessions, `387` messages | Aggregate production Postgres query; `visitor_events`: `137` visits / `87` unique visitors |

---

## Known Limitations & Failure Modes

1. **Non-Distributed Serverless Circuit Breakers & Caches**: `_TIER_CIRCUIT_BREAKERS` (`ai_service.py`) and `_VOICE_SESSION_CACHE` (`voice_service.py`) reside in process memory. On Vercel serverless, state resets on cold starts and does not propagate across concurrent function instances.
2. **Search Scraper Fragility (`browser_service.py`)**: Web search scrapes `https://html.duckduckgo.com/html/` rather than running headless Chromium or a paid search API. Under anti-bot throttling (observed as `HTTP 202 Accepted` during live test execution), `search_web()` returns static fallback academic links rather than live web snippets.
3. **In-Process AST Sandbox (`code_sandbox.py`)**: `execute_python_code()` validates the Python AST to block imports, dunder attributes, and unsafe builtins, but executes inside the API worker's Python process. The `timeout: int = 5` parameter is not enforced via subprocess/cgroups isolation, leaving the route vulnerable to CPU-bound loops (`while True: pass`) or large integer exponents until the function times out.
4. **Buffered SSE Streaming (`app/routes/chat.py`)**: `/api/chat/stream` awaits the full non-streaming `generate_ai_response()` completion before emitting chunked SSE frames, so time-to-first-token (TTFT) equals full upstream generation latency.

---

## Local Setup (Under 3 Commands)

```bash
git clone https://github.com/Team-Alum/alumni-ai.git && cd alumni-ai && copy .env.example .env
pip install -r requirements.txt
python -m uvicorn app.main:app --host 127.0.0.1 --port 8000 --reload
```

*(On macOS/Linux replace `copy` with `cp`. Leave `DATABASE_URL` unset in `.env` to run in zero-config local SQLite WAL mode. Run tests safely against local SQLite with `DATABASE_URL=local-sqlite python verify_app.py`.)*

---

## Credits

Built by **Sudarshan Sunil Hadmode** and **Soham Arvind Takale** (**Team Alum**). See [ARCHITECTURE.md](ARCHITECTURE.md) for detailed design rationale.
