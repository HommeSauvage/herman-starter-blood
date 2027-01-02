---
name: blood-notifications
description: Send in-app and email notifications in the Herman Blood starter via the notifications module. Covers the notify/notify_security/notify_invite APIs, categories and preferences, the /notifications inbox and /settings/notifications routes, security alerts, and how notifications share the mail outbox. Use when a feature should notify users, when adding a security alert, or when debugging missing inbox/email notifications.
---

# Notifications in the Blood starter

**`modules/notifications`** (namespace `app.modules.notifications`, route range 700–799,
requires `mail`) owns the in-app inbox, per-user channel preferences, and the email channel.
Core has no notification tables. It reads core users via `app.identity` and guards its pages
with `app.identity.guard_verified(req)`; it does not require the auth module. Email is
delivered by enqueueing into the mail module's outbox — the same `./target/app work` worker
sends both.

## Routes

| Route | Purpose |
|---|---|
| `GET /notifications` | Signed-in, verified inbox for the current user (paginated, `?page=N`); rows are `.card.notification-card` with `.is-unread` seal accent when unread, category badge, open/mark-read actions, `read_all` notice, empty state. |
| `POST /notifications/{id}/read` | Mark one notification read (owner only; foreign/missing → `app.ui.not_found`; CSRF via guard); redirects back to the inbox page with a notice. |
| `POST /notifications/read-all` | Mark the current user's unread notifications read; redirects to `/notifications?notice=read_all`. |
| `GET /notifications/{id}/open` | Owner-only: mark read and 303 to the validated local `action_path` (falls back to `/notifications`; foreign/missing → 404). |
| `GET /settings/notifications` | Preference form: categories × channels (`?saved=1` notice); passes active `/notifications` so the Notifications nav item stays highlighted. |
| `POST /settings/notifications` | Save preferences (CSRF via guard); security stays locked on. |

All routes use `app.identity.guard_verified(req)`. Nav: signed-in item "Notifications"
(`/notifications`, icon `◉`); `nav(signed_in)` has no DB access, so there is no badge count —
call `unread_count(user_id)` from pages that need one. Notifications are only reachable in
the UI when the module is installed.

## Module API (call these from other modules)

```blood
// General notification: in-app row + email according to category defaults/preferences.
pub fn notify(req: http.Request, user_id: str, category: str, kind: str, title: str, body: str, action_path: str) -> bool
    needs { sql.Db, std.sys.Clock, std.sys.Random, app.config.AppConfig }

// Security alert: always in-app + email; users cannot opt out.
pub fn notify_security(req: http.Request, user_id: str, kind: str, title: str, body: str, action_path: str) -> bool

// Team invitation: always emails the address; also creates an in-app row when the address
// belongs to an existing account. Works for non-users too.
pub fn notify_invite(req: http.Request, to_email: str, team_name: str, inviter_name: str, invite_path: str) -> bool

// Request-free variants for service code and tests (links built from base_url):
pub fn notify_with_base(base_url, user_id, category, kind, title, body, action_path) -> bool
pub fn notify_security_with_base(base_url, user_id, kind, title, body, action_path) -> bool
pub fn notify_invite_with_base(base_url, to_email, team_name, inviter_name, invite_path) -> bool

// Helpers: unread_count(user_id) -> i64 needs { sql.Db }; email_available() -> bool needs { AppConfig }
// (same as app.modules.mail.available()). Constants: ROUTE_BASE 700, ROUTE_LIMIT 100;
// migrations 7001 (notifications) + 7002 (notification_preferences); valid kinds a-z 0-9 _ -.
```

All three return `false` instead of failing the caller (unknown category/kind, blank or
oversized text, unknown user, or no channel selected). Call them only when
`app.modules.installed("notifications")` is true, or declare
`requires.modules.notifications` in your `module.json` (auth and teams do). Limits: title
≤140, body ≤1000, kind ≤64, action_path local ≤300 characters; unknown categories/kinds are
rejected. Email is only attempted when `app.modules.mail.available()`.

