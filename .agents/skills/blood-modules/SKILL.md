---
name: blood-modules
description: Create, extend, copy, and remove feature modules with scripts/modules.sh. Covers the generated CRUD module, what a module exports, route ids, migrations, dependencies between modules, the lockfile, and account-data deletion. Use when adding a feature with its own table or pages, or when removing a sample module.
---

# Modules

A module is a folder of Blood source in `modules/<id>/`, with tests in `tests/modules/<id>/`. It owns
its routes, tables, pages, and navigation. All modules are yours to edit.

## Create one

```sh
./scripts/modules.sh new invoices --title "Invoices"
./scripts/blood.sh test --engine native -k "invoices"
```

This writes a complete module and its test: records that belong to one user, with a paged list, new
and edit forms, a delete confirmation, a policy, a migration, and account-data deletion. Use a lower
case plural for the id, with `_` between words.

Then change it, in this order:

1. `<id>.blood`: the table in `migrations()`, the nav item, and the policy.
2. `store.blood`: `Item`, `Draft`, `Errors`, `validate`, and the SQL.
3. `handlers.blood`: `read_draft`, and the routes' logic if it differs.
4. `pages.blood`: columns and form fields.
5. The test.
6. `./scripts/modules.sh lock`, if you added, renamed, or deleted files.

Records shared by a team need more than the generated policy. Follow
`docs/recipes/team-scoped-crud.md` and copy from `modules/notes/`.

To add a page to an existing feature, edit its module: the next free route id, `b.add(...)`, an arm
in `handle`, a page function. Nothing needs regenerating.

## What a module exports

```blood
pub fn nav(signed_in: bool) -> Vec<app.ui.NavItem>
pub fn routes(mut b: http.RouterBuilder) fails { http.RouteConflict }
pub fn migrations() -> Vec<sql.Migration>
pub fn seed() -> u64 needs { ... }                       // demo rows, safe to run twice
pub fn handle(mut req: http.Request) -> http.Response needs { ... }
```

Copy the `needs` lists from `tools/module-template/module.blood.txt`. They are the same for every
module, and a module cannot ask for more.

Optional. `lock` finds these in the source and connects them:

| Export | For |
|---|---|
| `register_policies(mut gate: app.authz.Gate)` | Access rules. See `blood-authz` |
| `run_job(kind, payload)` and `recurring_jobs()` | Background jobs. See `blood-jobs` |
| `work(limit: u64) -> u64` | A queue of the module's own, called every second. Only `mail` needs it. Use jobs |
| `delete_account_data(user_id)` and `account_deletion_problem(user_id) -> str` | Deleting an account. The first removes the person's rows. The second returns a reason to refuse, or `""` |

## Route ids

Each module has 100 ids. The built-in modules use 100 to 999, and `new` gives out 1000 and up.
Fixed paths win over `{id}` paths.

## Migrations

```blood
sql.Migration { version: 20270115093000i64, name: "invoices_add_due_date", up: "ALTER TABLE invoices ADD COLUMN due_at_ms BIGINT NOT NULL DEFAULT 0" }
```

- The version is the current UTC time as `YYYYMMDDHHMMSS`. A version lower than one already applied
  is rejected at startup, which is why short numbers do not work. If the app already has a version
  later than now, use that one plus 1. To see the highest:
  `grep -rhoE "version: [0-9]{14}" app modules | sort | tail -1`.
- Never edit or renumber a migration that has run anywhere else. Add another one.
- The older modules have short version numbers. Leave them.

## Using another module

Call its `pub` functions: `app.modules.teams.role_for(team_id, user_id)`. Then run `lock`, which
records the dependency, so `remove` refuses to break the build. For a link that should appear only
when a module is there, use `app.modules.installed("passkeys")`.

## Manager

| Command | Does |
|---|---|
| `list`, `status` | What is installed, with routes and dependencies |
| `new <id> [--title T]` | Writes and registers a module |
| `add <id> --from <dir>` | Copies a module, with tests, from another checkout of this starter |
| `lock` | Records the files on disk and rewrites `app/modules.blood` |
| `validate` | Checks the lock, the registry, dependencies, and route ids |
| `remove <id> --yes` | Deletes a module's files. Add `--force` if you changed them since the last `lock`. Tables and rows stay |

Remove `notes` before `teams`. Remove `images` when the app shows no photos, and `storage` after it when
the app handles no files at all; files already stored stay where they are. `auth`, `mail`, and
`notifications` support the others, so keep them unless the app has no accounts.

Never edit `app/modules.blood` or `modules.lock.json` by hand.
