# Recipe — accounts hardening: verification, 2FA, passkeys, sessions

The starter ships hardened auth: `auth@0.2.0` (flows `9001–9009`, hardening `9051–9054`,
legacy applied history `1001–1004`), `passkeys@0.2.0` (`9301–9304`, requires `auth` +
`notifications`), plus `notifications` and `mail`. Use it as configured; do not loosen it
for convenience. Full invariants are in `blood-security` and `blood-authz`.

## Email verification

- Registration creates an unverified account (`email_verified_at = 0`), mints a hashed
  single-use 24h verification token and enqueues a verification email when mail is available
  (production without mail — or without `APP_URL` — returns a 503 registration-disabled page
  and creates no account; local/dev still works without mail and redirects to
  `/verify-email?sent=1&dev=<token>`).
- `GET /verify-email` shows status + resend; `POST /verify-email/resend` (CSRF, 60s cooldown,
  throttles) re-enqueues; `GET /verify-email/{token}` verifies the matching owner only and
  redirects signed-in users to `/dashboard?verified=1`, others to `/login?verified=1`.
  Verification does **not** rotate the session.
- Unverified users can reach profile/settings-profile (to fix their address) but verified-only
  surfaces use `app.identity.guard_verified(req)` → 303 `/verify-email` (dashboard, security,
  2FA, passkeys management, notifications preferences, app data). The shell shows a pending
  verification banner automatically.
- Changing email resets verification, invalidates old tokens, enqueues a new email when mail
  is available, rotates the session and emits a security alert; production without mail or
  `APP_URL` blocks email change honestly.

## Password reset

- Forgot-password works in production via mail + `APP_URL`: POST always returns the same
  generic confirmation; existing accounts get a hashed single-use 30-minute token + email with
  an absolute link; local/`log` also renders the link inline and logs it; production never
  renders the token in HTML. Production without `APP_URL` shows "not configured" and creates
  no tokens.
- Reset GET/POST work in both envs; success revokes all sessions and redirects to
  `/login?reset=1`. When mail is unavailable, GET/POST show an honest unavailable page and
  create no tokens (local too). Tokens are hashed, single-use, 30-minute; 60s/account cooldown
  keeps the generic confirmation; local/dev renders/logs the link, production never does.
  Hardening adds 5/15m per email + 10/15m per IP + 10/15m per IP/5/15m per token limits.

## TOTP two-factor authentication

- `/settings/two-factor`: begin (fresh password confirm) → show secret/QR/otpauth setup →
  enable by verifying a 6-digit code → recovery codes shown once. Disable and regenerate
  recovery codes require current password + valid TOTP/recovery code.
- TOTP: RFC 6238 SHA1, 30s step, 6 digits, ±1 window, replay prevention; base32 secret
  encrypted at rest with `APP_KEY` (AES-256-GCM, user-bound AAD); 10 single-use hashed
  recovery codes (`XXXXX-XXXXX`, shown once, format-insensitive on entry). Base auth enforces
  2FA management throttle 10 failures/10m; hardening adds the broader throttle table.
- Login: valid password → short-lived hashed challenge cookie (`bw_2fa` locally,
  `__Host-bw_2fa` + Secure in production; 10 min, max 5 attempts → 5th wrong redirects to
  `/login?challenge=locked`) → `/two-factor-challenge` (TOTP or recovery code) → session.
  Cancel (`/two-factor-challenge/cancel` or POST `cancel=1`) clears the challenge.
- `APP_KEY` is required for encryption: 32-byte hex/base64 value, else auto key file
  `dirname(effective DB)/app.key` (the `--db PATH` if given, else `DATABASE_PATH`; 0600,
  64 hex + newline; keep it with the DB). A malformed
  `APP_KEY`, unsafe/malformed key file, or uncreatable key file is a **fatal configuration
  error (exit 1) in any env**; a missing key in production (e.g. `:memory:`) also exits 1;
  local missing key with `:memory:` only warns and 2FA stays unavailable (fails closed).
  Rotating the key invalidates existing TOTP secrets (users re-enroll). Run
  `./scripts/preflight.sh` to check key state without printing it.
- Disabling 2FA revokes other sessions (keeps the current one) and emits a security alert;
  enabling/regenerating recovery codes also alert (in-app + email, no opt-out).

## Passkeys (WebAuthn)

`passkeys@0.2.0` (requires `auth ^0.2.0` + `notifications ^0.2.0`, `policies: true`,
migrations `9301–9304`: `passkeys_signin_attempts`, `passkeys_option_events` + indexes)
uses core `web.auth` WebAuthn verification and the core `auth_passkeys`/`auth_passkey_challenges`
tables.

- **Routes (500–508):** GET `/passkeys/sign-in` (500), POST `/passkeys/sign-in/options`
  (501), POST `/passkeys/sign-in/verify` (502), GET `/passkeys` (503, verified management),
  POST `/passkeys/register/options` (504), POST `/passkeys/register/verify` (505), POST
  `/passkeys/{id}/rename` (506), POST `/passkeys/{id}/delete` (507), GET
  `/passkeys/client.js` (508).
- **Management:** `GET /passkeys` lists the user's passkeys (label, created/last used), add
  form (label + current password), rename inline, confirm delete; verified-only, CSRF via
  guards, owner-only (PasskeyPolicy VIEW/UPDATE/DELETE + owner-scoped SQL; foreign/guest →
  404). Login page links to passkeys and security page links to management when
  `app.modules.installed("passkeys")`.
