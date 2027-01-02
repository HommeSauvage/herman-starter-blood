# Recipe — send transactional email

Use notifications for user-facing events and the mail module for raw transactional mail
(verification, password reset, invitations, security alerts, custom notices). Email is a
durable outbox + worker: enqueue now, deliver via `./target/app work`.

## 1. Choose the right API

- **In-app inbox (+ optional email):** `app.modules.notifications.notify(req, user_id,
  category, kind, title, body, action_path)` — categories `team`/`product`; security alerts
  use `notify_security`. See `blood-notifications`.
- **Invitation email to a non-user:** `app.modules.notifications.notify_invite(req, to_email,
  team_name, inviter_name, invite_path)`.
- **Raw transactional mail:** `app.modules.mail.enqueue(kind, to_email, subject, body_text)`
  and `app.modules.mail.absolute_link(req, "/path")`. Check
  `app.modules.mail.available()` first.

Modules calling `app.modules.mail.*` must have mail installed (declare
`requires.modules.mail`; auth/teams get it via notifications dependencies or direct
requires). Never call an absent module's namespace.

## 2. Send pattern

```blood
if app.modules.mail.available() {
    let path = "/reset-password/${raw_token}"
    let link = app.modules.mail.absolute_link(req, path)
    let body = "Use this link to reset your password:\n\n${link}\n\nThis link expires soon."
    let queued = app.modules.mail.enqueue("password_reset", account.email.clone(), "Reset your password", body)
    if !queued {
        // surface a generic error; do not claim the email was sent
    }
} else {
    // Honest fallback: production refuses with a clear message and creates no token;
    // local dev may render the link inline.
    let reason = app.modules.mail.unavailable_reason()
}
```

- `kind` is a short label (`verify_email`, `password_reset`, `team_invite`,
  `security_alert`, …); empty becomes `"generic"`.
- Links must be absolute and built with `absolute_link` (APP_URL when set, else scheme +
  validated Host). Only pass local paths starting with `/`. Never put secrets beyond a
  single-use token in the body.
- `enqueue` is SQL-only and returns false on failure (empty recipient, DB/random error); it
  never throws. Handle false honestly.
- Plain text only; no HTML, attachments, or templates. Keep copy short and specific.

## 3. Local development

```sh
# APP_ENV=local, MAIL_TRANSPORT defaults to log
./scripts/dev.sh                 # or ./target/app --port 8080 --db data/app.db
# trigger the flow (register, forgot password, invite…)
./scripts/work.sh                # processes queued rows (log -> stderr, marks sent)
open http://127.0.0.1:8080/dev/mailbox   # 50 recent outbox rows incl. bodies (dev only)
```

- In local/log mode auth renders dev links inline when mail is unavailable, so flows work
  without running the worker. The worker marks queued rows sent. `/dev/mailbox` is 404 when
  `APP_ENV=production`; non-local dev envs require sign-in.
- `mail_outbox` statuses: `queued`, `sent`, `failed` (after `MAX_ATTEMPTS=5`); retries back
  off 1m, 5m, 15m, 1h; `last_error` holds the failure reason. Inspect with SQLite:
  `SELECT kind, to_email, subject, status, attempts, last_error FROM mail_outbox ORDER BY created_at_ms DESC LIMIT 20;`
- In the template preview no worker runs automatically; queued mail waits for
  `./scripts/work.sh` (or production's every-minute schedule).
- The worker is bounded: it selects only the due batch in SQL (`WHERE due ... ORDER BY ...
  LIMIT N`), so a large outbox never loads every queued body into memory. Keep message bodies
  compact and let sent/failed rows be pruned on the schedule.

## 4. Production (Resend)

1. Verify the sending domain in Resend; choose `MAIL_FROM` on that domain.
2. Set platform env: `APP_ENV=production`, `APP_URL=https://<origin>`,
   `MAIL_TRANSPORT=resend`, `RESEND_API_KEY=<secret>`, `MAIL_FROM`, `MAIL_FROM_NAME`.
3. Deploy; `herman.yaml` runs `./target/app work` every minute (timeout 60s, overlap forbid).
4. Trigger a flow; confirm the outbox row moves `queued → sent`; failures show `last_error`
   and retry. `/dev/mailbox` stays 404 in production; never expose tokens/links in HTML.
5. Without mail (`MAIL_TRANSPORT=none` or resend without key), production registration/email
   change/password reset stay honestly disabled and create no tokens; invitations still show
   the raw link once; in-app notifications still work. Production without `APP_URL` is also
   fail-closed: registration 503, reset/verification emails off, email change blocked, passkey
   sign-in 503. Production seed skips the demo user unless `DEMO_PASSWORD` is explicit.

## 5. Verify

- `./scripts/preflight.sh`: transport validity, key presence (never the value), worker
  schedule, dev mailbox hint. `./scripts/report.sh | jq .mail`.
- Tests with `MAIL_TRANSPORT=log` in `test_config()`: `available()`, enqueue row, run
  `app.modules.mail.work(20)`, assert status/attempts; `/dev/mailbox` renders locally and is
  404 under production config. Keep resend payload/retry tests offline (no real HTTP).
- Live: two users for invitations, real form posts with matching `Origin`, then worker +
  mailbox/SQLite check.
