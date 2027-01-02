---
name: blood-security
description: Security rules for features built on the Herman Blood starter. Covers authentication guards, CSRF, server-side ownership and team authorization (app.authz), SQL safety, XSS, sessions and revocation, APP_KEY/TOTP secrets, rate limiting, uploads, email token hygiene, CSP, and production configuration. Use whenever a change touches auth, permissions, user input, forms, uploads, email, or secrets.
---

# Security in the Blood starter

The starter ships a real security baseline — verified email, TOTP 2FA, passkeys, team roles,
hashed tokens, rate limits, secure cookies, CSP, outbox email, APP_KEY-encrypted TOTP secrets.
Your job is to **use the existing pieces** and not punch holes in them. When in doubt, read the
module you are copying (`modules/auth`, `modules/teams`, `modules/notes`, `modules/passkeys`,
`app/authz.blood`) and do what it does.

## 1. Authentication & sessions

- Use `app.identity.guard(req)` on every signed-in page and mutation (303 `/login` when
  anonymous/expired, 403 on CSRF, CSRF enforced on POST). Use
  `app.identity.guard_verified(req)` on surfaces that require a verified email (dashboard,
  security settings, 2FA, passkeys management, notifications preferences, uploads, app data);
  it adds a 303 to `/verify-email` while `email_verified_at == 0`. Profile/settings-profile
  stays reachable unverified so users can fix their address.
- Guest POSTs (login, register, forgot-password, passkey sign-in) must call
  `web.http.check_csrf(req, "", app.config.AppConfig.trust_forwarded_host())` and return 403 on
  failure. Never disable CSRF "for an API" without an equivalent credential check.
- Sessions are issued only through the auth module's helpers (mint token → store hash →
  `Set-Cookie` via `app.config.AppConfig.cookie_options()`). `APP_ENV=production` switches to
  `__Host-` secure cookies; never set the cookie name or `Secure` flag yourself.
- Session lifetime: idle TTL 7 days (sliding; refreshed when under 1 day remains, touched at
  most once per 60s), absolute TTL 30 days. Core `app.identity` helpers:
  `issue_session`, `rotate_session(req, user_id, old_session_id)`, `revoke_session`,
  `revoke_user_sessions`, `revoke_other_sessions`, `list_sessions`, `client_ip`,
  `user_agent`, `touch_session_from_request` (called per matched request from
  `app.routes.Site`). Rotation happens on login, 2FA completion, password change, email
  change and passkey sign-in. Password reset revokes all sessions; 2FA disable revokes other
  sessions (keeps the current one); sign-out-all revokes all. Email verification and 2FA
  enable/disable/recovery regen do **not** rotate. Core `auth_session_meta` records
  IP/UA/last-seen; `/settings/security` lists active sessions (current-session marker, IP,
  UA, last seen), per-session revoke (`POST /settings/sessions/{id}/revoke`), sign-out-all,
  and recent security activity (`auth_audit_log`, owned by the auth module; hashed IP/UA
  only, 90-day retention). IP fields are populated from `X-Forwarded-For` only when
  `TRUST_FORWARDED_HOST=1`; otherwise unknown/empty.
- Password changes, resets, 2FA disable, email changes and "sign out all" revoke sessions
  server-side; keep that behavior when you add flows, and use the `app.identity` session
  helpers instead of hand-minting sessions.
- Do not write login/session code in feature modules unless you are extending auth. Use
  `current_user` / `current_principal` for read-only identity and the guard for protection.
- Email change resets verification (`email_verified_at = 0`), invalidates old verification
  tokens, and requires mail to be available in production (otherwise refuse honestly). Keep
  that invariant.
- **Passkeys (WebAuthn):** use core `web.auth` begin/verify registration + authentication.
  Relying party from `APP_URL` scheme/host/port; **production requires `APP_URL`** (without
  it the sign-in page and ceremony JSON return 503 `not_configured`; management still works).
  Local/dev without APP_URL derives from Origin (POST) or Host+scheme (GET) and requires
  Origin/Host agreement; when APP_URL is set, requests whose Host/Origin disagrees are
  rejected on sign-in/ceremonies (400 "Site address not allowed"). X-Forwarded-Host/Proto/For
  only when `TRUST_FORWARDED_HOST=1`; IPv6 literal hosts are rejected (use
  localhost/hostname). Challenges are hashed, single-use,
  kind+user-bound, 120s expiry; user verification is required; sign counts advance by SQL
  CAS. Ownership is enforced by `PasskeyPolicy` (VIEW/UPDATE/DELETE on
  `Resource.owned("passkey", id, owner_id)`; guest/foreign/unowned → 404) plus owner-scoped
  SQL. Adding a passkey re-confirms the current password; add/rename/delete emit
  `passkey_added`/`passkey_renamed`/`passkey_removed` security alerts via notifications.
  Passkeys are additive: adding one requires the current password (no passwordless-only
  accounts); deleting the last passkey is allowed because the password remains.
  Limits: sign-in 10 failures/10m per account/credential bucket + trusted-proxy XFF bucket;
  options 30/10m per bucket; 512 live challenges global ceiling; password re-confirm
  throttled per user+IP. No seeded passkeys; no `PASSKEYS_*` env; email-hinted options with
  >=2 passkeys reveal the count via `allowCredentials` length (residual); blank-email
  options throttle per-IP only with `TRUST_FORWARDED_HOST=1`.

