---
name: blood-security
description: Keep a feature safe. Covers request guards, access checks, sessions, password confirmation, one-time links, rate limits, secrets, uploads, the content security policy, and production settings. Use when a change touches sign-in, permissions, user input, tokens, email links, or secrets.
---

# Security

Sign-in, sessions, two-factor, and passkeys already work. Use what exists and do not write a second
version of it.

## Every handler

1. `app.identity.guard_verified(req)` first. It handles the session, the verified email, and the
   origin of a POST. `guard` skips the email check. A POST from a signed-out visitor calls
   `web.http.check_csrf(req, "", app.config.AppConfig.trust_forwarded_host())`.
2. Load the row, then ask the gate (`blood-authz`). Ids, owners, teams, and roles in a request are
   claims, not facts.
3. Answer 404 for a record that is missing and for one that belongs to somebody else.
4. Check required fields, lengths, and allowed values on the server.
5. Redirect only to local paths. For a `next` value use `app.modules.auth.safe_next(raw, fallback)`.

SQL goes through `sql"... ${value} ..."`, which binds values. Text goes through `v.text`, which
escapes it. Neither has an unsafe form you need.

## Sessions and passwords

- Sessions: `issue_session`, `rotate_session`, `revoke_session`, `revoke_user_sessions`, and
  `revoke_other_sessions` in `app.identity`. They last 7 days unused and 30 days at most.
- Anything that changes how someone signs in must ask for the current password, rotate or revoke
  sessions, and call `app.modules.auth.security_alert` or `notify_security`. Changing the email,
  starting two-factor setup, adding a passkey, and deleting the account all ask for it.
- When the email address changes, the old address is told. Keep that: it is how an owner learns of a
  takeover.
- New passwords are checked with `app.modules.auth.password_problem(password, name, email)`.

## One-time links

Use 32 random bytes. Store the hash, never the value. Give it an expiry and one use. Do not put a
token in a log, a notification, or a redirect address. Invitations and password resets in
`modules/teams` and `modules/auth` show the pattern.

## Rate limits

```blood
if app.modules.auth.rate_hit("report_export", app.modules.auth.rate_subject("user", user.id), 10i64, 3_600_000i64, app.identity.now_ms()) {
    return app.ui.error_page(429u16, "Too many requests", "Try again in an hour.")
}
```

Limit anything that sends email, costs money, or checks a secret.

| Action | Limit |
|---|---|
| Sign-in | 10 failures in 10 minutes per account and address, 30 per address |
| Two-factor codes | 5 per challenge, 10 in 10 minutes per account |
| Sign-up | 10 in 10 minutes per address |
| Password confirmation | 10 failures in 15 minutes per user |
| Reset link | 5 requests in 15 minutes per email |
| Team invitations | 30 an hour per user |

The address is known only with `TRUST_FORWARDED_HOST=1`. It is the last entry in
`X-Forwarded-For`, the one the proxy added. Earlier entries come from the visitor. Without a trusted
proxy, sign-in failures count per account, so an attacker can lock a user out for 10 minutes.

## Secrets

- `APP_KEY` encrypts two-factor secrets and signs temporary file links. When it is not set, a key file is created next to the
  database. Back the two up together. If the key is lost, people sign in with a recovery code and
  set two-factor up again.
- If a stored secret cannot be read, refuse. Never treat "cannot check" as "passed".
- Never log or show `APP_KEY`, `RESEND_API_KEY`, `AWS_SECRET_ACCESS_KEY`, cookies, tokens, or codes.
- Encrypt other values that must be read back, such as a customer's API key, with the same
  functions: see `encrypt_totp_secret` in `modules/auth/security.blood`.

## Page policy

Pages allow no scripts and no inline styles. A page that lists a file in `PageOptions.scripts`
allows scripts from this app only. Do not loosen it further.

## Uploads

Use `app.modules.storage` (`blood-storage`), never `std.sys.Fs` or a parser of your own. It checks the
type from the content, limits the size, stores under a random key, answers 404 to everyone but the
owner, and never serves HTML or SVG as such. What is left to you:

- Take photos with `app.modules.images` (`blood-images`). A photo can hold the place it was taken, and
  `storage` alone keeps that.
- Accept only the types the feature needs, and never `text/html` or `image/svg+xml`.
- Leave files private. Make one public only when the page that shows it is public.
- `respond(req, id)` does not check who is asking. Ask the gate first.
- `temporary_url` works for anyone who has it, until it expires. Keep the time short, and keep the
  address out of logs.
- Limit how often somebody may upload, with `rate_hit`, when uploads are open to everybody.

## Production

- `APP_ENV=production` turns on secure cookies and turns off `/dev/mailbox`, `/dev/storage`, `/dev/images`,
  `/dev/ui`, and links shown on the page.
- `APP_URL` is required. Without it or without email, sign-up, resets, and email changes are
  refused, and no account or token is created.
- Seeding creates the demo user only when `DEMO_PASSWORD` is set. Leave it unset.
- Set HSTS at the proxy. The app does not send it.

## Before you finish

Try the feature as a second user and signed out, send a POST without an `Origin` header, and run
`./scripts/check.sh`.
