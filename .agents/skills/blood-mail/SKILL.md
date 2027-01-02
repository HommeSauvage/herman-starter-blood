---
name: blood-mail
description: Send email and run the outbox worker. Covers app.modules.mail (enqueue, available, absolute_link), MAIL_* settings, Resend setup, delivery and retries, and the local /dev/mailbox. Use when a feature sends email or an email is not arriving.
---

# Email

Email goes into a table first and is sent by a worker, so a slow provider never slows a page down.
For something a user should know about, prefer `app.modules.notifications.notify`, which adds it to
their inbox and respects their preferences. Use `mail` directly for links they asked for, such as
a password reset.

```blood
if app.modules.mail.available() {
    let link = app.modules.mail.absolute_link(req, "/invoices/${id}")
    let _ = app.modules.mail.enqueue("invoice_sent", customer_email, "Invoice ${number}", "Your invoice is ready:\n\n${link}\n\nIt is due on ${due}.")
}
```

- Write the body as plain text. The worker also sends an HTML version made from it
  (`modules/mail/html.blood`): blank lines become paragraphs, and a link alone on a line becomes a
  button.
- Check `available()` first. When it is false, say so on the page. Never claim an email was sent.
- Always build links with `absolute_link`. It uses `APP_URL`, which visitors cannot forge.
- `enqueue` returns false instead of failing.
- The first argument is a short label for the log and the mailbox.

## Settings

| Variable | Notes |
|---|---|
| `MAIL_TRANSPORT` | `log` prints to the terminal (local default). `resend` sends. `none` is off (production default) |
| `RESEND_API_KEY` | Needed for `resend` |
| `MAIL_FROM` | An address on a domain verified in Resend |
| `MAIL_FROM_NAME` | Defaults to the name in `app/brand.blood` |
| `APP_URL` | Needed in production. Without it, account emails are refused |

## Delivery

- `./target/app work` sends what is due. `herman.yaml` runs it every minute, so an email can take up
  to a minute. Locally, run `./scripts/work.sh`.
- A failure is retried after 1, 5, 15, and 60 minutes, then marked `failed`.
- A row is claimed before it is sent, and its id is the idempotency key at Resend, so two workers
  do not send it twice.
- In production the body is erased once sent, because it may hold a sign-in link. Finished rows are
  deleted after 30 days.

## When an email does not arrive

1. Locally, open `/dev/mailbox`. It shows each message, its status, and the last error.
2. Run `./scripts/preflight.sh`. It reports the transport and whether a key is set.
3. Look at the table: `SELECT to_email, status, attempts, last_error FROM mail_outbox ORDER BY created_at_ms DESC LIMIT 20`.
4. Rows stuck at `queued` mean the worker is not running, or the transport is `none`.

Tests use `mail_transport: "log"`, call `app.modules.mail.work(20u64)`, and check the row. Never
call a real provider in a test. There are no attachments, and Resend is the only provider.
