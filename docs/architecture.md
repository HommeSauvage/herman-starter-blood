# Architecture — Herman Blood Starter

Blood 0.0.30 server-rendered MPA. One native binary (`target/app`), SQLite, native POST forms,
AWS-LC crypto, and installable source modules. No Node/npm at runtime; no client framework;
the only browser script is the passkeys module's own `/passkeys/client.js` (served by the
module; no `public/` asset).

## Request lifecycle

1. `app/main.blood` builds `app.config.Config` from env, opens SQLite
   (`sql.sqlite.Open(DATABASE_PATH)`), migrates (core + `web.auth.sql.migrate` + module
   migrations), and starts `http.serve_with` with `app.routes.Site` and the provided layers
   (Host, DB, session store, AWS-LC crypto, config). CLI modes: `serve` (default),
   `migrate`, `seed`, `work [--limit N]`.
2. `app/routes.blood` handles core ids 1–99: `/` (home), `/health` (`ok`), and
   `/assets/{name}` (allowlist: `app.css`, optional `favicon.svg`; safe names only).
   Unmatched 404/405s are branded. Route ids ≥100 are delegated to `app.modules.handle`.
3. `app/modules.blood` (generated) dispatches by route id range to the owning module's
   `handle(req)`, and aggregates `nav`, `routes`, `migrations`, `seed`, `installed(id)`,
   `work(limit)`, and `gate()`.
4. A module handler runs `app.identity.guard(req)` (or `guard_verified(req)`, or
   `web.http.check_csrf` for guest POSTs), loads data through its repo, authorizes through
   `app.authz` (policy + team roles), validates form input, mutates via parameterized SQL /
   transactions, and answers a rendered page (`app.ui.page`), a 303 redirect
   (`web.http.see_other`), or a branded error (`app.ui.denied/forbidden/not_found/error_page`).
5. Pages are `web.http.page(head, .Static, false)`: strict CSP, no inline styles/scripts, all
   CSS in `public/app.css` (Registry & Seal tokens, light/dark).

List and worker paths are bounded in SQL rather than in memory: module list pages push
visibility, team filter, search, `COUNT(*)`, and `LIMIT/OFFSET` into SQL and select slim rows
(no bodies), and the mail worker selects only the due batch. See `modules/notes/repo.blood`,
`modules/posts/repo.blood`, and `modules/mail/outbox.blood`. The compiled server stays around
35 MB RSS under load; the Blood compiler is the memory-heavy part, so heavy scripts serialize
compiles through `target/.compiler.lock` (see `AGENTS.md`, "Compiler memory and locking").

## Services and effects

Modules receive a fixed service envelope (no new services): `sql.Db`, `web.auth.Store`,
`crypto.Crypto`, `std.sys.Clock`, `std.sys.Random`, `std.sys.Fs`, `std.sys.Stdio`,
`std.sys.Env`, `app.config.AppConfig`, plus `http.Client` only in `work()`.
`std.sys.Host` is provided at the root. Handlers never fail (`-> http.Response`); helpers
declare `fails { sql.Error }` / `web.auth.Error` and the handler maps failures to branded 500
pages + stderr logs. Tests wire the same layers with in-memory SQLite and AWS-LC crypto.

## Data model (core + modules)

| Owner | Tables | Notes |
|---|---|---|
| core `app/db.blood` | `users`, `schema_migrations`, `auth_session_meta` (migrations 1, 9201/9202) | `users`: id, name, email UNIQUE, password_hash, email_verified_at, created_at_ms. No mail or notification tables in core — those belong to their modules. |
| `web.auth.sql` | `auth_sessions`, `auth_tokens`, `auth_passkeys`, `auth_passkey_challenges` | Session/token/passkey storage from blood-web. |
| auth (legacy 1001–1004; 9001–9009 flows; 9051–9054 hardening) | login attempts, password resets, email verifications, TOTP secrets/challenges, recovery codes, throttles (`auth_action_throttles`; 9051 adds a time index), `auth_audit_log` (9052–9054: event/outcome, hashed IP/UA) | Hashed tokens/codes; TOTP secrets AES-256-GCM encrypted with APP_KEY; audit stores hashed IP/UA only (90-day retention); production seed skips the demo user unless DEMO_PASSWORD is explicit. |
| teams (2001–2003) | `teams`, `team_members`, `team_invitations` | Owner/admin/member; invitation token stored hashed, 7-day expiry; single owner invariant; transfer + confirmed delete. |
| notes (3001 + 9100) | `notes` (+ `team_id`) | Personal (`team_id=""`) or team-scoped; membership enforced server-side; orphaned team notes stay with the author ("Former team"). |
| posts (4001) | `posts` | Draft/published, unique slug, safe Markdown body; Gate policies for author actions. |
| passkeys (9301–9304) | core passkey/challenge tables (web.auth) + passkeys_signin_attempts, passkeys_option_events | Challenges hashed, single-use, 120s, kind+user-bound; UV required; sign-count CAS; RP from APP_URL (required in production; 503 without) or local Origin/Host; ownership via PasskeyPolicy + SQL; alerts passkey_added/renamed/removed. |
| notifications (7001–7002) | `notifications`, `notification_preferences` | In-app rows (open/read/read-all, pagination) + per-user category/channel prefs; security + invitations mandatory; product email off by default. |
| mail (8001) | `mail_outbox` | Durable outbox: queued/sent/failed, attempts, last_error, retries 1m/5m/15m/1h, max 5. |

