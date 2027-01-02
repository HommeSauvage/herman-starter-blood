---
name: blood-development
description: Write and change Blood 0.0.30 code in this app. Covers first-try syntax, ownership, effects (needs/fails), HTTP routes and handlers, SQL/SQLite, forms and validation, module structure, and the traps agents hit here. Use before editing any .blood file under app/, modules/, or tests/.
---

# Blood development in this starter

Blood 0.0.30 is a small, typed, compiled language with services, explicit error sets, and
ownership. The starter compiles with `./scripts/check.sh` (check + native tests + fast build).
When a signature is unclear, ask the toolchain instead of guessing:

```sh
blood guide language | ownership | effects | traps | testing | http
blood map --sig 'std.text.*' | 'std.*json*'
blood show --docs web.http.page
./scripts/check.sh --quick        # check --all-errors + pure VM tests (light inner loop)
./scripts/blood.sh check --all-errors
```

Run the compiler through the scripts. They take a lock, because one compile uses 3 to 4 GB.

## First-try rules (read before writing)

- Declare items `pub` or `priv`; struct fields are `pub` when another file reads them.
- `let` only (never `let mut`); parameters borrow by default, `mut x: T` is exclusive write
  access, `move x: T` takes ownership. Call sites repeat the mode: `f(mut v)`, `f(move x)`
  (dot calls like `v.el(..)` infer `mut`).
- Signature order: `fn f(x: T) -> U needs { S } fails { E }`. `needs` = services,
  `fails` = error types (not `str`). Tests infer `fails`.
- Failure handling: `?` propagates, `?? value` defaults, `expr catch { ... }` handles, and
  `try { f()? } catch { ... }` is the workhorse. There is no `.unwrap()`.
- No imports: `@prelude` items (`Vec`, `Box`, `Option`, `Map`, `Ordering`) are bare; everything
  else is fully qualified (`std.text...`, `web.http...`, `sql...`, `app.identity...`).
- `str` owns; `s[a..b]` is a borrowed slice (clone it to store or return an owner). Use
  `.clone()` to copy owners, `.push(t)` to append to a `str`, `"${expr}"` for interpolation.
- Comments are `//` and `///` only (no `/* */`). One statement per line; no trailing `;`.
- `if x is .Some(v) { ... }` / `let .Some(v) = x else { return }` beat two-arm `match`.
  `match` on `str` supports `"a" | "b" =>`. Enum variants: `fail .NotFound`; catch arms
  qualify variants (`sql.Error.UniqueViolation => ...`).
- Closures go inline into calls: `v.el("div") { v => ... }`; parenthesize closures in
  `if`/`while`/`match`/`for` headers. Do not keep a closure in a `let` to pass it on: write it inline
  or use a named function.
- A `const` can be a `match` pattern only when its value is a single literal.
- Do not add `useEffect`/`useState` analogues: pages are server-rendered functions. No
  client state, no JSON APIs unless a module truly needs them (passkeys is the exception).
- No enums as generics tricks, no `dyn`, no associated types; use `enum`, `<T: Trait>`, or a
  `service` + `layer`.

## Effects, services and errors

```blood
// Module handler: never fails; every error becomes a response.
pub fn handle(mut req: http.Request) -> http.Response needs { sql.Db, web.auth.Store, crypto.Crypto, http.Client, std.sys.Clock, std.sys.Random, std.sys.Fs, std.sys.Stdio, app.config.AppConfig } { ... }

// Helper that can fail: name the exact error set.
priv fn server_error(context: str, e: sql.Error) -> http.Response needs { std.sys.Stdio } {
    std.sys.Stdio.eprintln("notes: ${context} failed: ${e}")
    app.ui.error_page(500u16, "Something went wrong", "Please try again.")
}
```

- `needs { ... }` lists services/layers (e.g. `sql.Db`, `std.sys.Clock`, `web.auth.Store`,
  `crypto.Crypto`, `std.sys.Random`, `std.sys.Stdio`, `std.sys.Fs`, `std.sys.Env`,
  `app.config.AppConfig`). A function may only call what its `needs` row (or its callers' ambient
  stack) provides; tests and `main` wire layers with `provide { ... } { ... }`.
