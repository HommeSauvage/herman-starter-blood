# Herman Blood Starter

A fast, typed, server-rendered starting point for Herman projects, written in Blood 0.0.30 with
blood-web. One native binary, SQLite, native POST forms, AWS-LC crypto, and installable source
modules you own. No React, Tailwind, npm, Inertia, or PHP — and no client JavaScript on the
default path (only passkeys loads its own same-origin `/passkeys/client.js`).

## Requirements

- **Blood 0.0.30** — `./scripts/setup.sh` installs the pinned release when missing.
- **C toolchain** — Clang 18+ or Apple Clang 17+ on macOS arm64 / Linux arm64 (e.g. Debian 12
  arm64: `clang-19` + `lld-19`), Clang 16+ on Linux x86_64; `ld.lld` on Linux for
  `--lto` release builds. `./scripts/toolchain.sh check` / `./scripts/preflight.sh` report
  the compiler and floor.
- **git** and **curl** — fetch the locked dependencies and the pinned compiler/toolchain.
- **Supported hosts** — macOS 15+ arm64, Linux x86_64, Linux arm64 (these are the only pinned
  Blood release assets; no macOS x64 or Windows build is shipped by this starter). The Docker
  image uses `debian:trixie-slim` with clang 19/lld 19, satisfying the Linux arm64 floor.

The design language is **The Registry & Seal** (ledger paper, blue-black ink, one seal red):
see `DESIGN.md`. Agents should start with `AGENTS.md`, then the matching skill under
`.agents/skills/`.

## What is already wired

- Server-rendered pages via `http.App` and `web.http.page` (Tier Static CSP, native forms).
- SQLite, forward-only migrations, core `users` table, sessions with metadata/revocation, and
  CSRF-protected forms.
- AWS-LC (audited) crypto + TLS layers (`crypto.awslc`, `tls.awslc`) replacing the old
  `crypto.Unaudited` placeholder; Argon2id password hashing.
- Core authorization library `app.authz` (gates, policies, before hooks, team role matrix).
- Hardened accounts: verified email, TOTP 2FA with 10 single-use recovery codes, passkeys,
  password policy (10–256 bytes, denylist, no name/email tokens, same-as-current rejected),
  session metadata with sliding 7d idle / 30d absolute TTL, rotation and per-session revoke,
  login/reset/2FA/passkey throttles, security alerts (in-app + email), and a 90-day
  security-activity audit (hashed IP/UA only) on `/settings/security`.
- APP_KEY-encrypted TOTP secrets (`APP_KEY` env or auto `app.key`, 0600, beside the effective
database: `--db PATH` if given, else `DATABASE_PATH`).
- Core mail config + worker CLI (`./target/app work`), with email delivered by the `mail`
  module's durable outbox.
- Installable source modules under `modules/`:

| Module | Range | Depends on | What you get |
|---|---|---|---|
| `auth` | 100–199 | `mail`, `notifications` | Register, login, logout, dashboard, profile, password change, password reset (mail-backed; honest dev fallback), email verification, TOTP 2FA + recovery codes, live sessions with per-session revoke, security audit page, rate limits, security alerts. |
| `teams` | 200–299 | `notifications`, `mail` | Teams, members and roles, email-bound invitations (queued email + one-time link, `/login?next=` for guests), ownership transfer confirmation page, typed-name delete, self-leave, helper API + Gate policies for notes. |
| `notes` | 300–399 | `teams` | Team-scoped shared notes + private personal notes, All/Personal/team filters, search, pagination, author/visibility labels, "Former team" orphan handling, delete confirmation page. The CRUD reference module. |
| `posts` | 400–499 | — | Public blog at `/posts` (published only, paginated) plus author drafts/publishing at `/posts/manage`, with a safe Markdown subset; Gate policies for author actions. |
| `passkeys` | 500–599 | `auth`, `notifications` | WebAuthn passkey sign-in (`/passkeys/sign-in`, JSON options/verify) and management (`/passkeys`); browser JS at `GET /passkeys/client.js` (no `public/` asset); routes 500–508; migrations 9301–9304; Gate policies; `passkey_added`/`passkey_renamed`/`passkey_removed` alerts. |
| `notifications` | 700–799 | `mail` | In-app inbox `/notifications` (open/mark-read/read-all, pagination), channel preferences `/settings/notifications`, and the email channel; `notify`, `notify_security`, `notify_invite`, `unread_count`, `email_available` (+ `*_with_base`). |
| `mail` | 800–899 | — | Outbox + worker (`./target/app work`), `log`/`resend` transports, retries/backoff, dev mailbox `GET /dev/mailbox` (non-production only). |