- **Sign-in:** `GET /passkeys/sign-in` (optional email → discoverable or email-hinted) +
  same-origin JSON options/verify (guest CSRF, hashed single-use challenges, 120s expiry,
  UV required, sign-count CAS, generic errors, rate limited) mint a full session. No seeded
  passkeys (`seed()` returns 0).
- **Relying party:** `APP_URL` scheme/host/port when set; **production requires `APP_URL`**
  (without it the sign-in page and ceremony JSON return 503 `not_configured`; management
  still works); requests whose Host/Origin disagrees with APP_URL are rejected on the
  sign-in page/ceremonies (400 "Site address not allowed"). Local/dev without APP_URL derives
  from Origin (POST) or Host+scheme (GET) and requires Origin/Host agreement;
  X-Forwarded-Host/Proto/For only when `TRUST_FORWARDED_HOST=1`. Use a hostname (IPv6 literal
  hosts are rejected); HTTPS or localhost required. No `PASSKEYS_*` env vars exist.
- **Browser JS:** served by the module at `GET /passkeys/client.js` (`text/javascript;
  charset=utf-8`, `Cache-Control: no-store`, `X-Content-Type-Options: nosniff`). Pages use
  `web.http.page(head, .Tap, false)` + `Head.Tag.script('/passkeys/client.js', false)`
  (deferred); no `public/` asset and no core asset allowlist entry. No inline scripts;
  handle browsers without WebAuthn and the 503 not-configured state clearly.
- **Security:** fail-closed verification, challenge single-use/120s/kind+user-bound, UV
  required, sign-count CAS, credential ownership on rename/delete, password re-confirmation to
  add a passkey, no credential data in logs. Limits: sign-in 10 failures/10m per
  account/credential bucket + trusted-proxy XFF bucket; options 30/10m per bucket; global 512
  live challenges ceiling; add/rename/delete throttled per user+IP.
- **Alerts:** `passkey_added`, `passkey_renamed`, `passkey_removed` via
  `notifications.notify_security` (action `/passkeys`; in-app always, email when mail is
  configured).
- **Known limits:** passkeys are additive — adding one requires the current password, so
  there are no passwordless-only accounts; deleting the last passkey is allowed because the
  password remains. Email-hinted options with >=2 passkeys reveal the passkey count via
  `allowCredentials` length (residual); blank-email options throttle per-IP only when
  `TRUST_FORWARDED_HOST=1` (global 512 live-challenge ceiling always); IPv6 literal hosts are
  rejected; production needs `APP_URL` matching the public Host.

## Sessions, audit, and alerts

- `/settings/security` shows 2FA state, passkeys link (when installed), active sessions
  (current marker, IP, UA, last seen), per-session revoke (`POST /settings/sessions/{id}/revoke`),
  sign-out-all, and recent security activity from `auth_audit_log` (hashed IP/UA only, 90d).
- Idle 7d sliding / absolute 30d sessions (touch at most once/60s via
  `app.identity.touch_session_from_request`). Rotate on login, 2FA completion, password change,
  email change and passkey sign-in (`app.identity.rotate_session`); password reset revokes all
  sessions; 2FA disable revokes other sessions; sign-out-all revokes all. Verification and 2FA
  enable/disable/regen do not rotate. IP fields only from `X-Forwarded-For` when
  `TRUST_FORWARDED_HOST=1` behind a trusted proxy.
- Security alerts go to in-app + email via notifications for: password changed/reset, 2FA
  enabled/disabled, recovery codes regenerated, email changed, passkey added/renamed/removed.
  Never include secrets/tokens/links in alert bodies.
- Password policy: 10–256 bytes, curated denylist (case/separator/leet-insensitive;
  numeric-only/repeated rejected), no name/email tokens, change/reset reject same-as-current;
  applies to registration, change, reset. The seed's `password123` is local/preview demo-only.
- Production seeding: only auth creates the demo user and only with explicit non-empty
  `DEMO_PASSWORD`; notes/posts/teams/notifications never create users, so production seed
  without `DEMO_PASSWORD` creates 0 demo records. `.env.example` has a commented `# APP_KEY=`
  and `.gitignore` has `*.key`.

## Verify

- `./scripts/check.sh`; tests cover verification/reset (mail available/unavailable, no token
  leak in production HTML), TOTP enable/login/replay/recovery/disable, passkey
  register/sign-in/challenge replay/owner-only rename-delete, CSRF, throttles, session revoke.
- Live: verify email via dev mailbox/inline link, enable 2FA and sign in with a code
  (`oathtool`/authenticator), sign in with a passkey using a Chromium virtual authenticator
  when available, revoke a session and confirm it stops working. Keep evidence short; never
  log codes/secrets.
- Known limits: no online HIBP (curated denylist); IP throttles/IP metadata need
  `TRUST_FORWARDED_HOST=1` + `X-Forwarded-For`; no app-level HSTS (set at the proxy); TOTP key
  rotation is manual; audit log is local (90d); reset/verify depend on mail + `APP_URL`
  delivery/config; email verification does not rotate the session; production without
  `APP_URL` is fail-closed for registration/reset/verification/email change/passkey sign-in.