- A module's exports have fixed `needs` lists (see `blood-modules`), and its own functions can use
  only what those provide. `std.sys.Host` and the TLS layers can be provided only in `main` or a
  test. The database cannot be shared with a background task. Services available: `std.sys.Host`,
  `sql.sqlite.Open/Memory`, `web.auth.sql.Store`, `crypto.awslc.Sys`, `crypto.awslc.Live`,
  `app.config.Live(cfg)`, `http.Client` (HTTPS in the app, `http.Client.Stub` in tests), and
  `app.routes.Site`. An HTTP call in a handler holds up every other request: prefer a job.
- Catch specific variants first, then a fallback; never swallow errors silently. `catch` guards
  are pure (no assignment, mutation, `needs` calls, or `fail`).
- Handlers catch their own failures and return branded HTML:
  `app.ui.error_page(500u16, "Something went wrong", "Please try again.")`; log the detail to
  `std.sys.Stdio.eprintln` and never show raw DB/crypto errors to users.
- `catch` on a failing call in an expression: `let v = f() catch { _ => fallback }` (or
  `?? fallback` for `Option`/`Result` defaults). `try { ... } catch { ... }` turns fallible
  code into a `Result`.

## Ownership quick reference

| Situation | Do |
|---|---|
| Pass to a reader | `f(x)` (borrows) |
| Mutate | `f(mut x)`, `let _ = v.push(x)` / `v.push(x)` (dot calls infer mut) |
| Consume / store | `f(move x)`, `Vec.push` stores by move |
| Read one item | `v[i]` (traps if out of range), `v.get_view(i)` (borrows), `v.get_cloned(i)` (owned) |
| Read a struct field from a list | `let title = rows[i].title.clone()` before moving the row |
| Return or store a slice | `s[a..b].clone()` |
| Append one Vec into another | `for i in 0..m.len() { all.push(m[i].clone()) }` (see generated registry) |
| Loop | `for i in 0..n { ... }`; `for x in v` borrows; `for x in move v` drains |
| Conditionals | `let has = a.is_some()`; `if a is .Some(x) { ... }` |

Common compile errors: `moved_read_param` (add `move` at the call site or `.clone()`),
`live_view` (clone before mutating), `cannot_mutate_immutable_borrow` (mark the parameter
`mut` and pass `mut`), `untyped_literal` (annotate or suffix: `0u64`, `0i64`),
`unhandled_failure` (add `?/catch` or the error to `fails`).

## HTTP: routes, requests, responses

```blood
pub const ROUTE_BASE: u32 = 300u32
pub const ROUTE_LIMIT: u32 = 100u32
priv const LIST: u32 = 301u32
priv const CREATE: u32 = 303u32

pub fn routes(mut b: http.RouterBuilder) fails { http.RouteConflict } {
    b.add(.Get, "/notes", LIST)?
    b.add(.Get, "/notes/new", NEW)?
    b.add(.Post, "/notes", CREATE)?
    b.add(.Get, "/notes/{id}", SHOW)?
    b.add(.Get, "/notes/{id}/edit", EDIT)?
    b.add(.Post, "/notes/{id}", UPDATE)?
    b.add(.Post, "/notes/{id}/delete", DELETE)?
}
```

- Every module registers routes inside its reserved id range (`ROUTE_BASE` and `ROUTE_LIMIT`); duplicates fail at compile time. `handle(req)` dispatches on
  `req.route_id()` and returns 404 for unknown ids in range.
- Static paths beat `{id}` params regardless of registration order (`/notes/new` vs
  `/notes/{id}`). Read params with `req.param(0u64) ?? ""`, query with
  `req.query()`, bodies with `req.body_bytes()`.
