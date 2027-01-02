---
name: blood-authz
description: Authorize actions in the Herman Blood starter with the core app.authz library (Laravel-style gates + policies). Covers Actor, Resource snapshots, Decision statuses, Policy implementations and registration, before hooks, can/authorize checks, the shared team role matrix, and testing. Use whenever a feature checks ownership, team roles, or "who may do this".
---

# Authorization with `app.authz`

`app/authz.blood` is the one home for "who may do what": gates, per-resource policies,
before hooks, and the shared team role matrix. Blood has no runtime reflection, so policies are
plain structs registered per domain and checks receive a **pure `Resource` snapshot** that the
handler loads from the database. Handlers remain the only place that reads rows/memberships.

Do not hand-roll role strings or ownership comparisons in new code. Existing modules are
migrating to `app.authz`; if you touch their authorization, use the gate rather than adding a
second rule set.

## Core types (`app/authz.blood`)

| Type | Meaning |
|---|---|
| `Actor` | `id`, `email_verified`, `is_super_admin`. Build with `Actor.from_user(user)`, `Actor.from_optional(user_opt)`, `Actor.guest()`, or `Actor.super_admin(user)` (explicitly trusted operator). |
| `Resource` | Snapshot: `kind`, `id`, `owner_id`, `team_id`, `actor_team_role`, `target_user_id`, `target_role`, `is_public`, `attrs: Vec<(str, str)>`. Builders: `Resource.new(kind)`, `Resource.owned(kind, id, owner_id)`, `Resource.team(kind, id, team_id, actor_team_role)`, `Resource.public_resource(kind, id)`; dot-access attrs with `Resource.attr(r, "name")`. |
| `Decision` | `{ allowed, status }`. `allow()` → 200, `deny()` → 403, `not_found()` → 404, `deny_with_status(n)`. Use `not_found()` when a foreign resource must stay indistinguishable from a missing one. |
| `Policy` trait | Pure methods `view_any`, `view`, `create`, `update`, `delete`, `restore`, `force_delete`; defaults deny. Implement the abilities you support on a plain struct. |
| `Gate` | Registry of checks keyed by `"<kind>:<ability>"` (or bare ability for globals). `Gate.new()`, `gate.define(kind, ability, fn(Actor, Resource) -> Decision)`, `gate.define_global(ability, fn)`, `gate.before(hook)`. |
| Abilities | Constants `VIEW_ANY`, `VIEW`, `CREATE`, `UPDATE`, `DELETE`, `RESTORE`, `FORCE_DELETE`; team constants `TEAM_VIEW`, `TEAM_UPDATE`, `TEAM_INVITE`, `TEAM_REVOKE_INVITATION`, `TEAM_REMOVE_MEMBER`, `TEAM_CHANGE_ROLE`, `TEAM_DELETE`, `TEAM_TRANSFER_OWNERSHIP`, `TEAM_LEAVE`; custom abilities are plain strings (e.g. `"publish"`). |

Gate evaluation order: **before hook** (default allows `is_super_admin`) → policy check for
`"<kind>:<ability>"` → global ability of the same name → default **deny (403)**. Any
unregistered check denies. Checks are pure: no DB, no services, no failure sets.

## Defining a policy and registering it

```blood
@derive(Copy)
priv struct NotePolicy {}

impl app.authz.Policy for NotePolicy {
    fn view(actor: app.authz.Actor, r: app.authz.Resource) -> app.authz.Decision {
        if r.team_id != "" {
            // Team note: any current member; unknown role denies.
            if r.actor_team_role != "" { app.authz.allow() } else { app.authz.not_found() }
        } else if actor.id == r.owner_id {
            app.authz.allow()
        } else {
            app.authz.not_found()
        }
    }

    fn update(actor: app.authz.Actor, r: app.authz.Resource) -> app.authz.Decision {
        if actor.id == r.owner_id || (r.team_id != "" && r.actor_team_role != "") {
            app.authz.allow()
        } else {
            app.authz.not_found()
        }
    }
}

// Module policy registration: a module whose module.json has "policies": true exports
// register_policies(mut gate: app.authz.Gate), which the generated registry calls.
pub fn register_policies(mut gate: app.authz.Gate) {
    gate.define("note", app.authz.VIEW, { a, r => NotePolicy.view(a, r) })
    gate.define("note", app.authz.UPDATE, { a, r => NotePolicy.update(a, r) })
    gate.define("note", app.authz.DELETE, { a, r => NotePolicy.delete(a, r) })
}
```

