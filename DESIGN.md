# Design — The Registry & Seal (Blood starter)

The starter's design language is **The Registry & Seal**: ledger paper, blue-black ink, and one
seal red reserved for state (primary action, active nav, stamps). Everything is server-rendered
HTML with **Tier Static** CSP: all styling lives in `public/app.css`, all markup comes from
`web.View` helpers in `app/ui/ui.blood`, and the default path ships **zero client JavaScript**.
No React, Tailwind, npm, Inertia, PHP, external fonts, or CDNs.

Read this before adding a page or touching CSS. If you need a new class or token, add it to
`public/app.css` (and only there), render it in both themes, and keep `app/ui` helper
signatures stable.

## 1. Tokens (`public/app.css` §1)

Never hardcode a colour, shadow, radius, or font stack — resolve through the custom properties.

| Role | Tokens |
|---|---|
| Paper stock | `--paper-desk` (page), `--paper-sheet` (cards/inputs), `--paper-well` (insets, table head, hover), `--paper-chip` (pressed chips) |
| Ink | `--ink` (headings), `--ink-body` (body copy), `--ink-dim` (ledes, muted), `--ink-faint` (meta, captions), `--ink-placeholder` |
| Rules | `--rule`, `--rule-strong`, `--ornament`, `--ornament-soft` |
| Seal (accent / state) | `--seal`, `--seal-hover`, `--seal-active`, `--seal-soft`, `--seal-link`, `--on-seal` |
| Semantic | `--danger` (+ `-hover`, `-active`, `-bg`), `--success` (+ `-bg`), `--warning` (+ `-bg`), `--info` (+ `-bg`) |
| Focus / light | `--focus`, `--lamp` |
| Type | `--font-display` (serif headings), `--font-body` (system UI), `--font-mono`; `--text-2xs` … `--text-3xl`, `--text-display` |
| Shape & motion | `--radius-xs/sm/md/lg/pill`, `--container` (70rem), `--gutter`, `--shadow-ambient`, `--ease`, `--dur`, `--dur-fast` |

**Dark mode is a token swap only.** Light is `:root`. Dark comes from `:root[data-theme="dark"]`
(explicit) and `@media (prefers-color-scheme: dark) { :root:not([data-theme="light"]) { … } }`
(OS preference; explicit light wins). New tokens must be added to all three blocks with the same
names. Never write per-theme component rules or raw `#hex`/`oklch()` values in components.

**One seal red.** `--seal` is the single accent: primary buttons, the active nav underline,
focus rings, seal badges and the error stamp. Do not introduce a second accent colour or use
the seal for decoration on ordinary links/cards. Semantic colours (`--danger`, `--success`,
`--warning`, `--info`) are reserved for status, never emphasis.

## 2. Typography

- Headings, `.page-title`, `.card-title`, `.empty-title`, brand: `--font-display` serif, weight
  500, tight tracking. Body: `--font-body` at `--text-base` / 1.6 line-height.
- Labels, eyebrows, table headers, badges, meta: mono, uppercase, letter-spaced
  (`.eyebrow`, `.meta`, `.badge`). Use `--text-2xs` for stamps/meta, `--text-sm` for
  secondary copy.
- Utility classes: `.muted`, `.meta`, `.mono`, `.num` (tabular numbers), `.text-sm`,
  `.text-xs`, `.text-center`, `.text-danger`, `.text-success`, `.nowrap`, `.break-word`,
  `.w-full`, `.sr-only`.
- One `<h1>` per page, rendered by `app.ui.page_header` (or the home `.hero`); section titles
  use `.section-title` / `.card-title` (`<h2>`/`<h3>`).

## 3. Layout & navigation

- `app.ui.page(title, user, active, body)` renders the full document: skip link,
  `.site-header` (brand mark + `.site-nav` from every module's `nav(signed_in)` + auth area /
  user chip), `<main id="main" class="container page-shell" tabindex="-1">`, footer, and the
  pending-verification banner (`.verify-banner`) for unverified signed-in users.
