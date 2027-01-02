# Herman Blood Starter — agent guide

Blood 0.0.30, server-rendered MPA. No React, Tailwind, npm, Inertia, or PHP. One native binary,
SQLite, native POST forms, and installable source modules you own. Start here, then read:

- `DESIGN.md` before any UI change, `CONTRACT.txt` for exact module/API signatures.
- `.agents/skills/`: `blood-development`, `blood-ui`, `blood-security`, `blood-modules`,
  `blood-testing`, `blood-deploy`, `blood-mail`, `blood-notifications`, `blood-authz`.
  Load the skill that matches the task; each has tested snippets and traps.

Requirements: Blood 0.0.30; Clang 18+ or Apple Clang 17+ on macOS arm64 / Linux arm64,
Clang 16+ on Linux x86_64 (+ `ld.lld` on Linux); supported hosts macOS 15+ arm64, Linux
x86_64, Linux arm64 (no macOS x64/Windows assets). See README Requirements.

## Commands

```sh
./scripts/setup.sh            # install/reuse blood 0.0.30 + clang, fetch locked deps
./scripts/build.sh            # release build: target/app (--opt 3 --lto full)
./scripts/build.sh --fast     # fast dev build (--opt 0)
./scripts/dev.sh              # serve on HOST/PORT (defaults 127.0.0.1:8080)
./scripts/migrate.sh          # apply forward-only migrations (also runs on boot)
./scripts/seed.sh             # idempotent demo data (demo@example.com / password123)
./scripts/check.sh            # full gate, one compiler lock: check --all-errors + native tests + fast build
./scripts/check.sh --quick    # inner loop: check --all-errors + pure VM tests (no native suite/build)
./scripts/check.sh --lint     # opt-in: also runs blood lint (advisory; ~800 style warnings, not gated)
./scripts/blood.sh <args...>  # locked Blood passthrough, e.g. test --engine vm tests/authz_tests.blood
./scripts/preflight.sh        # one-line-per-fact env/module/mail/worker health; exit 1 on fatal
./scripts/report.sh           # one-line JSON snapshot (toolchain, env, modules, routes, tests, mail, ...)
./scripts/work.sh             # run the mail worker once: target/app work [--limit N] [--db PATH]
./scripts/modules.sh list      # installed modules (also: installed | status | validate | remove <id> [--yes] [--force])
```

Direct binary: `./target/app [serve|migrate|seed|work] [--port N] [--db PATH] [--limit N]`.
`./target/app work` runs migrations then `app.modules.work(limit)` (the mail outbox worker);
`mail:work` is an alias. There is no `mail:outbox` CLI — use `GET /dev/mailbox` locally or SQLite.
Targeted tests: `./scripts/blood.sh test --engine native -k "notes"` (the wrapper resolves the
toolchain and takes the compiler lock). Bare `blood` bypasses the lock and needs the exact env
from `CONTRACT.txt`/`scripts/common.sh` if `blood` is not on PATH (preflight tells you).

**Compiler memory and locking.** Blood's compiler, not the app, is the RAM-heavy part: a cold
`blood test --engine native` peaks around 4 GB (warm cache ~2.3 GB / 4 s) and a cold
`blood build --opt 0` around 3 GB; the compiled server is ~35 MB RSS under load. Heavy calls in
`scripts/*` take one per-checkout kernel lock (`target/.compiler.lock`, `lockf` on macOS,
`flock` on Linux) and print `[blood] waiting for compiler lock ...` while they wait
(`BLOOD_COMPILER_LOCK_TIMEOUT` seconds, default 900; `0` fails fast). Do not run heavy `blood`
commands concurrently from another shell or a copy of the checkout; wait for the lock or use
the scripts. The lock is per checkout (`target/.compiler.lock`); copies can share one lock by
setting `BLOOD_COMPILER_LOCK_FILE` to a common path. Keep caches warm (do not clean
`.blood`/`~/.cache/blood` or add `--frozen` in
loops) and do not lower `BLOOD_JOBS`: it does not lower peak RSS and slows tests. Inner loop:
`./scripts/check.sh --quick` or `./scripts/blood.sh check --all-errors` plus targeted/pure
tests (`./scripts/blood.sh test --engine vm tests/authz_tests.blood` ~0.7 GB / 1 s); run full
`./scripts/check.sh` at milestones, not after every edit. `scripts/blood.sh` holds the lock
while its command runs — use `scripts/dev.sh`/`scripts/run.sh` for serving.