Migrations are forward-only, globally unique, and never edited once applied. The runner takes
web.auth + core + module migrations and **sorts them all ascending** before applying. Legacy
modules already applied 1001–4001 on existing databases, so new migrations use high bands
above 4001: core users 1 + session meta 9201/9202; auth (legacy 1001–1004) + 9001–9009 +
9051–9054; teams 2001–2003; notes 3001 + 9100; posts 4001; passkeys 9301–9304;
notifications 7001/7002; mail 8001; uploads (paused) 6001+. A legacy DB applies only the new
high-band versions in ascending order; a fresh DB applies everything in one pass. Never add
a new migration below 4002. Seeds are idempotent and run in routeBase order.

## Authentication and authorization

- **Sessions**: web.auth tokens (32 random bytes, SHA-256 hash stored in `auth_sessions`),
  cookie via `web.http.session_cookie_header` (`bw_session` locally, `__Host-bw_session`
  secure in production). Core helpers `app.identity.issue_session/rotate_session/
  revoke_session/revoke_user_sessions/revoke_other_sessions/list_sessions` and
  `touch_session_from_request` (called per matched request from `app.routes.Site`) manage
  idle 7d sliding / absolute 30d TTL and core `auth_session_meta` (IP from XFF only when
  TRUST_FORWARDED_HOST=1; UA capped). Rotation on login, 2FA completion, password change,
  email change and passkey sign-in; password reset revokes all sessions; 2FA disable revokes
  other sessions; sign-out-all revokes all; per-session revoke from `/settings/security`
  (`POST /settings/sessions/{id}/revoke`). Verification and 2FA enable/disable/regen do not
  rotate. `/settings/security` also shows the 90-day audit log.
- **Guards**: `guard(req)` (login redirect / CSRF 403 / 500), `guard_verified(req)` (adds
  `/verify-email` redirect for unverified accounts), guest `check_csrf`.
- **Passwords**: Argon2id via `web.auth.hash_password/verify_password`; policy 10–256 bytes,
  curated denylist (case/separator/leet-insensitive; numeric-only/repeated rejected), no
  account-name/email tokens, change/reset reject same-as-current; login/reset/2FA throttles
  per account and trusted-proxy IP.
- **2FA**: RFC 6238 TOTP (SHA1, 30s, 6 digits, ±1 window, replay guard), encrypted secret,
  10 hashed single-use recovery codes, short-lived challenge before session.
- **Passkeys**: WebAuthn via blood-web's verifier (begin/verify registration and
  authentication), relying party from APP_URL (required in production; local derives from
  Origin/Host), same-origin JSON endpoints with CSRF + hashed single-use 120s challenges,
  UV required, sign-count CAS, ownership via PasskeyPolicy + owner-scoped SQL, alerts on
  add/rename/remove, browser script served by the module at `GET /passkeys/client.js`
  (`.Tap` CSP; no `public/` asset).
- **Authorization**: `app/authz.blood` — `Actor` (user/guest/super admin), `Resource`
  snapshots, pure `Policy` structs registered with `gate.define`, before hooks, and the
  shared team role matrix. Modules with `"policies": true` (teams, notes, posts, passkeys) export
  `register_policies(mut gate)`; generated `app.modules.gate()` builds the gate per request.
  Denials return 404 for foreign resources (`not_found()`) and 403 for role/permission
  refusals, via `app.ui.denied`.
- **Email/notifications**: `mail` owns the outbox + worker; `notifications` writes in-app
  rows and enqueues mail per category/preferences; auth/teams use notifications helpers or
  `mail.enqueue` directly. Security alerts always in-app + email. Production without mail
  degrades honestly (registration/enumeration-safe reset/email change disabled; no tokens
  created). Production without `APP_URL` is fail-closed for account email flows: registration
  503, reset/verification emails off, email change blocked, passkey sign-in 503. Seeding in
  production never creates a demo user unless `DEMO_PASSWORD` is explicitly set; only auth
  creates users (notes/posts/teams/notifications attach content only to an existing user).

## Background work

`./target/app work [--limit N]` (alias `mail:work`) runs migrations then
`app.modules.work(limit)`; the generated aggregator sums worker modules (mail). The worker
scopes `http.Client.Host` + TLS only in work mode. `log` prints messages and marks sent;
`resend` POSTs to `https://api.resend.com/emails`; failures record `last_error` and retry with
backoff. `herman.yaml` runs it every minute (UTC, 60s timeout, no overlap). Local dev wraps it
in `scripts/work.sh`; `GET /dev/mailbox` shows recent rows in non-production.

## Module system

Installed source under `modules/<id>/` (namespace `app.modules.<id>`), tests under
`tests/modules/<id>/`, manifest in the catalog (`module.json`), lockfile at
`modules.lock.json`, generated registry `app/modules.blood`, local manager
`tools/modules.blood` + `scripts/modules.sh`. Reserved route ranges: auth 100, teams 200,
notes 300, posts 400, passkeys 500, uploads 600 (catalog-only), notifications 700, mail 800.
Dependencies are enforced by the installer/local manager (no auto-install; removal refuses
while dependents exist). Installed modules are owned source: edit freely; lock drift warnings
are expected. See `CONTRACT.txt` and `blood-modules`.

## Deployment topology

Docker multi-stage builds the native binary with pinned Blood 0.0.30 + AWS-LC FFI; runtime
image holds only `target/app` + `public/`, listens on 8080, stores SQLite + auto `app.key` +
uploads (if installed) on the persistent `/data` volume. `herman.yaml` declares the build,
health (`/health`), release migration, SQLite volume + seeds, and the every-minute worker
schedule. Single web instance (SQLite). See `blood-deploy`.
