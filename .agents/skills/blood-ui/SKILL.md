---
name: blood-ui
description: Build or change pages with the app.ui kit. Page functions, every component with its signature, forms, tables, dialogs, charts, icons, navigation, theming, and the content security policy. Use for any page, form, table, nav item, or CSS change.
---

# UI kit

Open `/dev/ui` in the running app to see every component. Copy calls from `app/gallery.blood`, or
start from `modules/notes/pages.blood`, which has a list, a detail page, a form, and a delete page.

## A page

```blood
priv fn page_list(move user: app.identity.User, items: Vec<Item>, notice: str) -> http.Response needs { std.sys.Clock } {
    let now = app.identity.now_ms()
    app.ui.page("Invoices", .Some(user), "/invoices", { v =>
        app.ui.page_header(mut v, "Invoices", "What you have billed.") { v =>
            app.ui.link_button(mut v, "/invoices/new", "New invoice", "btn btn-primary")
        }
        app.ui.alert(mut v, "success", notice)
        if items.is_empty() {
            app.ui.empty_state(mut v, "No invoices yet", "Invoices you create show up here.", "Create an invoice", "/invoices/new")
            return
        }
        v.el("div") { v =>
            v.attr("class", "card card-flush")
            app.ui.data_table(mut v, ["Number", "Updated", "Actions"], { v =>
                for i in 0..items.len() {
                    let item = items[i]
                    v.el("tr") { v =>
                        app.ui.cell(mut v, "Number") { v => v.text(item.number.clone()) }
                        app.ui.cell(mut v, "Updated") { v => app.ui.time_ago(mut v, item.updated_at_ms, now) }
                        app.ui.cell(mut v, "Actions") { v => app.ui.link_button(mut v, "/invoices/${item.id}/edit", "Edit", "btn btn-ghost btn-sm") }
                    }
                }
            })
        }
    })
}
```

- The third argument of `page` is the navigation path to highlight. Use the module's base path on
  its inner pages too.
- Pass `{ _v => }` to `page_header` when there are no actions.
- `page_with(PageOptions { ... }, user, body)` also sets `status`, `description`, `layout`
  (`.App`, `.Public`, `.Auth`), `canonical`, `og_type`, and `scripts`.
- Errors: `not_found(message)`, `forbidden(message)`, `denied(decision, message)`, and
  `error_page(status, title, message)`.

## Components

All take `mut v` first.

| Call | Notes |
|---|---|
| `card(title, description, body)` | Empty title for a plain card |
| `stat_card(label, value, detail, icon)` | Inside `grid grid-3` or `grid-4` |
| `badge(label, tone)` | `""`, `primary`, `success`, `warning`, `danger`, `info` |
| `alert(kind, message)` | `success`, `error`, `warning`, `info`. Draws nothing when the message is empty |
| `empty_state(title, message, action_label, action_href)` | |
| `data_table(columns, rows)` and `cell(label, body)` | Label each cell with its column. A column or cell named `Actions` aligns right |
| `pagination(current, total, base_path)` | Starts at 1. Keep filters in `base_path` |
| `tabs(label, active, [(path, label)])` | Links, so each tab has its own address |
| `breadcrumb([(path, label)])` | Last item is the current page |
| `dialog(id, trigger, trigger_class, title, description, body)` | Opens without JavaScript |
| `accordion_item(title, body)` | |
| `detail_list(rows)` and `detail(label, body)` | Label and value pairs |
| `progress(label, value, max)` and `bar_chart(label, [(name, n)])` | |
| `avatar(name)`, `time_ago(at_ms, now_ms)`, `icon(name)` | Icon names are listed at the top of `app/ui/icons.blood`. An unknown name draws nothing |
| `qr_code(text, label)` | Returns false when the text is too long |

Public pages also have `hero`, `section`, `feature_grid`, `pricing_table`, `faq`, and `cta`. See
`app/home.blood`.

Put a cell's content in one wrapper element if it has more than one part. On a phone the cell lays
its children out in a row.

## Forms

```blood
v.el("form") { v =>
    v.attr("class", "card medium")
    v.attr("method", "post")
    v.attr("action", "/invoices")
    if !is_valid(errors) { app.ui.alert(mut v, "error", "Check the highlighted fields and try again.") }
    app.ui.field(mut v, "Number", "number", "text", draft.number, errors.number, true)
    app.ui.input(mut v, app.ui.Input { label: "Amount", name: "amount", kind: "number", value: draft.amount.clone(), error: errors.amount.clone(), hint: "Before tax.", required: true })
    app.ui.select_field(mut v, "Status", "status", draft.status, [("draft", "Draft"), ("sent", "Sent")], errors.status, true)
    v.el("div") { v =>
        v.attr("class", "form-actions")
        app.ui.submit(mut v, "Create invoice")
        app.ui.link_button(mut v, "/invoices", "Cancel", "btn btn-secondary")
    }
}
```

- `field` is the short form. `input` takes a struct and adds `hint`, `placeholder`, `autocomplete`,
  `autofocus`, and `id`. Labels, error text, and ARIA attributes are wired for you.
- `upload(mut v, app.ui.Upload { label, name, accept, hint, error, ... })` is the file field. Its form
  needs `enctype="multipart/form-data"`. See `blood-storage`.
- Pictures that people upload: `app.modules.images.draw`. See `blood-images`.
- Also: `textarea`, `checkbox(label, name, value, checked, hint)`, `switch_field(label, name,
  checked, hint)`, `hidden(name, value)`, `submit_as(label, class)`.
- There is no CSRF field. The guard checks where the POST came from.
- Deletes: link to a GET page that shows `confirm_form(action, value, label, cancel_href, warning,
  body)`. It posts `confirm=<value>`, and the handler must check that.

Buttons: `btn` with `btn-primary`, `btn-secondary`, `btn-ghost`, or `btn-danger`, plus `btn-sm`,
`btn-lg`, or `btn-block`.

## Navigation

A module adds links from its `nav(signed_in)`:

```blood
app.ui.NavItem { title: "Invoices", path: "/invoices", icon: "file-text" }
```

`group: "settings"` makes it a settings tab and `group: "public"` puts it in the public header. The
default is the sidebar. A settings tab's page uses `app.ui.settings_page`.

## Styling

- Layout classes: `stack`, `row`, `row-between`, `grid grid-2|3|4`, `split`, `narrow`, `medium`.
  Text: `muted`, `meta`, `mono`, `num`, `break-word`.
- New CSS goes in `public/app.css`, in the matching numbered section, using tokens.
- Themes, page types, and wording are in `DESIGN.md`.
- Inline `style` attributes and scripts are blocked by the page policy. If a page cannot work
  without JavaScript, serve a file from the module and list it in `PageOptions.scripts`. The
  `passkeys` module does this.

## Traps

- `v.attr` calls come before children in an element.
- `v.text` escapes. There is no raw HTML call, and that is deliberate.
- Clone a string from a row before using it in a nested closure.
- Links with unusual schemes, such as `otpauth:`, are dropped from `href`.
