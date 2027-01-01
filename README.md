# Herman Blood Starter

A fast, typed, server-rendered starting point for Herman projects, written in Blood 0.0.30 with blood-web.

## What is already wired

- Server-rendered pages via `http.App` and `web.http.page` (no JS/WASM on the default path).
- SQLite, forward-only migrations, core `users` table, and `web.auth` token sessions with CSRF-protected forms.
- Installable source modules under `modules/`: `auth` (register, login, logout, dashboard, profile, security, password change, login throttling, sign-out-all, dev-mode password reset links; production reset is disabled until mail exists), `teams` (teams, members, roles, email-bound invitation links, self-leave, last-owner protection), `notes` (user-scoped CRUD reference), and `posts` (public blog, author drafts/publishing, safe Markdown).
- A design-system shell in `app/ui/` and `public/app.css`.
- Build, check, migrate, seed, and deploy plumbing in `scripts/`, `Dockerfile`, and `herman.yaml`.

## Run it

```sh
./scripts/setup.sh
./scripts/migrate.sh
./scripts/seed.sh
./target/app --port 8080
```

Open http://127.0.0.1:8080 and sign in with `demo@example.com` / `password123`.

`./scripts/check.sh` runs the Blood compiler checks, native tests, and release build.

## Module catalog

Modules are copy-in Blood source with manifests, lockfile hashes, route-id ranges, and compile-time registry generation. The catalog and installer live in the companion private `blood-modules` repo (`HommeSauvage/blood-modules`). The starter already ships with auth, teams, and notes installed. Installed modules are owned by this project; edit them freely for product work. See `CONTRACT.txt` for the module contract.

## Layout

```
app/            core config, identity, database, routes, UI, entry
modules/        installed source modules (auth, teams, notes, posts)
tests/          core and module test blocks
public/         static assets (app.css)
scripts/        setup, build, check, dev, migrate, seed
target/         build output (gitignored)
herman.yaml     deploy declaration for Herman Hosting
```

## Deploy

The multi-stage `Dockerfile` compiles the native server and serves it on port 8080; `herman.yaml` declares SQLite, migrations, seeds, health at `/health`, and the scheduler heartbeat. Runtime env is injected by the platform; `APP_ENV=production` enables secure cookies and forwarded-host trust.
