# Recipe — add, remove, or extend a module

Modules are installable source. The starter ships with `auth`, `teams`, `notes`, `posts`,
`passkeys`, `notifications`, and `mail` installed; `uploads` is catalog-only. See
`blood-modules` for the contract, ranges, and dependency graph.

## Extending an installed module (the normal app task)

1. Confirm the module and its route range in `CONTRACT.txt` / `./scripts/modules.sh list`.
2. Add routes inside that module's id range, handlers, pages, repo SQL, policy, migrations in
   its version block, and tests under `tests/modules/<id>/`. The registry does not change.
3. Do not hand-edit `app/modules.blood` or `modules.lock.json`. Edit module source freely;
   lock drift is a warning (not an error).
4. Keep list pages and workers bounded: filter/search/count/paginate in SQL, select only the
   columns a page renders (never full bodies for tables/cards), and make workers query only
   their due batch with `LIMIT`. See `modules/notes/`, `modules/posts/`, `modules/mail/` and
   the "Memory and scaling" section in `blood-modules`.
5. `./scripts/check.sh` and `./scripts/modules.sh validate` (structural errors fail; local
   edits show as advisory warnings). Heavy compiler calls run through the starter scripts so
   they serialize; don't launch bare `blood test` alongside another compile (`blood-testing`).

## Removing an installed module

```sh
./scripts/modules.sh remove <id> --yes            # unmodified module
./scripts/modules.sh remove <id> --yes --force    # you edited owned files
./scripts/modules.sh validate                     # confirm registry/lock consistent
./scripts/check.sh
```

- Remove dependents first: `passkeys`/`uploads` → `auth`; `teams` → `notes`;
  `notifications` → `auth`/`teams`; `mail` last. The manager refuses while a dependent is
  installed (even with `--force`).
- `remove` deletes only files recorded in the lock for that module, updates the lock,
  regenerates `app/modules.blood`, prunes empty dirs, and **keeps DB tables/data**. Untracked
  files are never deleted (residue is reported/warned). Without `--yes` it prompts; scripts
  should pass `--yes`.
- Reinstall/reset an edited module from the catalog: from `blood-modules`,
  `bun run src/cli.ts install <id> --target <starter> --force` (rewrites lock/registry,
  resets module source to the catalog release). The starter-local manager cannot install
  because the catalog is a private repo.
- After removing a module, check that no remaining module references its namespace; optional
  links must use `app.modules.installed("id")`. Removing `mail` makes
  `app.modules.work` return 0 and breaks notifications/auth/teams dependencies (the manager
  prevents this unless those are removed too).

## Adding a brand-new module (catalog/operator work)

Wizard agents cannot add a catalog module (private repo); prefer extending an installed module
or adding the feature to the app's existing module. When a separate module is warranted, an
operator with `blood-modules` does:

```
blood-modules/
  modules/<id>/
    module.json
    files/modules/<id>/*.blood
    files/tests/modules/<id>/*_tests.blood
```

1. Pick the next free route range (existing: 100 auth, 200 teams, 300 notes, 400 posts,
   500 passkeys, 600 uploads, 700 notifications, 800 mail) and a **high-band** migration block
   above the legacy max 4001 (legacy 1001–4001 are applied history on existing DBs; current
   high bands: auth 9001–9009/9051–9054, notes 9100, core session meta 9201/9202, passkeys
   9301–9304; mail 8001 and notifications 7001/7002 are fixed blocks). The runner sorts all
   migrations ascending.
2. Write `module.json` (strict schema): `id`, `name`, `description`, `version`, `starter`,
   `requires { toolchain, bloodWeb, modules }`, `routeBase`, `routeLimit`, `providesAuth`,
   optional `worker`, optional `policies`, `install { files, hints }`. Set
   `"policies": true` if you export `register_policies(mut gate: app.authz.Gate)`;
   `"worker": true` if you export `work(limit: u64) -> u64`. Declare dependencies in
   `requires.modules` (semver ranges).
3. Implement the contract exports (`nav`, `routes`, `migrations`, `seed`, `handle`; plus
   `work`/`register_policies` as flagged). Follow `notes`/`teams`/`auth` patterns; use
   core APIs only + required modules' exported helpers; guard optional modules with
   `app.modules.installed`.
4. Add tests under `files/tests/modules/<id>/` and a manifest hint block.
5. Validate and install into a scratch starter with the catalog CLI
   (`bun run src/cli.ts validate`, `install <id> --target <starter>`), then run
   `./scripts/check.sh` and `./scripts/modules.sh validate`. Update the catalog
   `registry.json` (`build-registry`) and docs where required.
6. Never edit generated `app/modules.blood` or `modules.lock.json` by hand: the installer
   writes them deterministically (order: routeBase ascending, id tie-break) and validates
   route overlaps and dependency satisfaction.

## Handy checks

```sh
./scripts/modules.sh list
./scripts/modules.sh status
./scripts/modules.sh validate
./scripts/report.sh | jq .modules
```