- Checks passed to `define` must be non-capturing functions/closures. Type inference usually
  accepts `{ a, r => Policy.method(a, r) }` (as in `modules/teams/policies.blood` and
  `modules/notes/policy.blood`); when it complains, annotate like `tests/authz_tests.blood`:
  `{ (a: app.authz.Actor, r: app.authz.Resource) -> app.authz.Decision => NotePolicy.update(a, r) }`.
- Abilities outside the `Policy` trait (`TEAM_*`, custom strings) can be plain methods
  associated with the policy struct (e.g. `TeamPolicy.invite(actor, resource)`,
  `TeamPolicy.remove_member(...)` in `modules/teams/policies.blood`) and registered the same
  way.
- The generated `app/modules.blood` exposes `pub fn gate() -> app.authz.Gate`: it builds a
  fresh gate and calls each installed policy module's `register_policies(mut gate)` (modules
  declare `"policies": true` in `module.json` — teams, notes, posts, passkeys). Handlers
  call `let gate = app.modules.gate()` after `guard`/`guard_verified` resolves the user. (Do
  not hand-edit `app/modules.blood`; the installer generates `gate()`.) In unit tests, build
  `app.authz.Gate.new()` and call your `register_policies` directly (see
  `tests/authz_tests.blood`).
- Register every ability your handlers check; an unregistered ability denies (403) — safe by
  default, but your feature will silently forbid everyone.

## Checking in handlers

```blood
let user = match app.identity.guard(req) { .Ok(u) => u, .Err(resp) => return resp }
let gate = app.modules.gate()
let actor = app.authz.Actor.from_user(user)
let resource = app.authz.Resource.owned("note", note.id.clone(), note.user_id.clone())
let decision = gate.authorize(actor, app.authz.UPDATE, resource)
if !decision.allowed {
    return app.ui.denied(decision, "Only the owner can update this note.")   // 404 for not_found(), 403 for deny()
}
```

- `app.ui.denied(decision, fallback_message)` renders the branded error page using the
  decision's status (404 → "Not found", 403 → "Forbidden", other → "Not allowed"); use it for
  every policy denial so 404-vs-403 stays consistent. `app.ui.forbidden(message)` and
  `app.ui.not_found(message)` are the direct branded helpers for guards/CSRF/plain role
  refusals outside the gate.
- Convenience flags: `gate.allows(actor, ability, resource)` / `gate.can(...)` (same result;
  use `can` for conditional buttons/links in pages), `gate.denies` / `gate.cannot`,
  `gate.any/all/none(actor, [abilities], resource)`. `authorize` is preferred when you need the
  404-vs-403 status.
- View checks (`gate.can(` / `gate.allows(`) only hide actions; the server re-checks on every
  POST. There is no separate template helper.
- **404 for foreign resources**: policies return `not_found()` for cross-user/cross-team
  reads/writes so existence is not leaked; 403 is for "exists, but you may not" (role refusal
  on a team you belong to, CSRF/permission on a page you can see). Missing rows always 404.
