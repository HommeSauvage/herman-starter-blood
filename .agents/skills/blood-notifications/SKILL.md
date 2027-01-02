---
name: blood-notifications
description: Notify users in the app and by email with app.modules.notifications. Covers notify, notify_security, notify_invite, categories, preferences, and the inbox. Use when a feature should tell a user that something happened.
---

# Notifications

One call writes to the person's inbox and, if they want it, queues an email.

```blood
let _ = app.modules.notifications.notify(
    req, owner_id, "product", "invoice_paid",
    "Invoice ${number} was paid",
    "Acme paid invoice ${number}.",
    "/invoices/${id}",
)
```

Arguments after `req`: user id, category, kind, title, body, and the page to open.

| Category | Inbox | Email | Can be turned off |
|---|---|---|---|
| `product` | on | off | yes |
| `team` | on | on | yes |
| `security` | on | on | no |

- For security events call `notify_security(req, user_id, kind, title, body, path)`.
- `notify_invite(req, email, team_name, inviter_name, path)` also works for people without an
  account.
- The `..._with_base` versions take a base URL instead of a request. Use them in background work.
- All of them return false instead of failing. Your change has happened either way, so do not undo
  it.
- Limits: title 140 characters, body 1000, kind 64 (`a-z 0-9 _ -`), path 300. The path must start
  with `/`.
- Never put a password, code, or token in the title or body.
- `unread_count(user_id)` is there for pages that show it. The dashboard does.

People read them at `/notifications` and choose channels at `/settings/notifications`. Opening one
marks it read and goes to its page.

To add a category, change `category_valid`, `category_label`, `category_tone`, `default_email`, and
`default_in_app` in `modules/notifications/notifications.blood`, and add its card in `pages.blood`.

There is no live update: the inbox changes when a page loads. Email follows the rules in
`blood-mail`.