## Architecture map

- `app/main.blood` — boots config, SQLite, sessions, migrations, `http.serve_with`, and the
  `work` worker mode (scopes `http.Client.Host` + TLS for Resend only in work mode;
  provides AWS-LC crypto globally). CLI modes: serve / migrate / seed / work.
- `app/config.blood` — env config service (`AppConfig`): app name, env, host/port, DB path,
  APP_URL, root dir, trust-forwarded-host, cookie/require options, APP_KEY resolution
  (env or `app.key` beside the effective DB: `--db PATH`, else `DATABASE_PATH`) +
  mail fields/methods.
- `app/identity.blood` — core `users` table, sessions lookup, `guard(req)`,
  `guard_verified(req)`, `current_user`, `normalize_email`, `new_id`, password helpers glue.
- `app/authz.blood` — core authorization library: gates, policies, before hooks,
  `can`/`authorize`, team role matrix. Modules call it instead of ad-hoc role checks.
- `app/db.blood` — core migrations (users=1; `auth_session_meta`=9201/9202; no mail or
  notification tables in core) + `web.auth.sql.migrate`; the runner sorts every migration
  ascending and applies forward-only, globally unique versions; `app.db.seed()` runs module
  seeds in registry order.
- `app/routes.blood` — core routes ids 1–99 (`/`, `/health`, `/assets/{name}`), branded
  404/405 handling, delegates ids >=100 to `app.modules`.
- `app/modules.blood` — **generated** by `scripts/modules.sh`/catalog installer from the
  installed modules; never hand-edit. Exports `AUTH_ENABLED`, `ROUTE_BASE`, `installed(id)`,
  `work(limit)`, `gate()`, `nav`, `routes`, `migrations`, `seed`, `handle`.
- `modules/<id>/` — installed module source (namespace `app.modules.<id>`); edit freely.
  `tests/modules/<id>/` — module tests.
- `app/ui/ui.blood` + `public/app.css` — design-system shell/components and tokens.
- `public/` — static assets (`app.css`; `favicon.svg` may be added; the core allowlist in
  `app/routes.blood` accepts both). Module-served scripts (passkeys `/passkeys/client.js`)
  do not live in `public/`.
- `tools/modules.blood` + `scripts/modules.sh` — starter-local module manager.
- `scripts/` — setup, build, check, dev, migrate, seed, work, preflight, report, modules.
- `herman.yaml` + `Dockerfile` — deploy declaration and production image (see `blood-deploy`).
- `package.blood`/`package.lock` — Blood 0.0.30 + blood-web + AWS-LC crypto/TLS deps.

Installed modules (default, 7; routeBase order):

| Range | Module | Depends on | What it owns |
|---|---|---|---|
| 100–199 | `auth` | `mail`, `notifications` | Register/login/logout, dashboard, profile, password reset + email verification (mail-backed; honest dev fallback), TOTP 2FA + recovery codes, live sessions + per-session revoke, audit/security page, throttling, security alerts. Routes 100–125 (+ revoke 126 from hardening). `providesAuth`. |
| 200–299 | `teams` | `notifications`, `mail` | Teams, members/roles, email-bound invitations (queued email + one-time link, `/login?next=` for guests), ownership transfer confirmation page, typed-name delete, self-leave, helper API (`choices_for_user`, `role_for`, `team_name`, `is_team_owner`, `can_manage_team`), Gate policies. |
| 300–399 | `notes` | `teams` | Team-scoped shared notes + private personal notes, All/Personal/team filter + search + pagination, author/visibility labels, "Former team" orphan handling, delete confirmation page. The CRUD reference module; Gate policies. |
| 400–499 | `posts` | — | Public blog `/posts` + author drafts/publishing `/posts/manage`; safe Markdown subset; Gate policies for author actions. |
| 500–599 | `passkeys` | `auth`, `notifications` | WebAuthn sign-in (`/passkeys/sign-in`, JSON options/verify) + management (`/passkeys`); browser JS at `GET /passkeys/client.js` (no `public/` asset); routes 500–508; migrations 9301–9304; Gate policies (VIEW/UPDATE/DELETE, kind `passkey`); `passkey_added`/`passkey_renamed`/`passkey_removed` security alerts. |
| 700–799 | `notifications` | `mail` | In-app inbox `/notifications` (paginated; open/mark-read/read-all, `GET /notifications/{id}/open`), preferences `/settings/notifications`; exports `notify`, `notify_security`, `notify_invite`, `unread_count`, `email_available` (+ `*_with_base`). |
| 800–899 | `mail` | — | Outbox + worker (`./target/app work`, `worker: true`), log/Resend transports, retries/backoff, dev mailbox `GET /dev/mailbox` (non-production only). No nav item. |

