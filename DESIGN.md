# Design

The kit follows shadcn/ui: the same token names, the same component names, neutral by default. It
is plain CSS in `public/app.css` and Blood functions in `app/ui/`. Every component is on one page at
`/dev/ui`, and `app/gallery.blood` is the code behind it.

## Make it look like the product

- **Name and logo.** `app/brand.blood` has the name. `draw_logo` in `app/ui/shell.blood` and
  `public/favicon.svg` have the mark.
- **Colour.** Change `--primary` and `--primary-foreground` first. Each token is a
  `light-dark(LIGHT, DARK)` pair. To use a shadcn theme, put its `:root` value in the first slot and
  its `.dark` value in the second.
- **Shape and type.** `--radius`, `--font-sans`, and `--font-heading` change the whole app.

Light, dark, and "follow the system" work without per-page code, because pages only use tokens. A
raw colour in a rule breaks one of them.

## Choose the page

| Page | Function | Example |
|---|---|---|
| Signed-in | `app.ui.page(title, user, active, body)` | `modules/notes/pages.blood` |
| Settings tab | `app.ui.settings_page(title, lede, user, active, status, body)` | `modules/notifications/pages.blood` |
| Sign-in, reset, and similar | `app.ui.auth_page(title, lede, status, body)` | `modules/auth/views.blood` |
| Public | `app.ui.page_with(PageOptions { title, layout: .Public }, user, body)` | `app/home.blood` |

## Layout

- One `h1` per page, from `page_header`. One primary button per page.
- Lists are a `card card-flush` around a `data_table`. On a phone each row becomes a labelled block,
  using the label you pass to `cell`.
- Forms are a `card medium`, one column, with `form-actions` at the end.
- An empty list shows `empty_state` with the one action that fills it.
- Numbers worth watching go in `stat_card`s in a `grid grid-3` or `grid-4`.
- Secondary text is `muted`. Small print is `meta`.

## Words

- Buttons name what happens: "Create invoice", "Delete team". Not "Submit" or "OK".
- Errors say what to do next: "Enter a name."
- Notices say what changed: "Invoice deleted."
- Dates are relative in lists (`time_ago`) and exact where they matter (`date_text`).

## Before you call a page done

Look at it at 1440 and 390 pixels wide, in light and dark, with no rows, with long text, and with a
form error. Tab through it: the focus ring should always be visible.
