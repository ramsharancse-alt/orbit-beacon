# ArachNITT

This is the code for **ArachNITT**, the order tracking system at Orbit Express.

You have been hired as their first DevOps engineer. Read `TASK.md` for what you need to do. The full task document has the story, the rules and how we grade.

## What is in here

```
services/
  api/        Node + Express API 
  worker/     Node worker, picks up new orders from a Redis list
  frontend/   Small static site 
TASK.md       Your checklist
```

## How it works

1. The frontend calls the API (`/api/orders`).
2. The API saves the order in Postgres and pushes an event into the Redis list `order_events`.
3. The worker takes the event from Redis and updates the order in Postgres.

Postgres needs its tables created first. The SQL files are in `services/api/migrations/`.

## Running parts locally (without Docker)

You need Node 18+, Postgres and Redis running on your machine.

```bash
cd services/api && npm install && npm run migrate && npm start
cd services/worker && npm install && npm start
cd services/frontend && npm run build && npm start
```

The API listens on port 3000 and the frontend on 8080.

## Your repo

Fork this repo and start working... Put your GitHub username in your `/version` endpoint, as the task asks.

Good luck... Continue weaving..

### Why Some Items Were Deferred (L0.2)
* **Frontend API URL (`localhost:3000`) & `serve.js` path traversal:** Left as-is in Level 0 so the app still runs locally without Nginx; both will be resolved in Level 1 when Nginx serves `dist/` and proxies `/api`.
* **Non-idempotent SQL migrations:** Deferred to Level 1 so the migration runner can be integrated cleanly into the containerized startup flow.
* **Leaked `GITHUB_TOKEN` in Git history:** Removed from the working tree via `git rm`, and noted that in a real production repo this token must be rotated immediately and scrubbed from Git history (e.g., with `git filter-repo`).

## Level 0: Risk Table (L0.3)

| Problem | Severity | How Found | What I Did |
| :--- | :--- | :--- | :--- |
| `services/api/.env.production` committed with DB password and `GITHUB_TOKEN` | High | File tree & manual inspection | Deleted file with `git rm`, updated `.gitignore` to ignore `.env*` (except `.env.example`), and noted that leaked tokens must be rotated |
| SQL Injection in `GET /api/orders` (`req.query.status` concatenated into SQL) | High | Code review of `services/api/src/index.js` | Replaced string concatenation with a parameterized query (`WHERE status = $1`) |
| Secrets printed to stdout via `console.log(..., JSON.stringify(config))` | High | Code review of `services/api/src/index.js` | Removed the config dump from startup logs |
| Hardcoded DB credentials and `jwtSecret` in API and Worker | High | Code review of `config.js` and `worker/src/index.js` | Moved all credentials and config values to `process.env` |
| Stored XSS in frontend (`li.innerHTML` with unescaped customer/item fields) | High | Code review of `services/frontend/src/app.js` | Replaced `innerHTML` with `document.createElement()` and `.textContent` |
| Worker memory leak (`Buffer.alloc(256 * 1024)` pushed to `history` array per order) | High | Code review of `services/worker/src/index.js` | Removed the `history` array and buffer allocation |
| Vulnerable dependencies (`lodash@4.17.15`, outdated `express@4.17.1`) | High | Inspection of `services/api/package.json` | Uninstalled `lodash` (replaced `_.pick` with destructuring) and upgraded `express` to `4.22.3` |
| Hardcoded `http://localhost:3000/api` URL in frontend | High | Code review of `services/frontend/src/app.js` | Deferred to Level 1: will switch to `/api` once Nginx reverse proxy is configured |
| Path traversal in `services/frontend/serve.js` (`path.join(root, req.url)`) | High | Code review of `services/frontend/serve.js` | Deferred to Level 1: `serve.js` will be replaced by Nginx serving static `dist/` files in production |
| Stack traces returned in 500 error responses (`stack: e.stack`) | Medium | Code review of `services/api/src/index.js` | Logged errors server-side and returned a generic `{ error: 'Internal server error' }` |
| Fake `/health` endpoint (always returns `200` without checking DB/Redis) | Medium | Code review of `services/api/src/index.js` | Updated `/health` to run `SELECT 1` on Postgres and `ping()` on Redis, returning `503` on failure |
| Non-idempotent SQL migrations (`migrate.js` re-runs all `.sql` files and crashes) | Medium | Code review of `services/api/src/migrate.js` | Deferred to Level 1: will track applied migrations in a `schema_migrations` table when containerizing startup |

## Level 1: Containerization & Nginx

### Architecture
```mermaid
flowchart LR
    U[Browser] --> N[Nginx / Frontend :8080]
    N -->|"/"| S[Static dist/]
    N -->|"/api/*"| A[API :3000]
    A --> P[(PostgreSQL)]
    A --> R[(Redis)]
    R --> W[Worker]
    W --> P
```

* **Network Isolation:** Only `frontend` (Nginx) publishes a host port (`8080`). `postgres` and `redis` run on an `internal: true` Docker network with no exposed host ports, and `api` is only reachable through Nginx on the internal network.
* **Security & Reliability:** Pinned base images (`node:24.22.3-alpine`, `nginx:1.30-alpine`), multi-stage builds, non-root users (`appuser` / `nginx`), `.dockerignore` files, `HEALTHCHECK`s on `api`, `frontend`, `postgres`, and `redis`, transactional idempotent migrations (`schema_migrations`), and Nginx rate limiting (`10r/s`, `burst=20`), gzip, security headers (`X-Frame-Options: DENY`, `X-Content-Type-Options: nosniff`, `Referrer-Policy: strict-origin-when-cross-origin`), `server_tokens off`, caching (`no-store` for `index.html`, `1h` for static assets), and custom `50x.html`.
* **Build Metadata:** `/api/version` returns `GIT_SHA`, `BUILD_TIME`, and `GITHUB_USER` injected via Docker `--build-arg`.

### Image Sizes (Before vs. After)
| Service | Before (Disk / Content) | After (Disk / Content) | Reduction |
| :--- | :--- | :--- | :--- |
| `api` (`orbit-beacon-api`) | 1.59 GB / 401 MB | 256 MB / 63.6 MB | ~84% |
| `migrate` (`orbit-beacon-migrate`) | — | 256 MB / 63.6 MB | Shares `api` image build |
| `worker` (`orbit-beacon-worker`) | — | 250 MB / 62.8 MB | Multi-stage Alpine |
| `frontend` (`orbit-beacon-frontend`) | — | 101 MB / 28.5 MB | Multi-stage Alpine |
| `postgres:16-alpine` | — | 435 MB / 120 MB | Official Alpine |
| `redis:7-alpine` | — | 58.5 MB / 16.9 MB | Official Alpine |

### Run Locally
```powershell
cp .env.example .env
$env:GIT_SHA = (git rev-parse --short HEAD)$env:BUILD_TIME = (Get-Date).ToUniversalTime().ToString("yyyy-MM-ddTHH:mm:ssZ")
docker compose up -d --build
```