`uploads` (600–699, safe image library) is catalog-only/paused and not installed by default.
Dependency graph: `mail` ← `notifications` ← `auth`, `teams`; `auth` + `notifications` ←
`passkeys`; `auth` ← `uploads`; `teams` ← `notes`; `posts` independent. The installer
enforces dependencies; remove dependents first. See `blood-modules`.

## Env (defaults in `.env.example` and `app/config.blood`)

`APP_ENV` (`local`; `production` → secure `__Host-` cookies, dev mailbox off, no prod
tokens), `APP_URL` (required in production for account/email/passkey flows: without it
registration returns 503, reset/verification emails are not sent, email change is blocked and
passkey sign-in returns 503; local uses request Host), `APP_KEY` (32-byte base64/hex; else
auto key file at `dirname(<effective DB>)/app.key` (the `--db` path when given, else
`DATABASE_PATH`), 0600 — keep with the DB; a malformed
`APP_KEY`, malformed/unsafe/uncreatable key file, or missing key in production is a fatal
configuration error → exit 1; local missing key only warns when there is no key path, e.g.
`:memory:`, leaving 2FA unavailable), `DATABASE_PATH` (`data/app.db`),
`HOST`/`PORT`, `APP_ROOT`, `TRUST_FORWARDED_HOST` (`1` only behind a trusted proxy; gates
X-Forwarded-Host/For), `MAIL_TRANSPORT` (`log` local default, `none` production default;
`log|resend`), `RESEND_API_KEY`, `MAIL_FROM` (`noreply@example.com`), `MAIL_FROM_NAME`,
`DEMO_EMAIL`/`DEMO_PASSWORD` (seed only; `password123` is demo-only and fails the password
policy by design). `.env` is read by local scripts only; production reads platform env.

## Product and security rules

- **Server is the source of truth.** Records are scoped to the signed-in user (and team
  where applicable) in SQL/policy code; never trust a client id for ownership. Foreign or
  missing records answer **404**, not 403. Use `app.authz` gates/policies (teams, notes,
  posts, passkeys register policies; `app.modules.gate()`) and the shared team role matrix;
  don't hand-roll role checks.
- **Guards + CSRF.** Every signed-in page/mutation uses `app.identity.guard(req)`; pages that
  need a verified email use `guard_verified(req)` (303 `/verify-email`). Guest POSTs call
  `web.http.check_csrf(req, "", app.config.AppConfig.trust_forwarded_host())`. There is no
  CSRF token field: Origin/Sec-Fetch-Site is checked; curl/tests must send a matching
  `Origin` header. Redirect after success with 303 (`web.http.see_other`).
- **Forms.** Validate server-side, re-render with inline `app.ui.field(..., error, ...)` +
  top `app.ui.alert(mut v, "error", ...)` and status 422, keep entered values. Destructive
  actions require a server-checked confirmation field or confirmation page (no JS `confirm`).
  Cover empty, pending, error, success (notice) states.
- **UI.** Registry & Seal: `app/ui` helpers + `public/app.css` tokens only. No inline styles
  or scripts; pages are Tier Static under a strict CSP (only passkeys loads its own
  `/passkeys/client.js`, and the dev mailbox is a local-only page). Check light/dark and
  1440px/375px; tables stack on mobile. Never edit `public/app.css` or `app/ui` ad hoc from
  a feature module without checking `DESIGN.md` and both themes.
- **Email.** Check `app.modules.mail.available()` and behave honestly when false: production
  registration returns a 503 disabled page and creates no account; email change and
  forgot/reset refuse honestly and create no tokens (forgot/reset are unavailable in local
  too when mail is off; production without `APP_URL` also disables registration/email change
  and reset/verification emails); local registration still works and shows a dev verify
  link; local `log` transport renders/logs dev links. Invites still show the link once. Prefer
  `app.modules.notifications.notify*`; use `app.modules.mail.enqueue/absolute_link` for raw
  transactional mail. Never expose tokens, links, or secrets in production HTML/logs or in
  notification bodies.