`uploads` (600–699, safe image library) is catalog-only/paused and not installed by default.
All seven default modules are 0.2.0 (auth, teams, notes, posts, passkeys, notifications, mail).
Migrations are forward-only and sorted ascending by the runner;
new migrations for existing modules use high bands above the legacy max 4001 (e.g. notes
9100, passkeys 9301–9304, auth 9001+/9051+, core session metadata 9201/9202), so databases
upgraded from the legacy 1001–4001 set apply them cleanly. See `CONTRACT.txt` for the full
matrix. Installed modules are owned source: edit them freely. The private `blood-modules` catalog
(installer, payloads, lockfile provenance) is the companion repo; the starter includes a
local manager for list/validate/remove.

## Run it

```sh
./scripts/setup.sh        # Blood 0.0.30 + clang check/install, fetch locked deps
./scripts/migrate.sh      # forward-only migrations (also run on boot)
./scripts/seed.sh         # idempotent demo data
./scripts/dev.sh          # serve on http://127.0.0.1:8080 (or ./target/app --port 8080)
```

Open http://127.0.0.1:8080 and sign in with `demo@example.com` / `password123` (override with
`DEMO_EMAIL` / `DEMO_PASSWORD`). Those credentials are **demo-only**: the password policy
(10–256 chars, denylist, no account-name tokens) applies to registration, password change and
reset — change the demo password before exposing the app.

`./scripts/check.sh` runs `blood check --all-errors`, `blood test --engine native`, and a fast
build (151 native tests). `./scripts/check.sh --lint` additionally runs `blood lint` (opt-in
and advisory: 0 errors, ~800 style warnings; not part of the default gate).
`./scripts/check.sh` takes the starter's compiler lock for the whole gate; while iterating use
`./scripts/check.sh --quick` (check + pure VM tests) or targeted `./scripts/blood.sh ...`
runs. Blood's compiler is the memory-heavy part: a cold full native test peaks around 4 GB
(warm ~2.3 GB / 4 s) and a cold fast build around 3 GB, while the compiled server runs at
~35 MB RSS and stays flat under load. The scripts serialize heavy compiles so concurrent
agents wait instead of multiplying that peak; see `AGENTS.md` ("Compiler memory and locking").
`./scripts/preflight.sh` prints one line per environment fact (toolchain, DB, modules,
mail, worker, APP_KEY, passkeys; exit 1 only on fatal issues). `./scripts/report.sh` prints one JSON line for
agents. `./scripts/modules.sh list|validate|remove` manages installed modules locally.

## Local email and the worker

With `APP_ENV=local` the default `MAIL_TRANSPORT=log` prints full messages to stderr and marks
them sent; auth also renders dev links when mail is unavailable so flows work without a
provider. Queue + deliver + inspect:

```sh
# trigger a flow (register, forgot-password, team invite), then:
./scripts/work.sh                 # target/app work [--limit N] — processes queued outbox rows
open http://127.0.0.1:8080/dev/mailbox   # local-only dev mailbox (sign-in required if APP_ENV != local)
```

For real delivery set `MAIL_TRANSPORT=resend`, `RESEND_API_KEY`, `MAIL_FROM` (verified
sender/domain), `MAIL_FROM_NAME`, and `APP_URL`. `herman.yaml` schedules
`./target/app work` every minute in production. `/dev/mailbox` returns 404 in production.
Without mail, production registration/email change/password reset stay honestly disabled and
create no tokens.

