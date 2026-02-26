# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project Overview

Wazuh-CSA-Bot is an AI-powered Security Configuration Assessment (SCA) analyzer. It connects to a Wazuh Manager API, retrieves SCA check results, and uses AI (local vLLM or cloud OpenAI) to generate compliance reports with automated remediation scripts.

## Commands

### Docker (primary workflow)
```bash
make quickstart          # Interactive first-time setup
make up                  # Start services (respects AI_MODE)
make up-cache            # Start with Redis cache enabled
make down                # Stop all services
make rebuild             # Rebuild images without cache
make health              # Health check all services
make logs                # View all logs
make logs-backend        # Backend logs only
```

### Frontend development
```bash
cd frontend
npm run dev              # Vite dev server @ :3000
npm run build            # Production build (tsc + vite)
npm run lint             # ESLint
npm run lint:fix         # Auto-fix lint
npm run format           # Prettier
npm run type-check       # TypeScript check (tsc --noEmit)
npm run test:e2e         # Playwright E2E tests
```

### Backend development
```bash
cd backend
pip install -r requirements.txt
uvicorn app.main:app --reload --host 0.0.0.0 --port 8000
# Swagger UI: http://localhost:8000/docs
```

### Testing
```bash
make health              # Service health check
make test-wazuh          # Wazuh API connection test
npm run test:e2e         # Frontend E2E (Playwright)
# Backend: pytest + pytest-asyncio in requirements (no test files yet)
```

## Architecture

```
Browser → Frontend (React/nginx :3000)
              ↓ /api proxy
         Backend (FastAPI :8000)
           ├→ Wazuh API (:55000, HTTPS)
           ├→ OpenAI API (if external/mixed mode)
           ├→ vLLM (:8000 internal, if local/mixed mode)
           ├→ SQLite (analysis history + cache)
           └→ Redis (optional, list caching)
```

### AI Modes (AI_MODE env var)
- `local` — vLLM only, requires NVIDIA GPU + downloaded model
- `external` — OpenAI only, requires API key
- `mixed` — both available, user chooses per analysis

### Docker Compose profiles
- vLLM: profiles `local`/`mixed` (auto via AI_MODE)
- Redis: profile `cache` (start with `make up-cache`)

## Backend (Python/FastAPI)

### API routes (all prefixed with `/api`)
| Route file | Prefix | Key endpoints |
|------------|--------|---------------|
| `agents.py` | `/agents` | GET list, GET by ID |
| `sca.py` | `/sca` | GET `/{agent_id}/policies`, GET `/{agent_id}/checks/{policy_id}` |
| `analysis.py` | `/analysis` | POST analyze, POST batch, GET system-status, GET providers |
| `history.py` | `/history` | GET recent, GET stats/cache, GET agent/{id}, GET/DELETE {analysis_id} |
| `reports.py` | `/reports` | POST pdf, GET download/{filename} |

### Key patterns
- **Service layer**: `WazuhClient`, `OpenAIService`/`VLLMService`, `PDFService`
- **Factory pattern**: `AIServiceFactory.create(provider)` validates against AI_MODE
- **Repository pattern**: `AnalysisRepository` for all DB operations
- **Caching**: 2-level analysis cache (agent-specific → shared by check_id, 24h TTL)
- **Redis decorator**: `@cached("prefix", ttl=300)` on WazuhClient methods
- **Custom exceptions**: `WazuhAPIError`, `AIServiceError`, `CheckNotFoundError`, `AgentNotFoundError`

### Critical: Route ordering in history.py
Static routes (`/stats/cache`, `/recent`) MUST be defined before parameterized route (`/{analysis_id}`), otherwise FastAPI matches the parameter first.

### AI service return type
`analyze_check()` returns `Dict[str, Any]` with keys `report` (str) and optional `remediation_script` (dict with `script_content`, `script_language`, `validation_command`).

## Frontend (React/TypeScript/Vite)

### Stack
- React 18 + TypeScript (strict mode)
- Vite (dev proxy: `/api → http://localhost:8000`)
- TailwindCSS for styling
- TanStack React Query for server state
- i18next for i18n (English + Portuguese)
- Axios HTTP client (`services/api.ts`)
- Lucide React for icons

### Key components
- `Dashboard.tsx` — main page, manages selected agent/policy/check state
- `ChecksList.tsx` — SCA checks table with pass/fail filtering
- `AnalysisPanel.tsx` — AI analysis display with markdown rendering
- `ScriptViewer.tsx` — terminal-style remediation script display (macOS window controls)
- `SystemStatus.tsx` — service health indicators

### Path alias
`@/` maps to `src/` (configured in vite.config.ts and tsconfig.json)

## Configuration

All config via environment variables (`.env` file). Key settings:
- `WAZUH_API_URL`, `WAZUH_USER`, `WAZUH_PASSWORD` — Wazuh connection
- `AI_MODE` — `local`/`external`/`mixed`
- `OPENAI_API_KEY`, `OPENAI_MODEL` — Cloud AI
- `VLLM_API_URL`, `VLLM_MODEL` — Local AI
- `ENABLE_REDIS_CACHE` — Toggle Redis (default: false)
- `ENABLE_ANALYSIS_CACHE` — Toggle SQLite analysis cache (default: true)

Pydantic Settings in `backend/app/config.py` with `extra = "ignore"`.

## Gotchas

- **Nginx timeout**: `proxy_read_timeout` set to 180s for AI analyses that can take ~120s
- **Docker networking**: Backend uses `extra_hosts: host.docker.internal:host-gateway` to reach host services
- **SSL**: Wazuh API SSL verification disabled by default (`WAZUH_VERIFY_SSL=false`)
- **SQLite auto-creates**: No migrations needed, SQLAlchemy creates tables on startup
- **weasyprint removed**: Only `reportlab` is used for PDF generation
- **Podman compatibility**: Works with rootless Podman as Docker replacement; may need `overlay` storage driver in `~/.config/containers/storage.conf`
- **SCA policies**: Must match the agent's OS; generic `sca_unix_audit.yml` works on any Linux