- **Auth hardening (keep it).** Password policy 10–256 bytes + denylist + no account-name/
  email tokens + change/reset reject same-as-current; rate limits on login/register/verify/
  forgot/reset/2FA/passkeys (429 generic); hashed single-use expiring tokens; TOTP secrets
  encrypted with APP_KEY (10 recovery codes, 10-min challenge, 5 attempts, replay guard);
  sessions slide 7d idle / 30d absolute, rotate on login, 2FA completion, password change,
  email change and passkey sign-in, password reset revokes all, 2FA disable revokes other
  sessions (verification/2FA enable/disable/regen do not rotate); per-session revoke
  (`POST /settings/sessions/{id}/revoke`) + audit log (hashed IP/UA only, 90d) on
  `/settings/security`; security alerts go to in-app + email (no opt-out). Use
  `app.identity.issue_session/rotate_session/revoke_session/list_sessions` for new session
  flows. Don't weaken these for demo convenience. See `blood-security`.
- **Modules.** Only core APIs + exported helpers of modules declared in `requires.modules`;
  guard optional links with `app.modules.installed("id")`. Never hand-edit `app/modules.blood`
  or `modules.lock.json`. Installed module source is owned — edit it; lock drift is expected.
- **No markdown edits** in this repo without explicit operator consent (AGENTS/DESIGN/README
  are gated); draft docs under scratchpad and report needed style/doc changes.

## Copy patterns (read the source before writing a feature)

| Need | Copy from |
|---|---|
| Owned CRUD: bounded list/detail/new/edit/delete, validation, notices, tests | `modules/notes/` |
| SQL-scoped list/search/pagination with slim rows (no bodies) | `modules/notes/repo.blood`, `modules/notes/listing.blood` |
| Card/summary projections + author manage pagination | `modules/posts/model.blood`, `modules/posts/repo.blood` |
| Bounded due-batch worker (SQL due predicate + LIMIT) | `modules/mail/outbox.blood` |
| Teams, roles, invitations, ownership transfer, danger zones | `modules/teams/` |
| Accounts, sessions, email verification, password reset, TOTP 2FA, security page | `modules/auth/` |
| Public pages + custom head + safe Markdown | `modules/posts/` |
| Passkeys / WebAuthn + JSON endpoints + external script | `modules/passkeys/` |
| In-app inbox + preferences + email notifications | `modules/notifications/` |
| Outbox worker, retries, dev mailbox | `modules/mail/` |
| Gates/policies/team roles | `app/authz.blood` |
| Schema/queries/transactions/migrations | `modules/notes/repo.blood`, `modules/teams/store.blood`, `modules/notes/routes.blood` |
| UI helpers/classes | `app/ui/ui.blood`, `public/app.css`, `DESIGN.md` |
| Tests + curl evidence | `tests/modules/notes/`, `blood-testing` skill |

How to add:

- **Page/form/route:** pick the next id inside the module's range, add `b.add(...)` +
  handler arm + page function, apply `guard`/`guard_verified`/`check_csrf`, validate, 303
  with notice, add tests. See `blood-development`.
- **List pages:** push visibility, team filter, search (`instr(lower(...))`), `COUNT(*)`, and
  `LIMIT/OFFSET` into SQL; select only list columns (never full bodies) and resolve labels via
  JOINs. See `modules/notes/repo.blood` + `listing.blood` (SQL-scoped, 10/page) and
  `modules/posts` (card/summary projections, manage pagination). Never load every visible row
  and paginate in memory, and avoid per-row queries inside render loops.
- **Workers/batches:** select only the due batch in SQL (`WHERE due ... ORDER BY ... LIMIT N`),
  claim rows before sending, and keep per-row payloads bounded; see `modules/mail/outbox.blood`.
- **Migration:** append the next version in the module's block — `auth` keeps 1001–1004 as
  applied history and adds 9001+ (flows) / 9051+ (hardening); `teams` 2001–2003; `notes`
  3001 + 9100 (team scope); `posts` 4001; `passkeys` 9301–9304; `notifications` 7001/7002;
  `mail` 8001; core users=1 and session metadata=9201/9202. New migrations for existing
  modules must be **above the legacy max 4001** (the runner sorts all migrations ascending and
  skips applied versions, so high bands apply cleanly on upgraded DBs). Never edit an applied
  migration; SQLite DDL; add the matching repo/policy code and test. Forward-only.