- Load `Resource` fields from the DB honestly: `owner_id` from the row, `team_id` from the
  row, `actor_team_role` from the membership table (empty when not a member),
  `target_user_id`/`target_role` for membership actions, `attrs` for domain state
  (`[("status", post.status)]`, or notes' `[("team_missing", "1")]` for orphaned team notes).
  Never trust client-supplied owner/team/role values.
- Keep snapshot builders and helpers in one place per module: `modules/notes/policy.blood`
  (`note_resource`, `find_authorized`, `visible_notes`), `modules/teams/policies.blood`
  (`team_resource`, `allowed_for(actor, ability, team_id, owner_id, actor_role, target_user_id,
  target_role)`). Candidate SQL narrows to own rows + member teams, then each row runs
  through `gate.allows` so policy is the single visibility decision; create/assign-to-team
  checks also go through the gate with the actor's real membership role.

## Team role matrix (shared by teams, notes, and new features)

```blood
app.authz.ROLE_OWNER / ROLE_ADMIN / ROLE_MEMBER
app.authz.role_valid(role)
app.authz.role_rank(role)   // owner 2, admin 1, member 0, unknown 0
app.authz.team_allows(role, ability)
```

| Ability | owner | admin | member |
|---|---|---|---|
| `TEAM_VIEW` | yes | yes | yes |
| `TEAM_UPDATE`, `TEAM_INVITE`, `TEAM_REVOKE_INVITATION`, `TEAM_REMOVE_MEMBER` | yes | yes | no |
| `TEAM_CHANGE_ROLE`, `TEAM_DELETE`, `TEAM_TRANSFER_OWNERSHIP` | yes | no | no |
| `TEAM_LEAVE` | no | yes | yes |

`team_allows` is the coarse floor; policies add target-specific invariants:

- A team always has exactly one owner. The owner's role cannot be changed or the owner removed;
  owner must not be able to leave; transfer targets a current member (not self) and atomically
  makes old owner `admin`, target `owner`.
- Admins manage invitations and may remove/change plain members, but cannot remove or demote
  other admins (owner can); the owner cannot be removed by anyone.
- Only the owner can delete a team (confirmed) or transfer ownership. Deleting a team removes
  memberships + invitations and leaves notes orphaned for their author (never deletes them).
- Any non-owner member may leave; `--force`/role checks must never create an ownerless team.
- Non-members get 404 for team resources; a member with an insufficient role gets 403.
- Unknown/empty roles deny everything; `role_valid("guest")` is false.

Ownership-only resources (posts, passkeys, personal notes, sessions, notifications): the
owner gets access; others get `not_found()`; team visibility is an additive rule for team
resources (e.g. team notes: author/member); public reads (published posts) use
`Resource.public_resource`/published-only queries, never the owner policy. Passkeys shows
the owner-only pattern: `PasskeyPolicy` registers VIEW/UPDATE/DELETE on `Resource.owned("passkey",
id, owner_id)`; guests, foreign ids and unowned resources return `not_found()` (404), and
handlers additionally scope SQL by `user_id` (defence in depth).

## Hooks

- Default before hook allows `Actor.super_admin` (only when explicitly built with
  `Actor.super_admin(user)`; `Actor.from_user` never sets it). A real admin capability can
  replace it with `gate.before({ (a, ability, r) => ... })` returning `.Allow`, `.Deny`, or
  `.Abstain` to fall through. Do not add a bypass for ordinary users.
- CSRF and authentication are **not** gate concerns: run `guard`/`guard_verified` (or guest
  `check_csrf`) first, then authorize.

## Testing and review

- Policy unit tests (pure, like `tests/authz_tests.blood`): owner/member/stranger/guest,
  each ability, team roles, target invariants (owner protected, admin vs admin, transfer),
  default-deny for unregistered abilities, custom attrs, before hooks.
- Handler integration: second user gets 404 on show/edit/update/delete; non-member cannot
  assign a note to a team; role refusals return 403; anonymous gets 303 `/login`.
- Review checklist: no ad-hoc role/ownership checks added; every mutation re-checks
  server-side; resources built from DB not request; foreign resources return 404; admin/super
  admin paths explicit; team invariants covered by tests.
