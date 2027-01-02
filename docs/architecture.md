# Architecture

One process serves pages and stores data in SQLite. It starts a second one, the worker, which sends
email and runs background jobs.

## A request

1. `app/main.blood` reads the configuration, opens the database, runs pending migrations, and starts
   the server.
2. `app/routes.blood` answers `/`, `/health`, `/assets/...`, `/theme.css`, and `/dev/ui`. Route ids from
   100 up go to `app/modules.blood`, which passes each to the module that owns it.
3. The module's `handle` checks who is asking (`app.identity`), loads rows, asks the gate
   (`app.authz`), and returns a page (`app.ui`) or a 303 redirect.

Handlers do not fail: every error becomes a page, with the detail in the server log.

`app/modules.blood` is generated from the modules on disk. It joins their navigation, routes,
migrations, seeds, policies, background work, and account-deletion functions.

## Background work

`app/worker.blood` runs the same binary as `work --watch`, in the same container, because SQLite is a
file only that container can see. It is a separate process so that a crashing job cannot stop the
site: the server starts it again after 3 seconds. It ends when the server ends.

## Files

`modules/storage` keeps one row per file in `stored_files` and the bytes on a disk: a folder beside the
database, or an S3 bucket. The row is written first and deleted last, so a crash leaves a row that the
cleanup job can follow and never bytes that nobody knows about. Deleting, expiring, and closing an
account all set the row's end date. From then on the file does not open, and the job removes the bytes
and then the row, as often as it takes.

Every file goes through the app, also from S3. The app decides who may open it, and the page policy
does not have to allow another host. The price is that the bytes pass through its memory.

`modules/images` builds on this. It removes a photo's metadata before the first byte is stored, so the
original can be shown while a job makes the smaller versions. Each version is a file with the original as
its parent, which is how it gets the same owner, the same visibility, and the same end.

## Data

| Owner | Tables |
|---|---|
| `app/db.blood` | `users`, `auth_session_meta` |
| `app/jobs.blood` | `jobs`, `job_schedules` |
| blood-web | `auth_sessions`, `auth_tokens`, `auth_passkeys`, `auth_passkey_challenges` |
| `auth` | Login attempts, throttles, reset and verification tokens, two-factor secrets and challenges, recovery codes, `auth_audit_log` |
| `teams` | `teams`, `team_members`, `team_invitations` |
| `notifications` | `notifications`, `notification_preferences` |
| `mail` | `mail_outbox` |
| `storage` | `stored_files` |
| `images` | `images`, `image_variants` |
| `notes`, `posts`, `passkeys` | Their own |

Migrations run once, in version order, and only forward. The first modules used short numbers. New
ones use the UTC time, so they sort after everything already applied.

## Decisions worth knowing

- **HTML, not a client app.** Pages carry no script, so there is no state to synchronise and the page
  policy can forbid scripts. Passkeys are the exception, because the browser API needs one.
- **The theme is a cookie.** `/theme.css` returns one `color-scheme` rule, and every colour is a
  light and dark pair. It works before sign-in and without a script.
- **Email goes through a table.** A page never waits for the provider, and a failure is retried. The
  cost is a delay of up to a minute.
- **Policies take a snapshot.** A check gets the actor and a plain description of the record, with no
  database access, so it can be tested as a function.
- **Deleting an account asks each module.** Each says what blocks it, such as owning a team with
  other members, and then deletes its own rows.
- **Modules are copied, not installed from a registry.** The code is in the project, so an agent can
  read it and change it.
