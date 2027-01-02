---
name: blood-deploy
description: Build, run and deploy the Herman Blood starter. Covers the Dockerfile (AWS-LC FFI build, pinned Blood 0.0.30), herman.yaml hosting declaration, production env (APP_ENV, APP_URL, APP_KEY, MAIL_*, RESEND_API_KEY, TRUST_FORWARDED_HOST), the ./target/app work mail worker schedule, persistent /data storage (SQLite, uploads, key file), local Docker smoke tests, and known deployment limits. Use before changing Dockerfile/herman.yaml, deploying, or debugging production behavior.
---

# Building and deploying the Blood starter

The starter is one native binary (`target/app`) plus the `public/` asset tree and a SQLite
file. There is no Node, Bun, npm, or package manager at runtime. `herman.yaml` is the deploy
declaration for the clique hosting plane; `Dockerfile` produces the production image.

## Local commands

```sh
./scripts/setup.sh            # ensure blood 0.0.30 + clang, fetch locked deps
./scripts/build.sh            # release: blood build app.main -o target/app --opt 3 --lto full
./scripts/build.sh --fast     # dev: --opt 0
./scripts/dev.sh              # serve on HOST/PORT (builds fast if target/app missing)
./scripts/migrate.sh          # target/app migrate
./scripts/seed.sh             # idempotent demo data
./scripts/work.sh             # run the mail worker once: target/app work [--limit N] [--db PATH] [--build]
./scripts/preflight.sh        # environment facts; exit 1 only on fatal issues
./scripts/report.sh           # one-line JSON snapshot (toolchain, env, modules, routes, tests, mail, ...)
./scripts/modules.sh validate # module lock/registry consistency
./scripts/check.sh            # full gate under the compiler lock: check --all-errors + native tests + fast build
./scripts/check.sh --quick    # inner loop: check --all-errors + pure VM tests
./scripts/blood.sh <args...>  # locked Blood passthrough (targeted test/build/lint)
```

Heavy compiler calls in these scripts take a per-checkout kernel lock
(`target/.compiler.lock`; `lockf` on macOS, `flock` from util-linux on Linux) and wait with a
visible `[blood] waiting for compiler lock ...` message (`BLOOD_COMPILER_LOCK_TIMEOUT` seconds,
default 900; set `BLOOD_COMPILER_LOCK_FILE` to share one lock across copies). The lock is not
held while `target/app` serves. A cold full native test peaks
around 4 GB (warm ~2.3 GB) and a cold fast build around 3 GB; serialize rather than running
several at once. `scripts/check.sh --quick` and targeted `scripts/blood.sh` runs are the light
inner loop. Linux hosts/CI running the scripts need `flock`; Docker builds invoke `blood`
directly and are unaffected by the local lock.

Start a throwaway server on an unused port with a captured PID (never `pkill`):
`APP_ENV=local APP_URL=http://127.0.0.1:18080 DATABASE_PATH=target/dev.db ./target/app --port 18080 --db target/dev.db`.
`--db PATH` overrides `DATABASE_PATH` for the binary and the auto `app.key` is created beside
that effective database; `preflight.sh`/`report.sh` inspect `DATABASE_PATH` (set it to the same
path when checking a `--db` override).

## Production environment

`herman.yaml` injects the port; set the rest in the platform env (never commit secrets, never
rely on `.env` in production — `.env` is only read by local wrapper scripts):

