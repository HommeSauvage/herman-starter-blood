# Recipe — add a team-scoped CRUD feature (copy Notes)

The `notes` module is the reference for an owned, team-scoped resource. Use it whenever a
feature stores rows that belong to a user and optionally to a team (tasks, bookmarks,
projects, documents, …). For a quick product feature, extend an installed module (or repurpose
the Notes surface in a starter) rather than creating a catalog module — see `add-module.md`.

## 1. Decide the scope rules

- **Personal** (`team_id == ""`): private to the author (`user_id`).
- **Team** (`team_id != ""`): visible to every **current** member of that team; author recorded
  and shown; members may edit/delete as the product requires (Notes lets members edit/delete).
- Non-members: 404 on list/show/edit/update/delete and cannot assign rows to a team they are
  not in.
- Team deletion: rows keep their `team_id`; the author can still see them (as orphaned /
  personal) and clear the team; other former members lose access. Never delete another user's
  rows when a team is deleted.

## 2. Schema (next free migration version in the owning module's block)

```blood
sql.Migration {
    version: 9101i64,                 // next free version above legacy max 4001 (notes' team scope is 9100; see migrations())
    name: "add_bookmarks",
    up: "CREATE TABLE bookmarks (id TEXT PRIMARY KEY, user_id TEXT NOT NULL, team_id TEXT NOT NULL DEFAULT '', title TEXT NOT NULL, url TEXT NOT NULL, created_at_ms BIGINT NOT NULL, updated_at_ms BIGINT NOT NULL); CREATE INDEX idx_bookmarks_team ON bookmarks (team_id, updated_at_ms); CREATE INDEX idx_bookmarks_user ON bookmarks (user_id)",
},
```

- Forward-only: append a new version above the legacy max 4001 (the runner sorts all
  migrations ascending; never reuse or renumber 1001–4001 or edit an applied migration).
- Add `team_id TEXT NOT NULL DEFAULT ''` so existing rows stay personal.
- Index the columns you filter/sort by (`team_id`, `user_id`, `updated_at_ms`).

## 3. Routes inside the module's reserved range

Keep ids inside `ROUTE_BASE..ROUTE_BASE+ROUTE_LIMIT-1` and add a handler arm per id:

```blood
b.add(.Get, "/bookmarks", LIST)?
b.add(.Get, "/bookmarks/new", NEW)?
b.add(.Post, "/bookmarks", CREATE)?
b.add(.Get, "/bookmarks/{id}", SHOW)?
b.add(.Get, "/bookmarks/{id}/edit", EDIT)?
b.add(.Post, "/bookmarks/{id}", UPDATE)?
b.add(.Post, "/bookmarks/{id}/delete", DELETE)?
```

Static paths (`/bookmarks/new`) beat params (`/bookmarks/{id}`). Every handler starts with
`app.identity.guard_verified(req)` (or `guard` if verified email is not required); CSRF is
enforced by the guard on POST. Redirect after success with
`web.http.see_other("/bookmarks/{id}?notice=created")`.

## 4. Authorization with `app.authz` + team roles

Load the row, then the actor's membership role, then authorize:

```blood
let role = match app.modules.teams.role_for(row.team_id.clone(), user.id.clone()) { .Some(r) => r, .None => "" }
let gate = app.modules.gate()
let actor = app.authz.Actor.from_user(user)
let resource = app.authz.Resource {
    kind: "bookmark",
    id: row.id.clone(),
    owner_id: row.user_id.clone(),
    team_id: row.team_id.clone(),
    actor_team_role: role,
}
let decision = gate.authorize(actor, app.authz.UPDATE, resource)
if !decision.allowed { return app.ui.denied(decision, "You cannot edit this bookmark.") }
```

Policy shape (register with `register_policies(mut gate)`; see `blood-authz`):

