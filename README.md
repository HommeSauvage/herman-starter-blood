# Blood starter

A starting point for web apps, written in [Blood](https://github.com/anomalyco/blood). You get
accounts, teams, email, notifications, a dashboard, and a UI kit in the style of shadcn/ui. It
compiles to one binary, keeps its data in SQLite, and sends the browser plain HTML.

## Run it

```sh
./scripts/setup.sh     # installs the compiler if needed, fetches dependencies
./scripts/seed.sh      # demo data
./scripts/dev.sh       # http://127.0.0.1:8080
```

Sign in with `demo@example.com` and `password123`. The UI kit is at `/dev/ui` and the emails the app
sent are at `/dev/mailbox`. Both exist only locally.

You need macOS 15 or newer on Apple silicon, or Linux on x86-64 or arm64, with git, curl, and Clang
(Apple Clang 17, or Clang 18; 16 is enough on x86-64). Compiling takes 3 to 4 GB of memory.

## What is included

- **Accounts:** sign-up, email verification, password reset, two-factor codes with recovery codes,
  passkeys, a session list, a security log, rate limits, and account deletion.
- **Teams:** roles, email invitations, ownership transfer.
- **Email:** an outbox with retries, sent through Resend, with HTML and text versions.
- **Background jobs:** saved in the database, retried on failure, now, later, or on a schedule.
- **Files:** uploads to the local disk or any S3-compatible service, private by default, with links
  that expire and cleanup of what nobody kept.
- **Images:** location and other metadata removed, smaller versions made in the background, and markup
  that lets the browser pick one.
- **Notifications:** an inbox, email, and per-person preferences.
- **Authorization:** policies in one place, used by every module.
- **Interface:** landing page, dashboard, settings, and a component for most needs, in light and dark.
- **Samples:** shared notes and a blog with drafts. Remove them when you do not need them.

## Make it yours

1. Name and description: `app/brand.blood`.
2. Colours: the tokens at the top of `public/app.css`. Any shadcn theme fits.
3. Your first feature:

   ```sh
   ./scripts/modules.sh new invoices
   ```

   That writes a working module with a table, pages, access rules, and a test. Edit it from there.

## Layout

```
app/        shell, UI kit, sign-in state, authorization, home page, dashboard
modules/    features, one folder each
tests/      tests, in the same layout
public/     stylesheet and icon
scripts/    everything you run
docs/       architecture and walkthroughs
```

`AGENTS.md` is the guide for coding agents, and a good summary for people. `DESIGN.md` covers the
look.

## Configure

Copy `.env.example` to `.env` for local changes. In production set at least `APP_ENV=production`,
`APP_URL`, `MAIL_TRANSPORT=resend`, `RESEND_API_KEY`, and `MAIL_FROM`. The full list is in
`.agents/skills/blood-deploy/SKILL.md`.

## Check

```sh
./scripts/check.sh       # types, tests, build
./scripts/preflight.sh   # configuration
```

## Limits

One running instance, because of SQLite. Files pass through the app's memory, so it suits documents and
photos and not large videos. Background jobs run one at a time. Resend is the
only email provider. There are no live updates: pages change when they load.
