---
name: blood-modules
description: Understand and manage the installable modules in the Herman Blood starter: catalog, route ranges, dependency graph, module contract exports (nav/routes/migrations/seed/handle/installed/work), manifest and lockfile, the starter-local modules.sh manager, dependencies, editing owned module source, and adding features or modules. Use when adding a page/table/route to a module, removing an unused module, or checking module consistency.
---

# Modules in the Blood starter

Modules are **copy-in Blood source** under `modules/<id>/` (namespace `app.modules.<id>`),
with tests under `tests/modules/<id>/`. They are installed from the private
`blood-modules` catalog by an installer, recorded in `modules.lock.json`, and wired into the
generated registry `app/modules.blood`. **Once installed they are owned source: edit them
freely** for product work. Never hand-edit `app/modules.blood` or `modules.lock.json`.

`CONTRACT.txt` is the authority for exact signatures; this skill is the working map.

## Default installed modules (routeBase order)

| Range | Module | Depends on | Notes |
|---|---|---|---|
| 100–199 | `auth` | `mail`, `notifications` | Accounts/sessions, email verification, login throttling, password reset (via mail), TOTP 2FA + recovery codes, security settings, session revocation/audit, security alerts. `providesAuth: true`. Legacy 1001–1004 + new 9001–9009 (flows) + 9051–9054 (hardening); 0.2.0. |
| 200–299 | `teams` | `notifications`, `mail` | Teams, members/roles, email-bound invitations (+queued email), ownership transfer confirm page, typed-name delete, helper API for notes, Gate policies (`policies: true`). 2001–2003; 0.2.0. |
| 300–399 | `notes` | `teams` | Team-scoped shared notes + personal notes, All/Personal/team filters, search/pagination **in SQL** (10/page, slim list rows with no bodies), author labels, "Former team" orphans, delete confirm page, Gate policies. 3001 + 9100; 0.2.0. |
| 400–499 | `posts` | — | Public blog at `/posts` (published-only, paginated, slim card projection) + author drafts/publishing at `/posts/manage` (paginated 10/page, summary rows without bodies), safe Markdown subset, Gate policies (`policies: true`). 4001 only; 0.2.0. |
| 500–599 | `passkeys` | `auth`, `notifications` | WebAuthn sign-in + management (`/passkeys`, `/passkeys/sign-in`, JSON options/verify, routes 500–508), browser JS served by the module at `GET /passkeys/client.js` (no `public/` asset); migrations 9301–9304 (rate-limit tables); 0.2.0; Gate policies (`PasskeyPolicy`: VIEW/UPDATE/DELETE, kind `passkey`); alerts passkey_added/renamed/removed; production requires `APP_URL`. |
| 600–699 | `uploads` | `auth` | **Paused / catalog-only, not installed** (if ever delivered: 0.2.0, migrations 6001+). Safe image library at `/media`; stores under `DATABASE_PATH` parent + `/uploads`. |
| 700–799 | `notifications` | `mail` | In-app inbox (`/notifications`, open/read/read-all, paginated) + preferences (`/settings/notifications`) + email channel; exports `notify`, `notify_security`, `notify_invite`, `unread_count`, `email_available` (+ `*_with_base`). 7001/7002; 0.2.0. |
| 800–899 | `mail` | — | Outbox + worker (`worker: true`) loading only the due batch in SQL, transports `log`/`resend`, retries/backoff, dev mailbox `GET /dev/mailbox` (non-production only). No nav item. 8001; 0.2.0. |

Dependency graph: `mail` ← `notifications` ← `auth`, `teams`; `auth` + `notifications` ←
`passkeys`; `teams` ← `notes`; `posts` independent; `uploads` ← `auth`. Installing requires dependencies already installed
and satisfying the version range; removing refuses while another installed module requires it
(even with `--force`); upgrades that would break a dependent are refused. Registry order is
deterministic: routeBase ascending (id tie-break); ranges never overlap. Module removal keeps
DB data/tables (no destructive migration).

## Memory and scaling (what "light modules" means here)

The compiled app is small (server ~35 MB RSS, flat under load); the Blood compiler and data
volume are what grow. Follow these patterns so modules stay bounded:

- **Lists are SQL-scoped.** Push visibility, team filter, search, `COUNT(*)`, and
  `LIMIT/OFFSET` into SQL; load only the page's rows. Select slim list columns (never full
  bodies/HTML), resolve labels with JOINs, and avoid per-row queries or policy checks in render
  loops. Reference: `modules/notes/repo.blood` + `listing.blood` (10/page, own/team/orphan
  visibility mirrored from `policy.blood`), plus `modules/posts` (`PostCard`, `PostSummary`,
  manage pagination). Search uses `instr(lower(title), ${needle}) > 0` with an ASCII-lowercased
  needle so `%`/`_` stay literal and SQLite ASCII folding matches `std.text.ascii_lower_str`.