## Configuration

Copy `.env.example` to `.env` for local overrides (environment variables win; local wrapper
scripts read `.env`; production reads platform-injected env only).

| Variable | Default | Notes |
|---|---|---|
| `APP_NAME` | `Herman Blood Starter` | Display name. |
| `APP_ENV` | `local` | `production` → secure `__Host-` cookies, dev mailbox off, no tokens in HTML. |
| `APP_URL` | `http://127.0.0.1:8080` | Public origin for absolute email links and the passkey relying party. **Required in production**: without it registration returns 503, reset/verification emails are not sent, email change is blocked and passkey sign-in returns 503; it must match the public Host (passkey requests from another Host get 400). Set the https origin. |
| `APP_KEY` | unset | 32-byte key (64 hex or base64/base64url) encrypting TOTP secrets. If unset, a 0600 key file `app.key` (64 hex + newline) is auto-created beside the effective database (`--db PATH` if given, else `DATABASE_PATH`); keep it with the DB. Malformed `APP_KEY`, malformed/unsafe/uncreatable key file, or a missing key in production is a fatal configuration error (exit 1); local missing key only warns when there is no key path (e.g. `:memory:`), leaving 2FA unavailable. Changing/losing it requires TOTP re-enrollment. Never commit it (`*.key` is gitignored). |
| `DATABASE_PATH` | `data/app.db` | SQLite file. Platform injects `/data/db`; Docker defaults `/data/app.db`. The binary's `--db PATH` flag (and `--db` passed by `scripts/*.sh`) overrides it; the auto `app.key` follows the effective DB. |
| `HOST` / `PORT` | `127.0.0.1` / `8080` | Production defaults `0.0.0.0`; the image sets `HOST=0.0.0.0`. |
| `APP_ROOT` | `.` | Directory containing `public/`. Image sets `/app`. |
| `TRUST_FORWARDED_HOST` | `0` | `1` only behind a trusted proxy that overwrites `X-Forwarded-Host`/`X-Forwarded-For`; enables forwarded-host CSRF trust and per-IP throttles/audit IPs. |
| `MAIL_TRANSPORT` | `log` local / `none` production | `none` \| `log` \| `resend`; unknown behaves as `none`. |
| `RESEND_API_KEY` | empty | Secret; required for `resend`. Never printed by preflight/report. |
| `MAIL_FROM` | `noreply@example.com` | Verified sender for Resend. |
| `MAIL_FROM_NAME` | `APP_NAME` | Display name. |
| `DEMO_EMAIL` / `DEMO_PASSWORD` | `demo@example.com` / `password123` | Seed only. In production only `auth` creates the demo user and only when `DEMO_PASSWORD` is set explicitly; `notes`/`posts`/`teams`/`notifications` never create users, so production seeding without explicit `DEMO_PASSWORD` creates 0 demo records. |

## Module catalog and local management

Modules are copy-in Blood source with `module.json` manifests, lockfile hashes, reserved route
ranges, and compile-time registry generation. The catalog and installer live in the private
`blood-modules` repo; the starter ships with the modules above installed (all 0.2.0 except
`posts`/etc. as delivered). Migrations are forward-only and sorted ascending; new migrations
for existing modules use high bands above the legacy max 4001 (e.g. notes 9100, passkeys
9301–9304, auth 9001+/9051+, core session metadata 9201/9202) so upgraded databases apply
them cleanly. See `CONTRACT.txt` for the full matrix.

```sh
./scripts/modules.sh list                  # installed modules, ranges, deps, worker, files
./scripts/modules.sh installed             # ids only
./scripts/modules.sh status                # count, registry sync, drift/residue
./scripts/modules.sh validate [--strict]   # lock/registry/deps/pins; local edits are warnings
./scripts/modules.sh remove <id> --yes [--force]
```