- `category`: `"security"` | `"team"` | `"product"` (`category_valid`; labels
  Security / Teams / Product; tones danger / info / neutral).
  - **security** — always in-app + email; no preference can disable it. Use
    `notify_security` for password changed/reset, 2FA enabled/disabled, recovery codes
    regenerated, email changed, passkey added/removed.
  - **team** — default in-app + email (team updates; invitations via `notify_invite` are
    always emailed and create an in-app row when the invitee has an account). Users may turn
    the email channel off for team updates; in-app stays on by default.
  - **product** — default in-app on, email off; email is opt-in in preferences. Use for
    feature/app events that aren't security or team-critical. Note: the default preference
    can still be changed by the user, so product notifications may not email.
- `kind` is a short machine label for analytics/filtering (e.g. `password_changed`,
  `team_invite`, `note_shared`). `title`/`body` are plain text, escaped at render time.
- `action_path` must be a local path starting with `/` (e.g. `/settings/security`,
  `/invitations/<token>`); never an off-site URL, never a secret. Render the link only when
  present.
- Never include passwords, raw tokens, recovery codes, keys, or full session cookies in a
  notification title/body; a security alert tells the user what happened and points to
  `/settings/security` (or the relevant page).
- Don't compose invite emails yourself: `notify_invite` owns the wording/link and the email
  row. Team pages still show the raw invitation link once to the inviter because delivery is
  best-effort.

Example (security alert from auth):

```blood
let _ = app.modules.notifications.notify_security(
    req,
    user.id.clone(),
    "password_changed".clone(),
    "Your password was changed".clone(),
    "Your account password was changed. If this wasn't you, reset it and review active sessions.".clone(),
    "/settings/security".clone(),
)
```

## Preferences

- `/settings/notifications` shows one row per category (security locked with an explanatory
  note, team, product) and its channels (in-app, email). Security cannot be disabled; team
  defaults email on; product defaults email off. Saving validates category keys server-side
  (unknown keys ignored/rejected) and stores only the current user's preferences.
- When email is unavailable (`app.modules.mail.available() == false`), in-app delivery still
  happens; the UI should say email is currently unavailable rather than pretend it was sent.
- Preference lookups happen server-side at send time; per-notification overrides are not
  supported — add a category if you need different defaults.

## Delivery model

- `notify` writes the in-app row immediately (unread) and, for email channels, enqueues a
  mail row via `app.modules.mail` with the body, an absolute action link, the app name, and
  (for non-security categories) a link to `/settings/notifications`. Delivery to the actual
  inbox happens when `./target/app work` runs (production schedule every minute; locally
  `./scripts/work.sh` or `/dev/mailbox`). Security emails omit the preferences link.
- `notify_invite` always emails the invited address; when it matches an existing account it
  also writes an in-app team invitation for that user. It never writes an in-app row for a
  non-user. The team page still shows the raw invite link once to the inviter.
- Failures are caught: `notify*` returns `false` and the calling flow must still succeed
  (e.g. an invitation is still created and its link still shown if email cannot be queued).
- Seed: one `product`/`welcome` notification for the demo account (`DEMO_EMAIL`) when that
  user exists; idempotent, returns 0 otherwise.
- There is no realtime push/websocket/browser notification: the inbox updates on page load.

## Testing and verifying

- Tests (in `tests/modules/notifications/`): with in-memory SQLite, `app.config.Live(test_config())`
  and log mail, call `notify` for each category and assert in-app rows and outbox rows;
  security ignores disabled preferences; team email defaults on, product email defaults off;
  preference changes persist; mark-read/read-all are owner-scoped (foreign id → 404); CSRF
  negatives; `/notifications` and `/settings/notifications` require sign-in/verification.
- Live check: run the server locally, trigger an event (e.g. team invite or password change),
  open `/notifications` while signed in as the recipient, run `./scripts/work.sh`, and read
  the email in `/dev/mailbox` (or the log transport output). In production, `/dev/mailbox` is
  404; verify via the actual inbox and the `mail_outbox` table.
- Removing mail while notifications is installed is refused by the module manager; remove
  dependents first (`passkeys`/`uploads` → `auth`, `teams` → `notifications` → `mail`).
- Known limits: no realtime delivery/push/SMS, no digest or batching (one mail row per
  notification), category-level preferences only, plain-text email via the mail module,
  in-app rows live in SQLite until cleared/retained per module policy, email delivery
  depends on mail transport/key/domain configuration.