- **Workers fetch a batch, not the outbox.** Put the due predicate and `LIMIT` in SQL, claim
  rows before delivery, and keep payloads per row bounded. Reference:
  `modules/mail/outbox.blood`. Audit/inbox lists are also capped (50/20 per page).
- **Keep row types honest.** Separate `PostCard`/`PostSummary` from the full `Post`; a list row
  should not carry a 20 KB body it never renders. Normalize large submitted bodies in one
  pass (`Vec<u8>` with capacity) rather than chained `replace` copies.
- **Clone ladder from the guide:** parameters borrow; use `.clone()` only when storing or
  returning an owner; `get_view` borrows, `move` transfers, `Vec.with_capacity` for known
  sizes. Passkeys ceremonies show `move`/borrow cleanup (and the compiler enforces it).
- **Teams** list members/invitations/teams without pagination (constant queries per page, no
  long bodies); paginate if a team can grow large. Auth audit and notifications inbox are
  bounded; the remaining risk is per-page rendering of very large lists.
- **Compiler cost:** a module edit triggers the full compiler (cold test ~4 GB); run heavy
  `blood` commands through `scripts/blood.sh` / `scripts/check.sh` so compiles serialize, and
  keep pure tests in core files (VM ~0.7 GB) when they don't need the app graph. See
  `blood-testing`.

## Starter-local manager (`scripts/modules.sh`)

The private catalog is not needed to inspect or remove modules. The manager is pure Blood run
through the starter toolchain (`tools/modules.blood`); no Bun, no network:

```sh
./scripts/modules.sh list                    # installed modules in routeBase order: id@version, name, routes, auth/worker, files, requires
./scripts/modules.sh installed              # ids one per line (cheap; used by report.sh)
./scripts/modules.sh status                 # count+ids, registry sync, drift/residue count, lockfile
./scripts/modules.sh validate [--strict]    # read-only: lock shape, owned files, registry match, route ranges, deps, pins; warnings for lock drift/residue
./scripts/modules.sh remove <id> [--yes] [--force] [--strict]
./scripts/modules.sh --help
```

- `validate` exits 0 unless the lockfile/registry/dependencies are structurally broken. Locally
  edited or missing owned files are **warnings** (lock drift), as are untracked files/residue;
  `--strict` promotes warnings to exit 1 for provenance gates only. Run `./scripts/modules.sh
  validate` (without `--strict`) in preflight/health checks; don't use the catalog installer's
  `validate` for app health (it compares against releases and treats edits as errors).
- `remove` deletes only files recorded in `modules.lock.json` for that module, updates/deletes
  the lock entry, regenerates `app/modules.blood`, prunes empty dirs, leaves DB/data untouched,
  and refuses while dependents are installed. Locally modified owned files require `--force`;
  untracked files are never deleted (residue is warned). Use `--yes` in scripts.
- **Install/re-add is catalog-only** (not available locally): from `blood-modules`,
  `bun run src/cli.ts install <id> --target <starter>` (or `blood-modules install …` when on
  PATH). Reinstalling with `--force` resets a module to catalog source and rewrites lock hashes.
- **Editing owned modules is expected**: hash drift is not an error; no command refreshes lock
  hashes. To reset, reinstall from the catalog with `--force`. Removing an edited module needs
  `--force`.

## Generated registry (`app/modules.blood`) — never hand-edit

Exports (generated from the lockfile/installed module manifests):

- `pub const AUTH_ENABLED: bool` — any installed module sets `providesAuth`.
- `pub const ROUTE_BASE: u32 = 100u32`.
- `pub fn installed(id: str) -> bool` — compile-time-safe membership check over installed ids;
  use it for optional cross-module links (e.g. auth links `/passkeys` only when
  `app.modules.installed("passkeys")`).
- `pub fn work(limit: u64) -> u64 needs { sql.Db, http.Client, std.sys.Clock, std.sys.Random,
  std.sys.Stdio, std.sys.Env, app.config.AppConfig }` — sums `app.modules.<id>.work(limit)`
  for installed `worker: true` modules (mail); returns 0 with none.
- `pub fn gate() -> app.authz.Gate` — builds a fresh gate and calls each installed policy
  module's `register_policies(mut gate: app.authz.Gate)` (modules declare `"policies": true` —
  currently teams, notes, posts, passkeys). See `blood-authz`.
- `nav`, `routes`, `migrations`, `seed`, `handle` — aggregate the installed modules in order.

Core CLI modes: `./target/app migrate | seed | serve` plus `./target/app work [--limit N]`
(`mail:work` alias) which runs migrations then `app.modules.work(limit)`. There is no
`mail:outbox` CLI; inspect mail at `GET /dev/mailbox` locally or via SQLite.

## Module contract (summary; full text in `CONTRACT.txt`)

Every module exports in namespace `app.modules.<id>`:

```blood
pub fn nav(signed_in: bool) -> Vec<app.ui.NavItem>
pub fn routes(mut b: http.RouterBuilder) fails { http.RouteConflict }
pub fn migrations() -> Vec<sql.Migration>              // forward-only, unique ascending versions in the module's block
pub fn seed() -> u64 needs { sql.Db, crypto.Crypto, std.sys.Clock, std.sys.Random, std.sys.Stdio, std.sys.Env, app.config.AppConfig }
pub fn handle(mut req: http.Request) -> http.Response needs { sql.Db, web.auth.Store, crypto.Crypto, std.sys.Clock, std.sys.Random, std.sys.Fs, std.sys.Stdio, app.config.AppConfig }
pub fn work(limit: u64) -> u64 needs { sql.Db, http.Client, std.sys.Clock, std.sys.Random, std.sys.Stdio, std.sys.Env, app.config.AppConfig }   // only when module.json "worker": true
```

Do not add required services to modules; the contract envelope is closed. `handle` is called
only for route ids in the module's reserved range; unknown ids in range return 404.

`module.json` fields: `id` (must match dir + Blood identifier), `name`, `description`,
`version` (SemVer), `starter { name, repository, testedCommit }`, `requires { toolchain,
bloodWeb, modules: { <id>: "<semver range>" } }`, `routeBase` (>= 100), `routeLimit`,
`providesAuth`, optional `worker` (default false; only mail currently), optional `policies`
(default false; true when the module exports `register_policies`), `install { files, hints }`.
Unknown keys are rejected. Semver ranges: exact, `^`, `~`, comparisons, wildcard, space/comma
AND, `||` OR.

Modules with `"policies": true` export
`pub fn register_policies(mut gate: app.authz.Gate)`; the generated `app.modules.gate()`
calls each of them. Modules with `"worker": true` export `pub fn work(limit: u64) -> u64`.

## Copy patterns / where to add things

- **Add a page, form, route or migration to an existing module** (the common wizard task): edit
  `modules/<id>/` directly. Pick the next route id inside that module's range, add
  `b.add(...)` + a handler arm + a page function, add the next migration version, and add
  tests under `tests/modules/<id>/`. Do not touch `app/modules.blood`. Follow the closest
  existing module (notes for CRUD, teams for roles/invites, auth for credentials, posts for
  public pages, notifications for inbox, mail for worker/outbox). **Migration versions:** the
  runner sorts all migrations ascending; legacy modules already applied 1001–4001, so new
  migrations for existing modules must be above 4001 (high bands: auth 9001–9009/9051–9054,
  notes 9100, core session meta 9201/9202, passkeys 9301–9304). Append the next free number
  above 4001 in that module's band; never renumber or edit an applied migration.
- **Add a brand-new module**: requires the catalog installer (private repo) or operator
  action — wizard agents cannot install from the catalog locally. Do not invent a new route
  range or hand-write registry entries. Prefer extending an installed module or adding the
  feature inside the app's own module; if a separate module is truly needed, propose it to the
  operator/lead. Pick a free route range and a **high-band** migration block above the legacy
  max 4001 (never reuse 1001–4001). Module skeleton: `module.json` +
  `files/modules/<id>/*.blood` + `files/tests/modules/<id>/*.blood` in the catalog, then
  installer + `validate`.
- **Remove an unused module**: `./scripts/modules.sh remove <id> --yes` (add `--force` if you
  edited it); remove dependents first (e.g. passkeys/uploads → auth → notifications → mail);
  run `./scripts/modules.sh validate` and `./scripts/check.sh`. Never edit the generated
  registry by hand. DB tables remain; data is kept.
- **Cross-module calls**: only core APIs + explicitly exported helper APIs of modules you
  declare in `requires.modules`. Notes calls `app.modules.teams.choices_for_user/role_for/
  team_name`; auth/teams call `app.modules.notifications.*`; auth/teams/passkeys use
  `app.modules.mail.*` where needed; auth links passkeys via `app.modules.installed`.
  Never reference an absent module's namespace directly.
- **Module removal resilience**: code must compile and behave when optional modules are absent
  (guard optional links with `installed()`; required modules are enforced by the installer).
- **Tests**: every module owns `tests/modules/<id>/`; keep them passing (`./scripts/check.sh`)
  and update them when behavior intentionally changes.

## Troubleshooting

- `scripts/modules.sh validate` fails: read the `Error:` lines — structural (lock unreadable,
  registry out of sync, route overlap, missing/unsatisfied dependency, bad pins). Fix by
  reinstalling/removing via the tools; do not hand-edit the registry. If the registry is out of
  sync because a module was removed/added manually, reinstall from the catalog or restore the
  module files.
- Warnings about "installed file was modified locally (lock drift)" are normal after app work.
- `blood check` fails with missing `app.modules.<id>`: a required module was removed while a
  dependent/import still references it; reinstall it or remove the dependent too.
- `app.modules.work` does nothing: mail module not installed (or no `worker: true` module).
- Need catalog info (id list, install): read `CONTRACT.txt` / `README.md`; the catalog repo is
  `HommeSauvage/blood-modules` (private) and may not be present locally.