- `active` is the section path (`"/notes"`); nested paths such as `/notes/42` also mark
  `/notes` active. Pass the module's base path on every module page, including detail/edit
  pages, so the nav state is honest.
- `app.ui.page_header(mut v, title, lede, actions)` — title, optional lede, right-aligned
  actions closure. Pass `{ _v => }` when there are no actions; the actions container hides
  itself when empty.
- Layout helpers: `.container`, `.page-shell`, `.narrow` (28rem form column), `.medium`
  (44rem), `.row`, `.row-between`, `.row-end`, `.stack`, `.stack-sm`, `.grid` +
  `.grid-2`/`.grid-3`, `.split` (main + 21rem sidebar from 62rem), `.section`,
  `.section-head`, `.section-title`, `.form-grid` (two-up form rows), `.form-actions`,
  `.inline-form` (inline POST buttons, e.g. Sign out).
- Responsive breakpoints: **62rem** sidebar split; **56rem** header wraps brand/auth on row 1
  and the nav on row 2; **40rem** compact spacing, stacked tables, single-column forms;
  `pointer: coarse` raises tap targets to 2.75rem. Check 1440px and 375px.
- Home page uses `.hero` (certificate panel with stamp) + `.eyebrow` + `.page-title` +
  `.page-lede` + `.row`. Do not reuse `.hero` inside module pages.

## 4. Components (`app/ui/ui.blood`)

Stable public API — keep signatures:

| Helper | Use |
|---|---|
| `page(title, user, active, body)` | Full page shell (header, nav, banner, footer). |
| `page_header(mut v, title, lede, actions)` | Page heading block + action buttons. |
| `field(mut v, label, name, kind, value, error, required)` | Labelled input with inline error, `aria-invalid`/`aria-describedby`, autocomplete hints (email/name/password/tel/url/username). `kind` is the HTML type. |
| `textarea(mut v, label, name, value, error, required)` | Multi-line field (rows=6). |
| `select_field(mut v, label, name, value, options, error, required)` | Select from `Vec<(value, label)>`; matching option selected. |
| `hidden(mut v, name, value)` | Hidden input (ids, return paths, confirm flags). |
| `submit(mut v, label)` | Primary `.btn.btn-primary` submit button. |
| `alert(mut v, kind, message)` | Inline slip: `error` / `success` / `info` / `warning`. Empty message renders nothing; error gets `role="alert"`, others `role="status"`. |
| `badge(mut v, label, tone)` | `.badge` stamp; tones `neutral`, `seal`, `success`, `warning`, `danger`, `info`. |
| `empty_state(mut v, title, message, action_label, action_href)` | Dashed stamp slot, serif title, copy, optional CTA. Pass `""` to omit the action. |
| `pagination(mut v, current, total, base_path)` | 1-based ledger pagination; preserves query strings in `base_path`; renders nothing when `total <= 1`. |
| `denied(decision, fallback_message)` | Branded error page for an `app.authz.Decision` (404 → "Not found", 403 → "Forbidden", others → "Not allowed"). |
| `forbidden(message)` / `not_found(message)` | Branded 403 / 404 pages for guards and plain role refusals. |
| `error_page(status, title, message)` | Standalone branded error document with seal stamp (403/404/405/410/422/429/500). |

**Buttons.** `.btn` plus one variant: `.btn-primary` (seal; the single main action on a
screen), `.btn-secondary` (neutral), `.btn-danger` (destructive), `.btn-ghost` (tertiary /
back links), `.btn-sm`, `.btn-lg`, `.btn-block`. Use `<a class="btn …">` for navigation and
`<button type="submit">` (or `app.ui.submit`) inside forms. Inline POST actions (sign out,
delete, revoke) use `<form class="inline-form" method="post">`. Button rows live in
`.form-actions` or `.row`.

