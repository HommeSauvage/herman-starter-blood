---
name: blood-mail
description: Send transactional email and run the outbox worker in the Herman Blood starter. Covers the mail module's API (enqueue, available, absolute_link), MAIL_* env and Resend setup, ./target/app work and scripts/work.sh, retries/backoff, the outbox table, and the local /dev/mailbox page. Use when a feature sends email, when email isn't arriving, or before deploying mail changes.
---

# Email in the Blood starter

Email is an installable module: **`modules/mail`** (namespace `app.modules.mail`, route range
800–899, `"worker": true`, no nav item). Core keeps only the mail configuration fields/methods
on `AppConfig` and the `./target/app work` CLI plumbing; core has no outbox and no
`app/mail.blood`. Other modules send through `app.modules.mail` or, preferably, through
`modules/notifications` (`notify`/`notify_security`/`notify_invite`), which writes the
in-app inbox and routes the email channel.

## Configuration

| Env | Values / default | Notes |
|---|---|---|
| `MAIL_TRANSPORT` | `none` \| `log` \| `resend`; default `log` when `APP_ENV != production`, `none` in production; unknown/invalid is treated as `none`. | `log` prints the full email to stderr and marks it sent (dev/staging). `resend` requires the API key. |
| `RESEND_API_KEY` | empty | Secret. Mail is only available for `resend` when this is non-empty. Never print/log it. |
| `MAIL_FROM` | `noreply@example.com` | Must be a verified sender/domain for Resend. |
| `MAIL_FROM_NAME` | `APP_NAME` | Display name. |
| `APP_URL` | unset locally, required in production | Base for `absolute_link`; when unset the link is built from the scheme (production https, else http) + validated `Host` header. Trailing slashes are stripped. |

`available()` is true for `log`, and for `resend` only when `RESEND_API_KEY` is non-empty;
false for `none`/unknown. `./scripts/preflight.sh` reports transport validity, key presence
(never the value), and worker hints; `./scripts/report.sh` reports the effective mail config.

## Module API

```blood
// Insert a queued email. SQL-only (no extra services), returns false on failure.
pub fn enqueue(kind: str, to_email: str, subject: str, body_text: str) -> bool
    needs { sql.Db, std.sys.Clock, std.sys.Random }

// True when transport is log, or resend with RESEND_API_KEY set (reads AppConfig.mail_available()).
pub fn available() -> bool needs { app.config.AppConfig }

// Why mail is unavailable (empty when available). Never includes secret values; good for UI notes.
pub fn unavailable_reason() -> str needs { app.config.AppConfig }

// Absolute URL for a local path (APP_URL or scheme + validated Host; path normalized with "/").
pub fn absolute_link(req: http.Request, path: str) -> str needs { app.config.AppConfig }
// Pure/test helpers: absolute_link_for(host_header, path), env_scheme(), configured_origin(),
// safe_authority(raw), safe_path(raw). Constants: ROUTE_BASE 800, ROUTE_LIMIT 100, MIGRATION_VERSION 8001, MAX_ATTEMPTS 5.

// Worker entry point: dispatches up to limit due rows (CLI default 20); returns attempted count
// (sent + failed). Returns 0 when mail is unavailable, nothing is due, or limit is 0. Never fails;
// runs migrations first when invoked as ./target/app work.
pub fn work(limit: u64) -> u64
    needs { sql.Db, http.Client, std.sys.Clock, std.sys.Random, std.sys.Stdio, std.sys.Env, app.config.AppConfig }
```

Send pattern:

```blood
if app.modules.mail.available() {
    let path = "/reset-password/${raw_token}"
    let link = app.modules.mail.absolute_link(req, path)
    let body = "Use this link to reset your password:\n\n${link}\n\nIt expires in 1 hour."
    let _ = app.modules.mail.enqueue("password_reset", account.email.clone(), "Reset your password", body)
}
```

- Check `available()` and behave honestly when it is false: production auth registration/email
  change/reset must refuse with a clear message and create no tokens/accounts; invitations
  still show the raw link once and say email was not queued. Never claim an email was sent
  when it wasn't.
- `kind` is a short machine label (e.g. `verify_email`, `password_reset`, `team_invite`,
  `security_alert`); an empty kind becomes `"generic"`. Empty recipients are rejected
  (`enqueue` returns false); failures are caught, never thrown.
- Build links with `absolute_link` (never raw `Host`/`X-Forwarded-Host`), and only pass local
  paths (start with `/`). Do not put secrets beyond the single-use token in email bodies.