| Variable | Production value | Why |
|---|---|---|
| `APP_ENV` | `production` | Secure `__Host-` cookies, dev mailbox off, no tokens in HTML, registration/email change require mail. The image sets this. |
| `HOST` / `PORT` | `0.0.0.0` / `8080` | Bind inside the container; image sets HOST, platform injects PORT from `herman.yaml`. |
| `DATABASE_PATH` | `/data/db` (platform) or `/data/app.db` | SQLite lives on the persistent volume; the image defaults `/data/app.db`. |
| `APP_ROOT` | `/app` | Serves `/app/public` assets. |
| `APP_URL` | `https://<public-origin>` | Absolute links in email and the passkey relying party. **Required in production**: without it registration returns 503, reset/verification emails are not sent, email change is blocked and passkey sign-in/ceremonies return 503 (management still works); boot only warns. Must match the public Host (passkey requests from another Host get 400 "Site address not allowed"). Use a hostname origin (IPv6 literal hosts rejected). |
| `APP_KEY` | 32-byte base64/hex (optional but recommended) | Encrypts TOTP secrets at rest. If unset the app generates a persistent key file `app.key` beside the effective database (`--db PATH` if given, else `DATABASE_PATH`; mode 0600, 65 bytes = 64 hex + newline; e.g. `/data/app.key`) and reuses it; keep it with `/data`. A malformed `APP_KEY`, unsafe (group/other-readable) or malformed key file, uncreatable key file, or missing key in production (e.g. `:memory:`) is a **fatal configuration error (exit 1)** in any env; local missing key only warns when there is no key path, leaving 2FA unavailable. Losing/rotating it invalidates existing TOTP secrets (users re-enroll). Never log or commit it (`*.key` gitignored). |
| `MAIL_TRANSPORT` | `resend` (or `none`) | `resend` delivers via Resend; `none` disables mail (auth registration/email change/reset unavailable in production). `log` only prints to stderr (staging only). Local default is `log`. |
| `RESEND_API_KEY` | secret | Required when `MAIL_TRANSPORT=resend`; absence makes mail unavailable. |
| `MAIL_FROM` / `MAIL_FROM_NAME` | verified sender / app name | Sender identity; defaults `noreply@example.com` / `APP_NAME`. |
| `TRUST_FORWARDED_HOST` | `1` only behind a trusted proxy | Trusts `X-Forwarded-Host`/`X-Forwarded-For` (CSRF origin + per-IP throttling). Leave off/unset unless the proxy overwrites them and the app is unreachable directly. |
| `DEMO_EMAIL` / `DEMO_PASSWORD` | optional | Used by `seed`. Production seeding skips the demo user unless `DEMO_PASSWORD` is explicitly non-empty; only `auth` creates the demo user (`notes`/`posts`/`teams`/`notifications` never create users and only attach demo content when it exists, so an unset `DEMO_PASSWORD` yields 0 demo records). Leave unset in production unless you intentionally want demo data. |

`APP_ENV=production` behavior to preserve: secure cookies, `/dev/mailbox` returns 404, dev
links/tokens never appear in HTML, and mail-dependent flows degrade honestly when mail is
unavailable (no account/token created; clear message).

## Worker and scheduled mail

- The `mail` module (`worker: true`) owns the outbox and worker. `./target/app work [--limit N]`
  runs migrations, then `app.modules.work(limit)` (currently `app.modules.mail.work`); it
  processes queued rows, retries with backoff (1m, 5m, 15m, 1h; max 5 attempts), and marks
  sent rows. `mail:work` is an alias.
- `herman.yaml` schedules `./target/app work` every minute (`* * * * *`, UTC, timeout 60s,
  overlap forbid). Delivery latency is therefore up to ~1 minute; requeue/retry is automatic.
- Local development: run `./scripts/work.sh` (or `./scripts/work.sh --db target/dev.db`)
  after triggering mail, or let mail sit queued. With `MAIL_TRANSPORT=log` the worker prints
  the full message to stderr; `GET /dev/mailbox` (local only; sign-in required when
  `APP_ENV != local`) lists recent outbox rows including bodies. There is no `mail:outbox` CLI.
- Resend setup: create an API key, verify the sending domain in Resend, set `APP_URL`,
  `MAIL_FROM` (must be on the verified domain), `MAIL_FROM_NAME`, `MAIL_TRANSPORT=resend`,
  `RESEND_API_KEY`; deploy; trigger a verification/reset/invite email; check the outbox row
  `status`/`attempts`/`last_error` in SQLite (or local `/dev/mailbox` before deploying).
- If `mail` is removed from the starter, `app.modules.work` returns 0; keep or drop the
  schedule accordingly (notifications/auth/teams depend on mail, so removals cascade).

## Docker

- **Compiler/platform floor (Blood 0.0.30):** Clang 18+ or Apple Clang 17+ on non-Windows
  AArch64 (macOS arm64, Linux arm64), Clang 16+ on Linux x86_64, plus `ld.lld` on Linux for
  `--lto` builds. Supported hosts are macOS 15+ arm64, Linux x86_64, Linux arm64 (pinned
  Blood assets exist only for these; no macOS x64 or Windows build). The Docker build stage's
  `debian:trixie-slim` clang 19 / lld 19 satisfies the Linux arm64 floor.
