---
name: blood-ui
description: Build pages and components for the Herman Blood starter in its Registry & Seal design system. Covers page skeletons, app.ui helpers, class vocabulary, tables/mobile stacking, forms and inline errors, alerts, empty/error states, destructive confirmations, badges, CSP/Tier Static, dark mode, and accessibility. Use when adding or changing any page, form, table, nav item, or CSS.
---

# Building UI in the Blood starter

Design language: **The Registry & Seal** — ledger paper, blue-black ink, one seal red reserved
for state. Full reference: `DESIGN.md`. Styling is `public/app.css` only; markup is Blood
`web.View` + `app/ui/ui.blood` helpers. No React, Tailwind, npm, inline styles, inline
scripts, or external fonts/CDNs. Default pages are **Tier Static** (strict CSP).

## Page skeleton

```blood
priv fn page_index(move user: app.identity.User, notes: Vec<Note>, notice: str) -> http.Response {
    app.ui.page("Notes", .Some(user), "/notes", { v =>
        app.ui.page_header(mut v, "Notes", "Your private notes, newest first.") { v =>
            v.el("a") { v =>
                v.attr("href", "/notes/new")
                v.attr("class", "btn btn-primary")
                v.text("New note")
            }
        }
        app.ui.alert(mut v, "success", notice)
        if notes.is_empty() {
            app.ui.empty_state(mut v, "No notes yet", "Notes stay private to your account. Start with the first one.", "Create your first note", "/notes/new")
        } else {
            // .card.card-flush > .table-wrap.table-stack > table.table
        }
    })
}
```

- `page(title, user, active, body)` renders the full document (skip link, masthead, module nav,
  auth area, verification banner, footer). `active` is the section base path
  (`"/notes"`) so nested pages keep the nav link active.
- `page_header(mut v, title, lede, actions)` — pass `{ _v => }` when there are no actions.
- Guest/auth pages use `narrow` (28rem) or `medium` (44rem) cards inside the normal page
  shell. The public blog uses a custom `web.Head` + `web.http.page(head, .Static, false)`
  (see `modules/posts/pages.blood`); everything else uses `app.ui.page`.
- Errors: `app.ui.denied(decision, fallback)` for authorization decisions,
  `app.ui.forbidden(message)`/`not_found(message)` for guards and plain refusals, and
  `app.ui.error_page(status, title, message)` for 405/410/422/429/500.

## Helpers (stable API — see `app/ui/ui.blood`)

`field(v, label, name, kind, value, error, required)`, `textarea(v, label, name, value, error,
required)`, `select_field(v, label, name, value, options, error, required)`,
`hidden(v, name, value)`, `submit(v, label)`, `alert(v, kind, message)`,
`badge(v, label, tone)`, `empty_state(v, title, message, action_label, action_href)`,
`pagination(v, current, total, base_path)`, `page_header(v, title, lede, actions)`,
`denied(decision, fallback_message)` (branded 404/403 for `app.authz` decisions),
`forbidden(message)`, `not_found(message)`.

- Inputs already wire `<label for>`, `aria-invalid`, `aria-describedby`, `required`,
  `aria-required`, and sensible autocomplete/inputmode hints. Do not hand-roll fields.
- `kind` is the HTML input type: `text`, `email`, `password`, `search`, `tel`, `url`,
  `number`, `date`, `time`, `hidden`, etc. Checkboxes use a `.check` wrapper + native
  `<input type="checkbox">` (see `modules/auth/views.blood` 2FA/remember patterns).
- `alert` kinds: `error` | `success` | `info` | `warning`; empty message renders nothing.
- `badge` tones: `neutral` | `seal` | `success` | `warning` | `danger` | `info`.

## Buttons, links and forms

- One `.btn-primary` (seal) per screen = the primary action. `.btn-secondary` for alternate
  actions, `.btn-ghost` for back links/tertiary, `.btn-danger` for destructive, `.btn-sm` in
  tables/headers, `.btn-block` in narrow auth cards. Links for navigation
  (`<a class="btn …" href=…>`); `<button type="submit">` (or `app.ui.submit`) for mutations.