- Modules that call `app.modules.mail.*` directly must be installed alongside mail
  (declare `requires.modules.mail` or depend on a module that does, like notifications).
  Other modules should prefer `app.modules.notifications.notify*` so inbox + preferences are
  respected.

## Outbox, worker, retries

- Migration 8001 creates `mail_outbox` (`id`, `kind`, `to_email`, `subject`, `body_text`,
  `status`, `attempts`, `last_error`, `created_at_ms`, `sent_at_ms`). Rows start `queued`;
  statuses are `queued`, `sent`, `failed` (failed after `MAX_ATTEMPTS = 5`).
- Worker: `./target/app work [--limit N]` (alias `mail:work`) runs migrations and calls the
  generated `app.modules.work(limit)`, which sums `app.modules.mail.work(limit)`. Local wrapper:
  `./scripts/work.sh [--limit N] [--db PATH] [--build]`. `herman.yaml` schedules
  `./target/app work` every minute (UTC, 60s timeout, overlap forbid) so production delivery
  happens within ~1 minute.
- Transports: `log` prints the full message (To/From/Subject/body) to stderr and marks sent;
  `resend` POSTs JSON `{from, to: [address], subject, text}` to `https://api.resend.com/emails` with
  `Authorization: Bearer <RESEND_API_KEY>`; 2xx marks sent, errors are recorded in
  `last_error` with the attempt count. Retry backoff is 1m, 5m, 15m, 1h with max 5 attempts;
  exhausted rows stop retrying. `none`/unknown leaves rows queued (no delivery).
- The worker needs outbound HTTPS for Resend; the binary links AWS-LC/TLS and the runtime
  image keeps `ca-certificates`. Tests never use the network.
- There is **no `mail:outbox` CLI anymore**; inspect the outbox with `GET /dev/mailbox`
  (local) or SQLite:
  `SELECT id, kind, to_email, subject, status, attempts, last_error, created_at_ms FROM mail_outbox ORDER BY created_at_ms DESC LIMIT 20;`

## Local dev mailbox (`GET /dev/mailbox`)

- Served by the mail module only in development: 404 in production (`APP_ENV=production`).
  Plain `APP_ENV=local` is open for local debugging; any other non-production env also
  requires a signed-in user. It is not linked from the nav (mail has no nav item).
- Lists the 50 most recent outbox rows (recipient, kind, subject, status badge, attempts,
  created/sent times, `last_error`, full escaped body, id) with a warning that it exposes
  bodies/sign-in links and is development-only. Empty state explains how to enqueue + run
  `./scripts/work.sh`.
- Typical local loop: trigger a flow (register, forgot-password, team invite) → run
  `./scripts/work.sh` (with `MAIL_TRANSPORT=log`) → open `/dev/mailbox` (signed in if needed)
  or read the server log. With `MAIL_TRANSPORT=log` mail is "available", so auth queues
  verify/reset emails and also renders the dev link inline (reset links are logged too);
  registration also works with mail off locally and shows a dev verification link, while
  forgot/reset show an honest unavailable page without mail. So flows are testable without
  Resend.

## Resend setup (production)

1. Verify the sending domain in Resend; pick a `MAIL_FROM` on that domain.
2. Set platform env: `APP_ENV=production`, `APP_URL=https://<origin>`,
   `MAIL_TRANSPORT=resend`, `RESEND_API_KEY=<secret>`, `MAIL_FROM`, `MAIL_FROM_NAME`.
3. Deploy; confirm the worker schedule runs (`herman.yaml`) and outbox rows move
   `queued → sent`; a failure appears in `last_error` and retries with backoff.
4. Test registration/reset/invite; never expose tokens in production HTML.

## Testing and troubleshooting

- Tests: use `MAIL_TRANSPORT=log` in `test_config()`, assert `available()`, enqueue rows, call
  `app.modules.mail.work(20)`, check row status/attempts and that `/dev/mailbox` renders
  locally and returns 404 under production config. Keep resend payload/retry tests offline
  (no real HTTP); see `tests/modules/mail/`.
- Mail not arriving: check the row exists and `status`/`attempts`/`last_error`; confirm the
  worker runs (`scripts/work.sh` locally / schedule in production) and
  `MAIL_TRANSPORT`/`RESEND_API_KEY` are effective; Resend requires a verified domain and
  valid key; `APP_URL` must be the public origin for links.
- Known limits: plain-text mail only (no HTML templates/attachments), Resend is the only real
  provider, worker granularity ~1 minute, max 5 attempts, no open/click tracking, no sync send
  (enqueue only), outbox rows are kept for inspection (no automatic purge), unknown
  `MAIL_TRANSPORT` silently behaves as `none` (preflight warns).