## 2. Authorization (who may do what)

- **Server-side only.** Every record read/write is scoped in SQL or through a policy helper
  using the signed-in user (and team membership where applicable). A client-supplied id,
  hidden field, `team_id`, role, or owner id is never trusted.
- Foreign/missing records answer **404** (not 403) so existence is not leaked. Fetch by id,
  then apply the policy/ownership check; never render or mutate a foreign row. See
  `modules/notes/policy.blood`, `modules/posts/policy.blood`.
- Use the core authorization library `app.authz` (gates + policies + team role matrix) for
  abilities: `viewAny`/`view`/`create`/`update`/`delete` and custom abilities call
  `can`/`authorize` or the equivalent helpers documented in `CONTRACT.txt` and
  `app/authz.blood`. Do not hand-roll role string comparisons in new code; the shared team
  roles are `owner` > `admin` > `member` with the invariants below.
- Team invariants: a team always has exactly one owner; the owner cannot be removed or have
  their role changed; ownership transfers atomically (old owner → admin, new owner → owner,
  refuse self-transfer, target must be a current member); only the owner can transfer/delete;
  owner/admin manage invitations and members; admins cannot remove other admins; any
  non-owner may leave; deleting a team removes memberships + invitations and leaves notes
  orphaned for their author (never delete another user's notes).
- Team-scoped notes: personal (`team_id == ""`) are private to the author; team notes are
  readable/editable/deletable by every **current** member of that team; non-members get 404
  on show/edit/update/delete; creating/assigning a note to a team requires membership
  server-side; orphans (team deleted) stay accessible to their author as personal/former team
  and can be cleared to personal.
- Optional integrations check `app.modules.installed("passkeys")` (or similar) before linking
  to another module; never reference an absent module's namespace.

## 3. Input, SQL, and output (XSS)

- Parameterize SQL with `sql"… ${value} …"`; never concatenate user input into SQL. Order
  by whitelisted columns only.
- Escape everything through `v.text(...)` / helpers; never build HTML strings from user input
  or emit raw markup. The starter's Markdown renderer (posts) is a safe subset: raw HTML is
  escaped and unsafe URLs are blocked; do not add `innerHTML`/`@html`-style escapes.
- Validate on the server after trimming/normalizing: required fields, length limits
  (`std.text.char_count`), allowed enum values, email shape, absolute local paths only for
  redirects (`next`, `return`). Never redirect to an off-site URL from user input.
- Preserve submitted values on error re-render, and escape them every time.
- File paths from user input (upload names, etc.) are display-only; storage paths are random
  ids and validated absolute paths. No path traversal.

## 4. Secrets, tokens, and crypto

- `crypto.awslc.Sys` + `crypto.awslc.Live` are the audited crypto layers (AWS-LC + Argon2);
  tests also use them. Never swap in `crypto.Unaudited` or hand-roll password hashing.
  Passwords: `web.auth.hash_password(pw, salt)` / `verify_password(pw, phc)`.
- `APP_KEY` (32 random bytes; 64 hex or base64/base64url) encrypts reversible secrets at rest
  (TOTP secrets via AES-256-GCM with user-bound AAD; auth tokens/recovery codes are hashed
  only). When unset, the app auto-creates a persistent key file beside the effective DB
  (`--db PATH` if given, else `DATABASE_PATH`): `dirname(effective DB)/app.key` (e.g.
  `data/app.key`; mode `0600`, 65 bytes = 64 hex + newline) and reuses it;
  `app_key_file_path` is `""` for `:memory:`. A malformed
  `APP_KEY`, an unsafe (group/other-accessible) or malformed key file, an uncreatable key
  file, or a missing key in production is a **fatal configuration error** in any env: main
  prints a non-secret message and exits 1 (`std.sys.Process.exit(1)`). Local missing key only
  warns when there is no key path (`:memory:`), leaving 2FA unavailable (fails closed).
  Never commit or log it; `.env.example` has a commented `# APP_KEY=` block and
  `.gitignore` covers `*.key` and `data/`. Keep the key file with the DB on the persistent
  volume. Rotation is manual: changing/losing `APP_KEY` makes existing TOTP secrets
  undecryptable (users re-enroll); back it up with the DB.
- Token hygiene: verification, password-reset, invite, 2FA challenge and passkey challenges are
  random, stored **hashed**, single-use, and expiring. Recovery codes are single-use and hashed.
  Compare in constant time where the auth module does; never log raw tokens or recovery codes.
- Never log or echo secrets: `RESEND_API_KEY`, `APP_KEY`, `DEMO_PASSWORD`, session cookies,
  raw tokens, TOTP secrets, passwords. `scripts/preflight.sh` and `scripts/report.sh` report
  presence only. Production never renders tokens/links in HTML, never logs reset links, and
  never sends reset/verification email without `APP_URL`. Local/`log` transport renders dev
  links inline (verify/reset) and logs reset links.
- Honest degradation: check `app.modules.mail.available()` and say what happened. Production
  registration without mail or `APP_URL` returns a 503 registration-disabled page and creates
  no account; email change and forgot/reset refuse honestly and create no tokens. Forgot/reset
  also show the unavailable page locally when mail is off. Registration still works in
  local/dev without mail (dev verification link); with `log` transport, auth renders/logs dev
  links in addition to queueing email. Never render tokens/links in production HTML or pretend
  an email was sent; email change resets verification, queues a new verify email + alert and
  rotates the session.

## 5. Rate limiting and abuse

All limits return a generic 429 ("Too many attempts. Wait a few minutes and try again.") and
are stored in `auth_action_throttles` (expired rows pruned). IP limits only apply when
`TRUST_FORWARDED_HOST=1` and `X-Forwarded-For` is present (trusted client IP = first XFF
entry); per-email/global limits and the 60s resend/forgot account cooldowns always apply.
Never trust `X-Forwarded-*` when the flag is off.

| Action | Limits |
|---|---|
| Login | 10 failures/10min per email; 20 failures/10min per trusted IP; 60 attempts/10min per IP; 500 failures/10min global |
| Register | 10/10min per IP |
| Verification resend | 3/15min per email + 10/15min per IP (+ 60s account cooldown) |
| Forgot password | 5/15min per email + 10/15min per IP (+ 60s account cooldown) |
| Reset POST | 10/15min per IP + 5/15min per token |
| 2FA challenge | 5 attempts per challenge + 10/10min per IP |
| 2FA management | 10/10min per user |
| Password change failures | 10/15min per user |
| Passkey sign-in | module: 10 failures/10min per account/credential bucket + trusted-proxy XFF bucket (only with TRUST_FORWARDED_HOST=1); options 30/10min per bucket; global 512 live challenges |
| Passkey add/rename/delete | current-password re-confirm throttled per user + IP; add options/register also 10/10min per IP under hardening |

- Forgot-password always shows the same generic confirmation whether or not the email exists
  (do not make it an account oracle). Never expose the reset link/token in production HTML.
  Reset tokens are hashed, single-use, 30-minute; 60s/account cooldown keeps the generic
  response; local/dev renders/logs the link, production never does; reset revokes all
  sessions and redirects `/login?reset=1`. Production without `APP_URL` is fail-closed:
  registration 503, reset/verification emails off, email change blocked, passkey sign-in 503.
- Login failures spend comparable work for unknown emails (timing mitigation); keep it.
- Password policy (register, change, reset): 10–256 bytes; curated common/breached denylist
  (case/separator/leet-insensitive; numeric-only and repeated-char rejected); reject
  passwords containing account name tokens (3+ chars) or the email local part (3+ chars);
  change/reset reject the same password as the current one (Argon2id). The seed's
  `DEMO_PASSWORD`/`password123` is local/preview demo-only and does not satisfy the policy
  — never ship it to production, never create demo users in production unless
  `DEMO_PASSWORD` is explicitly set, and never loosen the policy for tests/demo accounts.
- Production seeding: only `auth` creates the demo user, and only with an explicit non-empty
  `DEMO_PASSWORD`; `notes`/`posts`/`teams`/`notifications` never create users (they only
  attach demo content when the demo user exists). Never add a seed that creates a known-
  credential user in production.

## 6. Uploads and media (when the uploads module is installed)

- Accept only real raster images by **content sniffing/magic bytes** (PNG/JPEG/WebP/GIF),
  never by filename or client `Content-Type`; reject SVG/HTML/PDF and polyglots. Enforce a
  request/file size ceiling, required file, and sensible dimension limits.
- Store under the uploads directory beside SQLite (derived from `DATABASE_PATH`; on the
  platform that is `/data/uploads` on the persistent volume — never container-ephemeral
  paths). Random ids + safe extension; preserve no client paths.
- Serve bytes with the stored type, `X-Content-Type-Options: nosniff`,
  `Content-Disposition: inline` with a sanitized filename, and `Cache-Control`. Owner always
  may read; others only when `is_public` is on; unauthorized/missing → 404. Escape alt/filename
  everywhere; previews use `/media/{id}/file`. Owner-scoped update/delete with server-side
  confirmation; delete the file and row (no dangling public URLs).
- The uploads module is catalog-only in the default starter; if it is installed, also run
  `./scripts/preflight.sh` to confirm the uploads dir is writable and on persistent storage.

## 7. Email & notifications

- Send through `app.modules.notifications` (`notify`, `notify_security`, `notify_invite`)
  or, for raw transactional mail, `app.modules.mail.enqueue(kind, to, subject, body)` after
  checking `available()`. Links must be absolute and built with
  `app.modules.mail.absolute_link(req, "/path")` (APP_URL or validated Host; never raw
  `Host`/`X-Forwarded-Host` when untrusted).
- Email bodies are plain text; escape/quote user-controlled names sensibly and don't include
  secrets. In-app notification bodies are rendered through `v.text` (escaped) and
  `action_path` must be a local path.
- Categories: `security` alerts always go to in-app + email (no opt-out); `team` defaults to
  in-app + email; `product` defaults to in-app only (email opt-in). Respect preferences
  server-side for team/product; never let a user opt out of security alerts.
- Invitations are email-bound, single-use, expiring (7 days); the raw link is shown once to
  the inviter because delivery isn't guaranteed. Accepting requires the signed-in email to
  match the invite email; mismatches get a clear explanation (and safe sign-in redirect via
  `next` on local paths only).

## 8. Headers, CSP, production config

- Pages are Tier Static (`web.http.page(..., .Static, false)`): no inline style/script, no
  external origins. Only passkeys loads an external script — its own same-origin
  `/passkeys/client.js` served by the module (`web.http.page(head, .Tap, false)` +
  `Head.Tag.script('/passkeys/client.js', false)` deferred; `script-src 'self'`; no
  `public/` asset); never loosen CSP for convenience. The core asset allowlist serves
  `app.css` (+ optional `favicon.svg`) only.
- `APP_ENV=production` → secure `__Host-` cookies, `HOST=0.0.0.0`, `/dev/mailbox` disabled
  (404), dev tokens not rendered, production registration/email change require mail, and
  `APP_URL` is fail-closed for account/email/passkey flows (registration 503, reset/
  verification emails off, email change blocked, passkey sign-in 503; boot warns when unset).
  `TRUST_FORWARDED_HOST=1` only behind a proxy that overwrites `Host`/`X-Forwarded-Host`
  and is unreachable directly; otherwise CSRF compares Origin with Host (APP_URL origin is
  also accepted for guest CSRF).
- Keep `APP_KEY` and `RESEND_API_KEY` in platform secrets, never in the repo or `.env`
  committed files. Set `APP_URL` to the public https origin in production.
- Persistence: SQLite, uploads, and the generated key file belong on the persistent volume
  (`/data` on the platform); never point production at container-local paths.
- Run `./scripts/preflight.sh` before deploying; warnings about production mail/APP_URL/
  trust must be resolved or consciously accepted.

## 9. Review checklist (walk it before calling a feature done)

- [ ] Every page/mutation has `guard` (or `guard_verified`); guest POSTs check CSRF.
- [ ] Every read/write scoped server-side; foreign ids → 404; roles enforced with `app.authz`.
- [ ] No raw SQL concatenation; no raw HTML output; lengths/enums validated; redirects local.
- [ ] Tokens random, hashed at rest, single-use, expiring; no secret/token in logs or prod HTML.
- [ ] Rate limits preserved on credential/token endpoints; forgot-password is non-enumerating.
- [ ] Destructive actions require server-checked confirmation; team invariants hold.
- [ ] Email checks `available()`; honest UX when mail is off; links use `absolute_link`.
- [ ] No new CSP/inline exceptions; no secrets in repo; `./scripts/check.sh` passes.
- [ ] Test with two users (owner/member/stranger), CSRF missing/foreign Origin, and curl
      headers; keep evidence under 50 lines.