Installed modules are yours: edit them for product work. Lock hashes drift as you edit
(warnings, not errors); no command refreshes them — reinstall from the catalog with `--force`
to reset. Removing an edited module needs `--force`; untracked files are never deleted. The
installer refuses missing/unsatisfied dependencies and refuses removing a module another
installed module requires. Reinstalling/adding catalog modules requires the `blood-modules`
installer. See `CONTRACT.txt` for the module contract and `blood-modules` skill for workflows.

List pages and workers are bounded in SQL: the notes list filters, searches, counts, and
paginates in SQL (10 rows per page, no note bodies loaded for the table), posts keeps a slim
card projection and paginates the author manage page, and the mail worker selects only the due
batch (see `modules/notes`, `modules/posts`, `modules/mail`). New modules should follow those
patterns rather than loading all rows and filtering in memory.

## Layout

```
app/            core config, identity/authz, mail config, DB, routes, UI, entry
modules/        installed source modules + tests under tests/modules/
tests/          core and module test blocks (native Blood tests)
public/         static assets (app.css; favicon.svg optional)
scripts/        setup, build, check, dev, migrate, seed, work, preflight, report, modules, blood (locked passthrough)
tools/          modules.blood — starter-local module manager
.agents/skills/ agent skills for Blood development, UI, security, modules, testing, deploy, mail, notifications, authz
docs/           architecture + recipes (feature walkthroughs)
herman.yaml     deploy declaration for Herman Hosting
Dockerfile      multi-stage production image (AWS-LC FFI build, pinned Blood 0.0.30)
```

## Deploy

The multi-stage `Dockerfile` compiles the native server (AWS-LC linked, pinned Blood 0.0.30,
`--opt 3 --lto full`) and the runtime image serves it on port 8080 with only `target/app` and
`public/`. `herman.yaml` declares the build, health at `/health`, release migration, SQLite on
the `/data` volume (preview seed + production first seed), and the every-minute mail worker
schedule. Runtime env is injected by the platform: `APP_ENV=production`, `APP_URL`,
`APP_KEY` (or a persisted key file on `/data`), `DATABASE_PATH`, and mail settings as needed.
See `blood-deploy` and `./scripts/preflight.sh`.

Persistence: SQLite, the generated `app.key` (if used), and — when the uploads module is
installed — `$(dirname DATABASE_PATH)/uploads` (e.g. `/data/uploads`) all live on the
persistent `/data` volume. Run one web instance (SQLite is not shared across replicas).

## Verify

```sh
./scripts/check.sh
./scripts/preflight.sh
./scripts/report.sh
./scripts/modules.sh validate
```

For live proof, start `./target/app` with a captured PID on an unused port and exercise the
real forms with a matching `Origin` header (see `blood-testing`); keep evidence short. The
demo seed is idempotent and every module has native tests under `tests/modules/<id>/`.

## Known limits

No client-side framework, WASM, or realtime push; plain-text transactional email via `log` or
`resend` only (no SMTP/HTML/attachments/tracking), delivered by a one-minute worker with max
5 attempts; SQLite single-instance; uploads is catalog-only; passkeys need HTTPS with a
matching origin (`APP_URL` required in production; no seeded passkeys; hostname RP, no IPv6
literal hosts; email-hinted options reveal passkey count when >=2; blank-email options
per-IP throttle only with `TRUST_FORWARDED_HOST=1` + global 512 live-challenge ceiling);
no online HIBP check (curated denylist); IP throttles and IP metadata require
`TRUST_FORWARDED_HOST=1` + `X-Forwarded-For`; no app-level HSTS (set at proxy); TOTP key
rotation is manual; audit log is local (90-day retention); email verification does not rotate
the session (login/2FA completion/password change/email change/passkey sign-in rotate;
password reset revokes all; 2FA disable revokes other sessions); invitations show their link
once (best-effort delivery); Posts Markdown is a safe subset (no raw HTML/images/tables).
Compiler memory: a cold full native test peaks around 4 GB (warm ~2.3 GB) and a cold fast
build around 3 GB; scripts serialize heavy compiles so only one runs at a time. The compiled
server stays around 35 MB RSS and flat under load. See `AGENTS.md` ("Compiler memory and
locking").