- Forms are native POST + 303. Parse urlencoded bodies:
  `let pairs = http.Form.parse(std.text.from_utf8_lossy(req.body_bytes()))`;
  `http.Form.get_cloned(pairs, "title") ?? ""`. Query decoding uses the same helpers on
  `req.query()`.
- Guards: signed-in pages/mutations use `app.identity.guard(req)` (303 `/login` when
  anonymous/expired, 403 on CSRF, CSRF enforced on POST); verified-only surfaces use
  `app.identity.guard_verified(req)` (same, plus 303 `/verify-email` while
  `email_verified_at == 0`). Guests posting (login/register/forgot/passkey sign-in) call
  `web.http.check_csrf(req, "", app.config.AppConfig.trust_forwarded_host())` and return 403
  on failure. Redirect after success: `web.http.see_other("/path?notice=created")`.
- Pages: `app.ui.page(title, .Some(user), "/notes", { v => ... })`, or `app.ui.page_with` for a
  status, layout, or `<head>` details. Errors: `app.ui.error_page(status, title, message)`. See
  `blood-ui`.
- Sessions: use the core helpers `app.identity.issue_session(req, user_id)` (mint + hashed
  token + metadata, returns `SessionIssue { session_id, token_raw }`),
  `app.identity.rotate_session(req, user_id, old_session_id)`, `revoke_session`,
  `revoke_user_sessions`, `revoke_other_sessions`, `list_sessions` — then set the cookie
  with `web.http.session_cookie_header(token_raw, app.config.AppConfig.cookie_options())`.
  Do not hand-mint sessions in new code; see `modules/auth` and `modules/passkeys` for the
  pattern. Password hashing: `web.auth.hash_password(pw, salt)` /
  `web.auth.verify_password(pw, phc)`.
- Errors: `422` for validation re-renders (pass the status to `page_with`), `403` for CSRF/role/ownership refusal, `404` for missing **and** foreign
  records, `410` for expired/used tokens/invitations, `429` for throttling.

## SQL and migrations

```blood
@derive(sql.Row)
priv struct Note { pub id: str, pub user_id: str, pub title: str, pub body: str, pub created_at_ms: i64, pub updated_at_ms: i64 }

priv fn list_for_user(user_id: str) -> Vec<Note> needs { sql.Db } fails { sql.Error } {
    sql"SELECT id, user_id, title, body, created_at_ms, updated_at_ms FROM notes WHERE user_id = ${user_id} ORDER BY created_at_ms DESC, rowid DESC".query_as<Note>()?
}

let _ = sql"INSERT INTO notes (id, user_id, title, body, created_at_ms, updated_at_ms) VALUES (${id}, ${user_id}, ${title}, ${body}, ${now_ms}, ${now_ms})".exec()?

let changed = sql"UPDATE notes SET title = ${title} WHERE id = ${id} AND user_id = ${user_id}".exec()?
if changed > 0i64 { /* row matched */ }

let exists: bool = sql"SELECT 1 FROM notes WHERE id = ${id} LIMIT 1".scalar_opt<i64>()? is .Some(_)

// Multi-statement transaction:
let done: Result<bool, sql.Error> = try {
    sql.tx_write { mut tx =>
        let _ = tx.exec(sql"DELETE FROM team_invitations WHERE team_id = ${team_id}")?
        let n = tx.exec(sql"DELETE FROM teams WHERE id = ${team_id}")?
        n > 0i64
    }?
}
```

- Interpolated `sql"..."` values are parameterized; never build SQL with string concatenation.
- Queries: `.query_as<T>()` (Vec), `.query_opt<T>()` (Option), `.scalar<T>()`,
  `.scalar_opt<T>()`, `.exec()` (affected row count as `i64`). Column order/names must match
  the row struct; use `AS` aliases in joins.