- `view`: team row → allow when `actor_team_role != ""`; personal row → owner; else `not_found()`.
- `update`/`delete`: team row → member; personal → owner; else `not_found()`.
- `create`: allow signed-in/verified actors; for a team `team_id`, **validate membership in
  the handler** (`app.modules.teams.role_for(team_id, user.id) is .Some(_)`) — never trust a
  posted `team_id`; reject with 422 or force personal.
- On edit, keep `team_id` fixed (Notes behavior) or allow moving only to a team the actor
  belongs to (validate both old and new membership).
- `app.modules.teams.choices_for_user(user.id)` gives the visibility dropdown options
  (`TeamChoice { id, name, role }`, sorted by name); `role_for(team_id, user_id)`,
  `team_name(team_id)`, `is_team_owner(team_id, user_id)`, `can_manage_team(team_id, user_id)`
  are the other exported helpers. `modules/notes/policy.blood` shows the full pattern:
  build a `Resource` snapshot (owner, team, actor role, `attrs`), run candidates through
  `gate.allows`, and route create/assign-to-team through the gate's `CREATE` ability.

## 5. Repository + list query

```blood
// Personal rows + rows in teams the actor belongs to, newest first.
sql"SELECT b.id AS id, b.user_id AS user_id, b.team_id AS team_id, b.title AS title, b.url AS url, b.created_at_ms AS created_at_ms, b.updated_at_ms AS updated_at_ms, COALESCE(u.name, 'Unknown') AS author_name FROM bookmarks b LEFT JOIN users u ON u.id = b.user_id WHERE b.user_id = ${user_id} OR b.team_id IN (SELECT tm.team_id FROM team_members tm WHERE tm.user_id = ${user_id}) ORDER BY b.updated_at_ms DESC, b.rowid DESC".query_as<BookmarkRow>()?
```

- Every write is scoped: `UPDATE ... WHERE id = ${id}` after the policy check, or
  `AND user_id = ${user_id}` for personal-only resources.
- Team filter: `?team=<id>` for a team, `?team=` / absent = All, `?team=personal` = personal.
  Validate an unknown/foreign team filter as empty (never reveal it exists).
- Orphaned rows: if the team row is gone, `team_name` returns `.None` — show "Former team" and
  let the author clear it to personal (the filter for a deleted team is unavailable).
- Escape everything through `v.text`; use parameterized `sql"..."` only.

## 6. Pages

- List: `.card.card-flush` + `.table-wrap.table-stack` table with columns Title, Team (badge
  or "Personal"), Author, Updated, Actions; `data-label` on each `<td>`; filter links/tabs
  (All / Personal / each team) preserving search; `app.ui.pagination`; `empty_state` with CTA.
- Form: `.card.medium` + `.stack`; `app.ui.select_field` for Visibility
  (`[("", "Personal")]` + team choices) with the current value selected; `app.ui.field` for
  title/url; top error alert + inline errors; 422 re-render keeps values; Cancel link.
- Detail: header with Edit + Delete, `.badge` for team, author/updated meta, body; Delete
  uses a confirm field/page and `.btn-danger` (see `blood-ui`).
- Empty/error/success states: `?notice=created|updated|deleted` mapped to `alert`.

## 7. Seed + tests

- Seed idempotently: create demo rows only when absent; create a team row only if the demo
  team exists (`app.modules.teams.role_for`/`choices_for_user`), never fail without teams.
- Tests (copy `tests/modules/notes/`):
  - anonymous → 303 `/login`; unverified → 303 `/verify-email` for verified surfaces;
  - CSRF: missing/foreign Origin → 403, no side effects;
  - personal privacy: another user gets 404 on show/edit/update/delete and no list row;
  - team visibility: member sees/edits/deletes team rows; non-member gets 404; cannot create
    or move a row into a non-member team;
  - filters/search/pagination; orphan after team deletion (author still sees it; can clear);
  - delete confirmation requirement + notice; seed idempotence.
- Run `./scripts/check.sh`; prove real forms with curl (two users, foreign id, CSRF) and check
  list/form/detail at 1440px and 375px.