- **Upgrade safety:** adding new migrations to the high bands is safe for a database that
  already applied legacy 1001–4001; fresh DBs apply everything in ascending order. Never
  renumber an applied migration or add a new one below 4002.
- **Module:** extend an installed module for app features. A brand-new module needs the
  catalog installer (private repo) — don't invent ranges or edit the registry by hand. Remove
  unused modules with `./scripts/modules.sh remove <id> --yes [--force]` (dependents first).
  See `blood-modules`.

## Verification

- Iterate with `./scripts/check.sh --quick` or `./scripts/blood.sh check --all-errors` plus
  targeted/pure tests; run the full `./scripts/check.sh` (`blood check --all-errors`, native
  tests, fast build) before calling a change done. It holds the compiler lock for the whole
  gate; do not run another heavy compile concurrently. Run `./scripts/modules.sh validate`
  after touching module files/lock/registry
  (local edits are warnings, not errors). Run `./scripts/preflight.sh` when env/mail/DB
  assumptions change.
- Exercise the real forms with a captured server PID on an unused port and a matching
  `Origin` header; keep evidence under 50 lines (status codes, redirects, SQL counts).
  Never kill by name/pattern — only the PID you captured. See `blood-testing`.
- Seed creates `demo@example.com` / `password123` (overridable via `DEMO_EMAIL` /
  `DEMO_PASSWORD`) in local/preview. It is demo-only (the password policy applies to
  registration/change/reset). In production **only `auth` seeds the demo user, and only when
  `DEMO_PASSWORD` is explicitly set non-empty**; `notes`, `posts`, `teams`,
  `notifications` never create users and only attach demo content when that user exists, so
  production seeding without explicit `DEMO_PASSWORD` creates 0 demo records.
- Mail: local `MAIL_TRANSPORT=log` + `./scripts/work.sh` + `GET /dev/mailbox`; production
  needs `MAIL_TRANSPORT=resend` + `RESEND_API_KEY` + verified sender/domain + `APP_URL`.
  `/dev/mailbox` is 404 in production.
- Do not write test frameworks or npm dependencies; the starter's native tests + curl/browser
  evidence are the workflow.

## Known limits

- No React/Tailwind/npm/WASM on the default path; no client state — pages are server-rendered
  (+ `/passkeys/client.js` for WebAuthn only). No realtime push/websocket.
- Email is plain text via the outbox worker: `log` (dev/staging) or `resend` only (no SMTP,
  attachments, HTML templates, tracking); delivery granularity ~1 minute; max 5 attempts;
  unknown `MAIL_TRANSPORT` acts as `none`; production flows degrade honestly without mail.
- SQLite on a single persistent volume (`/data`): single web instance, no horizontal scaling;
  uploads (catalog-only module) live beside the DB.
- Password reset/verification depend on mail delivery; no online HIBP check (curated denylist);
  IP throttles need `TRUST_FORWARDED_HOST=1` + trusted proxy; no app-level HSTS (set at the
  proxy); TOTP key rotation is manual (changing `APP_KEY` requires re-enrollment); audit log
  is local with 90-day retention shown on the security page.
- Passkeys need HTTPS (or localhost) with a matching relying-party origin; production
  **requires `APP_URL`** (without it `/passkeys/sign-in` and ceremonies return 503
  `not_configured`; management still works; passkey requests from a Host that disagrees
  with APP_URL get 400 "Site address not allowed"). No passkeys are seeded; use a hostname (IPv6
  literal hosts are rejected); adding a passkey requires the current password (no
  passwordless-only accounts) and deleting the last one is allowed (password remains);
  email-hinted options reveal the passkey count via `allowCredentials` when >=2 exist
  (residual); blank-email options throttle per-IP only
  when `TRUST_FORWARDED_HOST=1` (plus a global 512 live-challenge ceiling). Invitations are
  email-bound, single-use, expiring, and the raw link is shown once (delivery best-effort).
  Posts Markdown is a safe subset (no raw HTML, images, or tables). Uploads module is
  catalog-only/paused.
- The module catalog (`HommeSauvage/blood-modules`) is private: the starter can list, validate
  and remove modules locally, but installing a catalog module requires that repo/installer.