- **Bounded list pages:** never load every visible row and filter/paginate in Blood. Put
  visibility, team filter, search (`instr(lower(title), ${needle}) > 0` with an already
  ASCII-lowercased needle), `COUNT(*)`, and `LIMIT/OFFSET` into SQL; select only list columns
  (no bodies) and resolve labels via JOINs. `modules/notes/repo.blood` + `listing.blood` are
  the reference; `modules/posts` adds slim card/summary projections and manage pagination.
  The `list_for_user` snippet above is a simple single-owner query example, not a page query.
- **Workers/batches:** query only the due batch in SQL (`WHERE ... ORDER BY ... LIMIT N`), claim
  rows before sending, and keep payloads bounded; see `modules/mail/outbox.blood`.
- Migrations are `sql.Migration { version, name, up }` entries from the module's `migrations()`. The
  version is the current UTC time, `YYYYMMDDHHMMSS`. SQLite DDL, no `BEGIN`/`COMMIT`. Never edit one
  that has run. See `blood-modules`.
- Seed functions are idempotent, catch every failure, return the count they created, and use
  `DEMO_EMAIL` / `DEMO_PASSWORD` overrides (defaults `demo@example.com` / `password123`). Never
  overwrite existing rows when seeding.
- Every single-row read/write is scoped server-side: list by owner/team id, and resolve
  show/edit/update/delete through the policy helper (foreign rows become `None` → 404). Never
  trust a client-supplied owner id.

## Forms and validation pattern

1. Parse pairs from `req.body_bytes()`; read fields with `http.Form.get_cloned(pairs, name) ?? ""`.
2. Normalize (trim, CRLF→LF, email lowercase via `app.identity.normalize_email`) and validate into
   a `Validated…` struct with per-field error messages; empty message = valid.
3. On error: re-render the same form with the user's raw values and inline errors plus a top
   `app.ui.alert(mut v, "error", "Check the highlighted fields and try again.")`; set 422.
4. On success: write, then `web.http.see_other("/path?notice=code")`; map `notice` query codes
   to `app.ui.alert(mut v, "success", message)` on the target page.
5. Deletes: a GET page with `app.ui.confirm_form`, and a handler that checks `confirm`.
6. Lengths: `std.text.char_count(...)` for user-facing limits; `email.len()` counts bytes for
   storage guards. See `modules/notes/forms.blood` and `modules/posts/forms.blood`.

## Which file to copy

| Need | Read |
|---|---|
| A record with list, form, and delete | `./scripts/modules.sh new <id>`, then edit what it wrote |
| Records shared with a team, search, filters | `modules/notes/` |
| Roles, invitations, several tables in one transaction | `modules/teams/` |
| Public pages, search-engine tags, Markdown | `modules/posts/` |
| Background work with retries | `modules/mail/outbox.blood` |
| JSON endpoints and a script file | `modules/passkeys/` |
| Settings pages, password confirmation | `modules/auth/handlers_settings.blood` |

A module may call `app.*` and the `pub` functions of other modules. Run `./scripts/modules.sh lock`
after adding such a call. Details are in `blood-modules`.

## Traps that bite in this repo

- `std.text.char_count` for character limits; byte `.len()` only for storage guards.
- Email lookups: always `app.identity.normalize_email` before comparing/inserting.
- Do not put commas/newlines weirdly in `sql"..."`; use `${x}` interpolation, not
  concatenation.
- Struct field names must match selected column aliases; joins need explicit `AS` names.
- `let id = req.param(0u64) ?? ""` — `param` returns `Option<str>`.
- `let` bindings can be reassigned and changed. `let mut` is an error.
- A function that calls `app.identity.now_ms()` needs `std.sys.Clock`. The compiler names the missing
  service: add it to `needs`, then to each caller.
- In closures (`{ v => ... }`), capture by borrowing; clone strings before storing them in
  markup or moving them into helpers. Loops over rows usually clone `id`/`title` first.
- No `if let`; use `if x is .Some(v)` or `let .Some(v) = x else { ... }`.
- `for i in 0..n` needs `n: u64`; convert with `.to_u64()` after clamping negatives.
- Refuse early: return `app.ui.error_page(404u16, ...)` for missing/foreign rows, never 403
  with existence details.
