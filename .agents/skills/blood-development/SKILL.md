---
name: blood-development
description: Write and change Blood 0.0.30 code in the Herman Blood starter. Covers first-try syntax, ownership, effects (needs/fails), HTTP routes and handlers, SQL/SQLite, forms and validation, module structure, and the traps agents hit here. Use before editing any .blood file under app/, modules/, or tests/.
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

Heavy `blood` commands in the scripts take one per-checkout compiler lock; run them through
`scripts/blood.sh` or `scripts/check.sh`, not bare `blood` alongside another compile. Iterate
with `./scripts/check.sh --quick` or targeted tests; run full `./scripts/check.sh` at
milestones. See `blood-testing` for the measured memory limits (cold full test ~4 GB, warm
~2.3 GB, server ~35 MB).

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
  `if`/`while`/`match`/`for` headers. Stored closures cannot capture.
- Do not add `useEffect`/`useState` analogues: pages are server-rendered functions. No
  client state, no JSON APIs unless a module truly needs them (passkeys is the exception).
- No enums as generics tricks, no `dyn`, no associated types; use `enum`, `<T: Trait>`, or a
  `service` + `layer`.

## Effects, services and errors

```blood
// Module handler: never fails; every error becomes a response.
pub fn handle(mut req: http.Request) -> http.Response needs { sql.Db, web.auth.Store, crypto.Crypto, std.sys.Clock, std.sys.Random, std.sys.Fs, std.sys.Stdio, app.config.AppConfig } { ... }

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
- Module contract signatures fix the services each export receives. Do not add new required
  services to modules; the core contract is closed. Services available: `std.sys.Host`,
  `sql.sqlite.Open/Memory`, `web.auth.sql.Store`, `crypto.awslc.Sys`, `crypto.awslc.Live`,
  `app.config.Live(cfg)`, `app.routes.Site`, plus `http.Client.Host` inside `work()`.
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

- Every module registers routes inside its reserved id range (`module.json` `routeBase` /
  `routeLimit`); duplicates fail at compile time. `handle(req)` dispatches on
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
- Pages: `app.ui.page(title, .Some(user), "/notes", { v => ... })` or
  `app.ui.error_page(status, title, message)`. For custom `<head>` (SEO blog pages, passkey
  JS) use `web.Head` + `web.http.page(head, .Static, false)` (or `.Tap` when external script
  is required). No inline scripts/styles.
- Sessions: use the core helpers `app.identity.issue_session(req, user_id)` (mint + hashed
  token + metadata, returns `SessionIssue { session_id, token_raw }`),
  `app.identity.rotate_session(req, user_id, old_session_id)`, `revoke_session`,
  `revoke_user_sessions`, `revoke_other_sessions`, `list_sessions` — then set the cookie
  with `web.http.session_cookie_header(token_raw, app.config.AppConfig.cookie_options())`.
  Do not hand-mint sessions in new code; see `modules/auth` and `modules/passkeys` for the
  pattern. Password hashing: `web.auth.hash_password(pw, salt)` /
  `web.auth.verify_password(pw, phc)`.
- Errors: `422` for validation re-renders (set `response.status = 422u16` — see
  `with_status`), `403` for CSRF/role/ownership refusal, `404` for missing **and** foreign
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
- Migrations are forward-only `sql.Migration { version, name, up }` entries returned from the
  owning module's `migrations()`. Versions are globally unique; the runner sorts all
  migrations ascending before applying. Legacy modules applied 1001–4001, so new migrations
  for existing modules use high bands above 4001: core 1 + 9201/9202; auth legacy 1001–1004 +
  9001–9009 (flows) + 9051–9054 (hardening); teams 2001–2003; notes 3001 + 9100; posts 4001;
  passkeys 9301–9304; notifications 7001/7002; mail 8001; uploads 6001+ (paused). SQLite DDL
  only; no `BEGIN`/`COMMIT` inside `up`; never edit an applied migration — append the next
  version (above 4001).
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
5. Destructive actions: require an explicit confirm field (`confirm`) or a confirmation page and
   verify it server-side; use `.btn-danger` and clear copy ("Delete team permanently").
6. Lengths: `std.text.char_count(...)` for user-facing limits; `email.len()` counts bytes for
   storage guards. See `modules/notes/forms.blood` and `modules/posts/forms.blood`.

## Module structure and copy patterns

Modules are copy-in source at `modules/<id>/*.blood` in namespace `app.modules.<id>`; tests live
at `tests/modules/<id>/*.blood`. The generated `app/modules.blood` (from
`scripts/modules.sh` / the catalog installer) wires them; **never hand-edit it**.

Exports every module must provide (exact signatures in `CONTRACT.txt`):
`nav(signed_in)`, `routes(mut b)`, `migrations()`, `seed()`, `handle(mut req)`; modules with
`"worker": true` in `module.json` also export `work(limit) -> u64`. A typical feature splits
into `model.blood` (rows, drafts, errors), `forms.blood` (parsing/validation), `repo.blood`
(SQL), `policy.blood` (ownership/authorization), `pages.blood` (markup via `app.ui`),
`handlers.blood`/`routes.blood` (guards, dispatch, redirects), `seed.blood`. Keep files well
under 500 lines and functions small.

Copy these patterns:

| Need | Read |
|---|---|
| Owned CRUD, list/detail/form, validation, notices, 422 | `modules/notes/` (read `routes.blood`, `pages.blood`, `forms.blood`, `repo.blood`, `policy.blood`, `seed.blood`) |
| Team membership, roles, invitations, danger zone | `modules/teams/` |
| Auth flows, sessions, password reset, 2FA, verification | `modules/auth/` |
| Public pages with custom head + safe Markdown | `modules/posts/` |
| Background outbox worker + retries | `modules/mail/` |
| Notifications (in-app + email channel) | `modules/notifications/` |
| WebAuthn JSON endpoints + external script | `modules/passkeys/` |
| Authorization checks (gates/policies/team roles) | `app/authz.blood` + `modules/teams/` |
| Mail sending from a module | `app.modules.mail.enqueue/available/absolute_link` |
| Emails + alerts helpers | `modules/notifications/`, `modules/auth/` |

Module boundaries: modules may call **core** APIs (`app.identity`, `app.config`, `app.ui`,
`app.authz`, `app.db`) and only the explicitly exported helper APIs of **required** modules
(e.g. notes calls `app.modules.teams.choices_for_user`; auth/teams call
`app.modules.notifications.*`; mail owns `app.modules.mail.*`). Declare the dependency in
`module.json` `requires.modules` — the installer refuses missing/unsatisfied deps and refuses
removing a module another installed module requires. Never reference an absent module's
namespace directly; guard optional integrations with `app.modules.installed("name")` (e.g.
auth links passkeys only when installed). The generated `app.modules.work(limit)` aggregates
worker modules; `app.modules.gate()` aggregates module policies (`"policies": true` +
`register_policies(mut gate)`).

Interaction patterns added in v0.2 (see the dedicated skills):

- **Mail** — the `mail` module owns the outbox + worker. Emit mail with
  `app.modules.mail.enqueue(kind, to, subject, body)`; check
  `app.modules.mail.available()` first and behave honestly when false; build links with
  `app.modules.mail.absolute_link(req, "/path")`. Deliver with `./target/app work`
  (`scripts/work.sh`); inspect local mail at `GET /dev/mailbox` (never in production).
- **Notifications** — call `app.modules.notifications.notify/notify_security/notify_invite`
  instead of composing mail yourself; they write the in-app inbox and route the email channel
  by category/preference.
- **Authorization** — use `app.authz` gates/policies and the shared team role matrix; do not
  hand-roll role string checks in new code. Handler pattern:

  ```blood
  let gate = app.modules.gate()
  let actor = app.authz.Actor.from_user(user)
  let resource = app.authz.Resource { kind: "note", id: note.id.clone(), owner_id: note.user_id.clone(), team_id: note.team_id.clone(), actor_team_role: role }
  let decision = gate.authorize(actor, app.authz.UPDATE, resource)
  if !decision.allowed { return app.ui.denied(decision, "Only the owner can update this note.") }
  ```

  Register policies in `register_policies(mut gate: app.authz.Gate)` (module.json
  `"policies": true`); use `gate.can(actor, ability, resource)` to hide actions in views.
  See `blood-authz`.

## Verification

```sh
./scripts/check.sh          # blood check --all-errors + native tests + fast build
./scripts/preflight.sh      # environment facts (toolchain, DB, mail, worker, modules)
./scripts/report.sh         # one-line JSON snapshot for agents
./scripts/modules.sh validate   # installed module/lockfile/registry consistency
```

Exercise real forms against a server you started on an unused port with a captured PID and a
matching `Origin` header (see `blood-testing`). Keep evidence short (status codes, locations,
SQL counts). Do not write tests unless asked (the Testing Agent rule in the repo `AGENTS.md`
applies to the starter too: add tests only when they are part of the requested deliverable).

## Traps that bite in this repo

- `std.text.char_count` for character limits; byte `.len()` only for storage guards.
- Email lookups: always `app.identity.normalize_email` before comparing/inserting.
- Do not put commas/newlines weirdly in `sql"..."`; use `${x}` interpolation, not
  concatenation.
- Struct field names must match selected column aliases; joins need explicit `AS` names.
- `let id = req.param(0u64) ?? ""` — `param` returns `Option<str>`.
- A `response.status = 422u16` mutation on a moved response needs `let mut`-style ownership:
  follow the existing `with_status(move response, status)` helper.
- In closures (`{ v => ... }`), capture by borrowing; clone strings before storing them in
  markup or moving them into helpers. Loops over rows usually clone `id`/`title` first.
- No `if let`; use `if x is .Some(v)` or `let .Some(v) = x else { ... }`.
- `for i in 0..n` needs `n: u64`; convert with `.to_u64()` after clamping negatives.
- Refuse early: return `app.ui.error_page(404u16, ...)` for missing/foreign rows, never 403
  with existence details.