- Multi-stage: `debian:trixie-slim` build stage installs `clang`, `lld`, `libc6-dev`, `git`,
  `curl`, `ca-certificates`; downloads the pinned Blood 0.0.30 release for `TARGETARCH`
  (`amd64`/`arm64`) with SHA-256 verification; `blood pkg fetch`; copies the repo;
  `blood build app.main -o target/app --opt 3 --lto full --offline --frozen`.
- **AWS-LC/TLS FFI**: `package.blood` depends on `crypto.awslc` + `tls.awslc` with
  `allow_ffi: true`; AWS-LC is downloaded/linked at build time (needs network in the build
  stage, clang/lld/libc6-dev present). Keep `package.lock` in sync. The runtime stage keeps
  `ca-certificates` for outbound HTTPS (Resend). FFI libs are statically linked into
  `target/app`; no extra runtime packages are required.
- Runtime stage copies only `target/app` and `public/` into `/app`, sets `WORKDIR /app`,
  `APP_ENV=production HOST=0.0.0.0 PORT=8080 DATABASE_PATH=/data/app.db APP_ROOT=/app`, creates
  `/data`, exposes 8080, CMD `/app/target/app`. The image runs as root on purpose (the
  platform's managed-volume helper writes `/data` as root; SQLite files must stay writable).
- Build args: `BLOOD_VERSION` (default 0.0.30) and `TARGETARCH`; keep version/SHA tables in
  sync with `scripts/toolchain.sh` and `package.blood`.

```sh
docker build -t herman-blood-starter .
docker run --rm -p 8080:8080 -v "$PWD/data:/data" -e APP_URL=http://localhost:8080 herman-blood-starter
docker run --rm -v "$PWD/data:/data" herman-blood-starter /app/target/app migrate
docker run --rm -v "$PWD/data:/data" herman-blood-starter /app/target/app seed
docker run --rm -v "$PWD/data:/data" -e MAIL_TRANSPORT=log herman-blood-starter /app/target/app work --limit 5
```

Smoke test the image: `GET /health` → `ok`; sign in with the seeded demo account; confirm
`/dev/mailbox` → 404 under `APP_ENV=production`; run `work` against the volume; restart and
confirm SQLite data persists.

## herman.yaml (strict schema: only build/runtime/databases/schedules)

- `build`: `mode: dockerfile`, `dockerfile: Dockerfile`, `context: .`.
- `runtime`: `port: 8080`, `health: /health`, `releaseCommand: ./target/app migrate` (one-shot,
  idempotent; the server also migrates on boot), `processes: { web: {} }`.
- `databases.main`: SQLite, platform-managed volume at `/data`, platform backups,
  `preview.seedCommand: ./target/app seed`, `production.firstSeedCommand: ./target/app seed`.
  In production that seed is a no-op for demo data unless `DEMO_PASSWORD` is set explicitly
  (auth prints "skipping demo seed in production"; notes/posts/teams/notifications never
  create users). Leave `DEMO_PASSWORD` unset in production unless you want the demo account.
- `schedules`: the mail worker (`*/1 * * * *`, UTC, `./target/app work`, 60s timeout,
  `overlap: forbid`). Do not add other top-level keys.
- After changing `Dockerfile`/`herman.yaml`/`package.blood`/`package.lock`/`public`, rebuild
  the image and re-run `./scripts/preflight.sh` with production env values; run
  `./scripts/check.sh`.

## Persistence and limits

- Persistent state lives under `/data` on the managed volume: SQLite database, the generated
  `APP_KEY` file (if `APP_KEY` env is unset), the uploads directory when the uploads module is
  installed (`$(dirname DATABASE_PATH)/uploads`), and WAL files. Never point
  `DATABASE_PATH` at an ephemeral container path (uploads live beside it).
- Single replica: SQLite + local uploads do not support horizontal scaling; run one web
  process (the default). Backups are platform-managed for SQLite; uploads/key files on `/data`
  share the volume. Restoring a DB without its `APP_KEY` invalidates encrypted TOTP secrets.
- Known limits: passkeys need HTTPS and `APP_URL` in production (without APP_URL the sign-in
  page/ceremonies return 503; no seeded passkeys; IPv6 literal hosts rejected; email-hinted
  options reveal passkey count when >=2); only `log`/`resend` mail transports (no SMTP),
  plain-text transactional mail, worker granularity one minute, no HTML mail/templates, no
  background queue beyond the mail worker, no client-side JS framework or WASM on the default
  path, uploads catalog-only. Production Docker builds need network for the pinned compiler
  and AWS-LC; cold builds are slower than local fast builds.