**Forms.** Native `method="post"` forms that redirect with `web.http.see_other` (303) after
success. Render a top `alert(v, "error", "Check the highlighted fields and try again.")` and
inline field errors, re-rendering with status 422 on validation failure. There is **no CSRF
token field**: `app.identity.guard(req)` (signed-in) and `web.http.check_csrf(req, "",
app.config.AppConfig.trust_forwarded_host())` (guests) validate `Origin` /
`Sec-Fetch-Site`; curl and tests must send a matching `Origin` header. Show real values back
on error (do not clear the form). For checkboxes use `.check` with a native
`<input type="checkbox">`; the accent is the seal.

**Destructive confirmations.** Never rely on browser `confirm()` (no JS on the static path).
Delete/revoke/transfer/disable actions either:
- require typing an exact value into a confirm field (`<input name="confirm">`) checked
  server-side (team name, "DELETE", current email for email change), or
- post from a dedicated confirmation page/state with explicit copy and a `.btn-danger` submit.
The server must reject a missing/mismatched confirmation; the button label states the
consequence ("Delete team permanently"). Put danger actions in a clearly titled card
(`.card` + `.card-header` + `.card-title`, e.g. a "Danger zone" section) with a warning
`alert(v, "warning", …)` or `.muted` explanation, visually separated from the primary form.

**Alerts.** `alert` kinds map to `.alert-error`, `.alert-success`, `.alert-info`,
`.alert-warning` (ledger slips with accent bar and glyph). Use one top alert for the form
summary and inline errors for fields; success/notice alerts come from `notice` query codes or
flash-style redirects (`?notice=created`). Keep messages plain and specific ("Note created.",
"Too many failed sign-in attempts. Wait a few minutes and try again.").

**Tables.** Wrap tables in `.card.card-flush` + `.table-wrap` + `.table`:
`<div class="table-wrap table-stack"><table class="table">…</table></div>`. Use a
`<caption>` for the table's ledger label, `<thead><th>` for column labels, `.num` for numeric
right-aligned cells, `.actions` for action buttons (right-aligned, `.btn-sm`). On `<= 40rem`
add `table-stack` and a `data-label="…"` on every `<td>` so rows become labelled cards; use
`.table-fit` (with `.table-wrap.table-fit`) for narrow 2–3 column tables that need no
scrolling, and `.table-empty` for a single full-width empty row. Prefer a table for lists of
3+ attributes; use a `.card` + `.stack` list for richer items (e.g. media grid cards, inbox).
Never let an actions column force horizontal scroll on mobile.

**Cards.** `.card` sheet; `.card-header` / `.card-title` / `.card-subtitle` / `.card-footer`;
`.card-flush` for edge-to-edge tables; `.card-quiet` for inset/secondary panels;
`a.card` / `.card-link` for whole-card links. Use `.split` for main content + side panel
(details + actions, settings + summary).

**Notification cards.** Notifications render as `.card.notification-card`; unread rows add
`.is-unread` (3px seal left accent) and `.card-title a` is ink-styled. Use the same pattern
for any unread/inbox card list; keep the accent token-based and legible in both themes.

**Badges.** Use for state: roles (`owner` seal, `admin` info, `member` neutral), post status
(`published` success, `draft` neutral), verification/2FA/passkey/upload states. Short
uppercase labels; never use a badge for a button.

**Empty states.** `empty_state` with a plain title ("No notes yet"), one sentence of guidance,
and an optional primary CTA. Every list/detail feature needs empty, pending, error and success
states; show the empty state instead of an empty table.

**Pagination.** `pagination(mut v, page, total_pages, base_path)` inside the card footer or
after the table; pass the current query string so filters survive paging
(`"/notes?q=ledger&team=…"`).

**Error pages.** `app.ui.denied(decision, fallback)` for `app.authz` policy decisions,
`app.ui.forbidden(message)` / `app.ui.not_found(message)` for guard/role refusals, and
`error_page(status, title, message)` for 405 (method not allowed, preserve `Allow`), 410
(expired/used invitation or token), 422 (validation), 429 (throttled), 500 (generic, log the
detail server-side only). 403 = CSRF/role/permission; 404 = missing **and** unauthorized/
foreign records (never reveal existence).