- Forms: native `method="post"` + 303 redirect via `web.http.see_other`. There is **no CSRF
  token field**; `Origin` is checked server-side by `app.identity.guard(req)` /
  `web.http.check_csrf`. Curl/tests must send a matching `Origin` header.
- Form layout: `.card.medium` or `.card.narrow` → `<form method="post" action=…>` →
  `.stack` (or `.form-grid` for two-up rows) → fields → `.form-actions` with submit +
  cancel link. Put a top `alert(v, "error", "Check the highlighted fields and try again.")`
  and inline `error` strings from the validation result; re-render with HTTP 422 and keep the
  submitted values.
- Inline POST actions (sign out, revoke, delete): `<form class="inline-form" method="post">`.
- Destructive confirmations: no JS `confirm()`. Either require an explicit confirm field
  (e.g. `<input name="confirm">` checked server-side against "DELETE" / team name / current
  email) or a dedicated confirmation page. Use `.btn-danger`, explicit copy ("Delete team
  permanently"), and a separate `Danger zone` card with `alert(v, "warning", …)` copy.
- Success/notice: redirect with `?notice=created`, map codes to
  `app.ui.alert(mut v, "success", …)` at the top of the target page. Never use a bare
  "OK"; say what happened ("Note created.", "Invitation revoked.").

## Tables and lists (must work at 375px)

```blood
v.el("div") { v =>
    v.attr("class", "card card-flush")
    v.el("div") { v =>
        v.attr("class", "table-wrap table-stack")
        v.el("table") { v =>
            v.attr("class", "table")
            v.el("caption") { v => v.text("Your notes") }
            v.el("thead") { v => v.el("tr") { v => v.el("th") { v => v.text("Note") } /* … */ } }
            v.el("tbody") { v =>
                for i in 0..notes.len() {
                    let id = notes[i].id.clone()
                    let title = notes[i].title.clone()
                    v.el("tr") { v =>
                        v.el("td") { v => v.attr("data-label", "Note"); v.el("a") { v => v.attr("href", "/notes/${id}"); v.text(title.clone()) } }
                        v.el("td") { v => v.attr("class", "actions"); /* .btn-sm links/forms */ }
                    }
                }
            }
        }
    }
}
```

- `table-stack` + `data-label` on every `<td>` turns rows into labelled cards at `<= 40rem`.
  `.actions` cells right-align buttons and wrap. Use `.table-fit` for narrow 2–3 column tables
  that never need horizontal scroll; default tables scroll inside `.table-wrap` if needed.
- Use `.num` for numeric cells, `.mono`/`.meta` for ids/timestamps, `badge` for state,
  `.muted` for secondary text. Put `<caption>` for the ledger label; use `<th scope="col">`.
- Lists with rich items (inbox notifications, mailbox messages, passkey rows, media grid):
  use `.stack` of `.card`s or a responsive `.grid.grid-2` / `.grid-3` of `.card`s; avoid
  cramming long bodies into table cells. See `modules/notifications/pages.blood` and
  `modules/mail/pages.blood` for inbox/mailbox patterns.
- Empty lists render `empty_state` (not an empty table). The empty CTA must be the one real
  next action.

## Cards, split views, badges, pagination

- `.card` sheet; `.card-header` / `.card-title` / `.card-subtitle` / `.card-footer`;
  `.card-quiet` for secondary panels; `a.card` for whole-card links; `.card-flush` for
  edge-to-edge tables.
- `.split` = main column + 21rem sidebar on `>= 62rem` (e.g. record detail + actions, inbox
  list + preferences link, settings sections). Collapses to one column on mobile.
- `badge` examples: role (`owner` seal, `admin` info, `member` neutral), post status
  (`published` success, `draft` neutral), notifications unread (`seal`), verification
  (`verified` success / `unverified` warning), TOTP (`enabled` success / `off` neutral),
  passkeys (`added` success), media (`public` info / `private` neutral).
- `pagination(mut v, page, total_pages, base_path)` — 1-based; keep query filters in
  `base_path` (`"/notes?q=ledger&team=t1"`); place it in the card footer or after the table.

## New surfaces in v0.2 (reuse these patterns)

- **Verification banner** — rendered automatically by `app.ui.page` for unverified signed-in
  users (links to `/verify-email`). Do not duplicate it on module pages; auth owns the
  `/verify-email` page itself.
- **Security settings** (`modules/auth`): stacked cards for password, two-factor, passkeys
  link (`app.modules.installed("passkeys")`), sessions; status badges and per-action forms.
- **Two-factor**: setup card with secret/otpauth or key, confirm-code field, recovery codes
  shown once in a `.card.card-quiet` with a warning, disable/regenerate confirmations
  requiring current password + code.
- **Passkeys** (`modules/passkeys`, routes 500–508): sign-in page `/passkeys/sign-in`
  (discoverable or email-hinted) linked from the login page when installed; management page
  `/passkeys` (verified) with passkey rows, add form (label + current password), rename
  inline, confirm delete; the module's own `/passkeys/client.js` (`.Tap` CSP, script-src
  'self'; `Head.Tag.script(..., false)` deferred; no `public/` asset) handles WebAuthn and
  posts JSON; show clear browser-support and error states, and a clear message when the
  relying party is not configured (production missing APP_URL → 503).