**Navigation.** Each module exports `nav(signed_in) -> Vec<NavItem{title, path, icon}>`
(`icon` is a short glyph or `""`, rendered `aria-hidden`). Signed-in-only items are the
norm; keep labels short and paths equal to the module's base path. Do not hand-edit the
header; it renders from the generated module registry.

**Module patterns worth copying.** Notes (`modules/notes/pages.blood`): list table +
empty state + form card + detail; Teams (`modules/teams/pages.blood`): detail page with
rename/invite forms, members table, pending invitations, danger zones; Auth
(`modules/auth/views.blood`): narrow auth cards, settings pages, notices; Posts
(`modules/posts/pages.blood`): public blog with custom `web.Head` SEO head and Markdown
output; new in v0.2: notifications inbox/preferences, mail dev mailbox, passkeys management,
2FA setup/recovery codes, verification banner.

## 5. CSP & Tier Static

- Pages call `web.http.page(head, .Static, false)` (or `html_response(..., .Static, false)`).
  `.Static` sends a strict CSP: no inline `<style>`, no `style="…"` attributes, no inline
  `<script>`, no eval, no external origins. `web.View` escapes all text; never emit raw HTML
  from user input.
- CSS belongs in `public/app.css`; scripts are only when unavoidable (WebAuthn in the
  passkeys module). Passkeys serves its own same-origin browser script from the module at
  `GET /passkeys/client.js` (no `public/` asset, nothing to add to the core asset allowlist)
  and renders the page with `web.http.page(head, .Tap, false)` (`script-src 'self'`); do not
  loosen CSP for ordinary pages. The core asset allowlist in `app/routes.blood` serves
  `app.css` (and `favicon.svg` if present) from `public/`.
- The `/dev/mailbox` page from the mail module is a development surface rendered only when
  `APP_ENV != production`; it still obeys the same static CSP and escapes message bodies.
- Test both themes with OS dark + explicit `data-theme`; test keyboard-only and 375px.

## 6. Accessibility checklist

- Skip link, `<main id="main" tabindex="-1">`, one `<h1>`, logical heading order, landmarks
  (`header`, `nav aria-label`, `main`, `footer`).
- Every input has a `<label for>` via `field`/`textarea`/`select_field`; required fields get
  `required` + `aria-required`; errors use `aria-invalid` + `aria-describedby` and
  `role="alert"`. Keep a visible `.field-hint` when format matters.
- Alerts: errors `role="alert"`, statuses `role="status"` (helpers do this). Notice messages
  should be reachable near the top of the page.
- Buttons are `<button type="submit">`; links are `<a href>`. Do not make a `div` clickable.
- Focus styles ship globally (`:focus-visible` seal ring); do not remove outlines. Active nav
  gets `aria-current="page"`. Nav icons and decorative marks are `aria-hidden="true"`.
- Tables: real `<table>`, `<caption>`/`<th scope>`, `.actions` buttons have descriptive
  labels or context (e.g. `aria-label="Revoke invitation for ada@example.com"` when the row
  label is not enough).
- Touch targets: 2.75rem minimum on coarse pointers. Colour is never the only signal — pair
  with text/badge/icon. Contrast is carried by the tokens; prefer `--ink`/`--ink-body` for
  text and `--ink-faint` only for non-essential meta.
- Motion respects `prefers-reduced-motion`; forced-colors and print styles ship globally.

## 7. Adding or changing UI

1. Find the closest existing page pattern (notes CRUD, teams detail, auth settings, posts
   manage) and mirror its structure and helper usage.
2. Use existing helpers/classes first. If a new class is truly needed, add it to
   `public/app.css` near the matching section, using only `var(--…)` tokens; add missing
   tokens to light, explicit-dark, and OS-dark blocks.
3. No inline styles/scripts, no new JS dependency, no framework.
4. Cover empty, loading/pending, error (inline + top alert), success (notice), and destructive
   confirmation states; check keyboard order and focus.
5. Verify at 1440px and 375px in both light and dark, and run `./scripts/check.sh`.
6. Do not edit markdown (including this file) without explicit operator consent; report
   needed style selectors to the lead instead.