- **Notifications** (`modules/notifications`): paginated inbox list of `.card.notification-card`
  items — unread rows add `.is-unread` (seal left accent, styled in `public/app.css`) — with
  category badge (danger/info/neutral), open link (`/notifications/{id}/open`), mark-read /
  read-all inline forms, empty state; `/settings/notifications` preference form with
  security locked on, team email on by default, product email off by default, `.check`
  switches and honest notes about email availability (the preferences page passes
  active `"/notifications"`, so the Notifications nav item stays highlighted).
- **Mail dev mailbox** (`modules/mail`, dev only): list of outbox rows with status/attempts
  badges, recipient/subject, rendered plain-text body in `<pre>` (escaped), security note
  ("development only; never enabled in production").
- **Media/uploads** (catalog-only module when installed): responsive `.grid` of image cards
  with `/media/{id}/file` previews, alt text, visibility badge, copy URL, delete confirm.
- **Teams/notes v0.2**: ownership transfer + delete danger zone with typed confirmation;
  notes visibility select (Personal + teams), team filter chips/links, author/team labels.

## Tokens, dark mode, responsive, accessibility

- Colours/fonts/spacing/radii resolve through `var(--…)` tokens in `public/app.css`. Never
  hardcode `#hex`/`oklch()`. Add a new token to all three blocks: `:root`,
  `:root[data-theme="dark"]`, and `@media (prefers-color-scheme: dark) { :root:not([data-theme="light"]) }`.
  Per-theme component overrides are a bug.
- One seal red = primary action, active nav, focus ring, stamps, error seal. Semantic colours
  only for state; never a second accent.
- Check 1440px and 375px; header wraps nav to its own row at 56rem; tables stack at 40rem;
  touch targets are 2.75rem on coarse pointers.
- Accessibility: skip link and `<main id="main">` ship in `page`; one `<h1>` per page
  (posts Markdown headings render as `<h2>`–`<h6>`; levels 5–6 clamp to `<h6>`, so the
  post title stays the only `<h1>`); labels/aria wiring come from field helpers; alerts use `role="alert"`/`"status"`; buttons are
  real buttons; active nav gets `aria-current="page"`; decorative glyphs/marks are
  `aria-hidden="true"`; do not remove focus outlines; colour is never the only signal; add
  `aria-label` on row buttons whose context is otherwise unclear.
- CSP: keep pages `.Static`; no inline styles/scripts, no `javascript:` URLs, no third-party
  assets. Only the passkeys module uses an external script: `GET /passkeys/client.js` served
  by the module (`web.http.page(head, .Tap, false)`, `script-src 'self'`; nothing to add to
  the core asset allowlist).

## Checklist before calling a page done

- [ ] Uses `page`/`page_header`/helpers; no hand-rolled inputs or inline styles.
- [ ] Empty, error (inline + top alert), pending/disabled, success (notice) states present.
- [ ] Destructive actions have server-enforced confirmation and `.btn-danger`.
- [ ] 1440px and 375px; light and dark; keyboard-only pass; focus ring visible.
- [ ] CSP unchanged (except documented passkeys/dev-mailbox exceptions).
- [ ] `./scripts/check.sh` passes; any needed new CSS selector reported to the lead (do not
      edit markdown docs without operator consent).
