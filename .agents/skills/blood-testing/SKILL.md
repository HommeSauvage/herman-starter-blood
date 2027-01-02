---
name: blood-testing
description: Verify Blood starter features with the native test runner and real HTTP/browser evidence. Covers test file layout, provide blocks with AWS-LC crypto, in-memory SQLite, request helpers, CSRF/ownership tests, mail/worker/2FA assertions, plus curl smoke scripts with captured PIDs and the preview. Use when adding tests, running ./scripts/check.sh, or proving a change works.
---

# Testing and proving Blood starter changes

Every change must pass `./scripts/check.sh` (typecheck + native tests + fast build). Tests are
the first line of defense; real HTTP/curl (and a browser for UI) is the proof. Never add npm,
Vitest/Jest, Playwright, or a JS test runner — the starter has no Node at runtime and no client
framework.

```sh
./scripts/check.sh                              # full gate under the compiler lock: check --all-errors; native tests; fast build
./scripts/check.sh --quick                      # inner loop: check --all-errors; pure VM tests (no native suite/build)
./scripts/check.sh --lint                       # opt-in: also blood lint (advisory; 0 errors, ~800 style warnings, not gated)
./scripts/blood.sh check --all-errors           # locked targeted compiler commands
./scripts/blood.sh test --engine vm tests/authz_tests.blood   # pure VM test: ~0.7 GB / 1 s
./scripts/blood.sh test --engine native -k "notes"           # run matching tests only
./scripts/blood.sh test --engine native --list               # list test names
./scripts/blood.sh test --engine native tests/modules/notes/notes_tests.blood
./scripts/blood.sh test --engine native --failed             # rerun last failures
```

`blood test` exits `2` when nothing matches, `1` on failure, `0` on success. Use
`scripts/blood.sh test --engine native` exactly as `check.sh` does; host-effect tests (SQLite,
files, crypto, HTTP) need the native engine, while pure unit tests can run faster on VM.

## Compiler memory and concurrency

- The compiler, not the app, is RAM-heavy. Measured on this starter: cold full native test
  ~4.2 GB / ~14 s; warm same checkout ~2.3 GB / ~4 s; cold `blood build --opt 0` ~3.0 GB;
  pure VM `tests/authz_tests.blood` ~0.7 GB / ~1 s. The compiled server is ~35 MB RSS and
  stays flat under thousands of requests.
- Scripts take one per-checkout kernel lock (`target/.compiler.lock`; `lockf` on macOS,
  `flock` on Linux). `scripts/check.sh` holds it for the whole gate, `scripts/blood.sh` for one
  command, and `scripts/build.sh`/`run.sh` only around the build (never while serving). Waiters
  print `[blood] waiting for compiler lock ...`; `BLOOD_COMPILER_LOCK_TIMEOUT` seconds (default
  900; `0` fails fast). Bare `blood` bypasses the lock: never run it concurrently with another
  compile.
- Keep caches warm and stable: do not clean `.blood` / `~/.cache/blood`; do not add `--frozen`
  during iteration (it bypasses warm receipts and behaves cold); avoid flipping
  `BLOOD_DEV_BACKEND` or similar build-env knobs between runs.
- Do not lower `BLOOD_JOBS` "to save memory": `BLOOD_JOBS=1` was 4.15 GB and 2.5x slower,
  and `=2` did not lower peak. Leave the default.
- Two-tier loop: iterate with `./scripts/check.sh --quick` or `./scripts/blood.sh check
  --all-errors` plus targeted tests; run the full native suite (`./scripts/check.sh`) at
  milestones/integration. Don't run two full suites at once.
- The lock is per checkout by default (`target/.compiler.lock`): copies do not share it unless
  `BLOOD_COMPILER_LOCK_FILE` points at a common path. Set that for parallel copies (or work in
  one checkout), and stop servers by captured PID.

## Test layout

- Core tests: `tests/core_tests.blood` (namespace `tests.core`) and
  `tests/authz_tests.blood` (`tests.authz`).
- Module tests: `tests/modules/<id>/*_tests.blood` + a `support.blood` per module. Files in
  one namespace see each other's helpers, so keep helper names distinct. Namespaces vary by
  module — copy the existing ones: teams/notes/mail use `tests.modules.<id>`; auth uses
  `app.tests.auth_support` / `app.tests.auth_*` (call `app.tests.auth_support.test_config()`
  and its request helpers); notifications uses `app.tests.notifications*`.
- Module payloads ship their tests: a new module's tests live under
  `tests/modules/<id>/` and are installed/removed with the module.
- Test names: `test "what the behavior guarantees" { … }` — describe behavior, not methods.
  `test` shares the `fn` namespace; avoid identical names.
- Attributes if needed: `@tag("slow")`, `@skip("why")`, `@timeout(ms: 500)`.

## The standard test fixture

```blood
priv fn test_config() -> app.config.Config {
    app.config.Config {
        app_name: "Notes Test Starter",
        env: "local",
        port: 0u16,
        host: "127.0.0.1",
        db_path: ":memory:",
        app_url: "",
        root_dir: ".",
        trust_forwarded: false,
        mail_transport: "log",          // see app/config.blood for the current full field list
        mail_from: "noreply@example.com",
        mail_from_name: "Test Starter",
        resend_api_key: "",
    }
}

test "notes require sign-in and reject cross-site POSTs" {
    provide {
        std.sys.Host,
        sql.sqlite.Memory,
        web.auth.sql.Store,
        crypto.awslc.Sys,
        crypto.awslc.Live,
        app.config.Live(test_config()),
        app.routes.Site,
        http.Call.Loopback,
    } {
        app.db.migrate()?
        insert_user("u_alice", "Alice", "alice@example.com")?
        let alice = sign_in("u_alice", 1u8)?
        let list_anon = http.Call.execute(req_get_anon("/notes"))?
        assert list_anon.status == 303u16
        assert location_of(list_anon) == "/login"
    }
}
```

- Always include **both** `crypto.awslc.Sys` and `crypto.awslc.Live` (real Argon2/AWS-LC);
  do not use `crypto.Unaudited` in new tests (the whole starter suite runs on AWS-LC).
  `app.config.Config` has defaults for `app_key`/`app_key_problem` and mail fields, so short
  literals compile; copy `test_config()` from the nearest module support file and set
  `mail_transport` when a test exercises mail (`"log"` for available, `"none"` for
  unavailable; `resend` needs `resend_api_key`). Auth/TOTP tests set `app_key` (e.g.
  `TEST_APP_KEY` in `tests/modules/auth/support.blood`) so encryption is available;
  `app.config.Live(test_config())` bypasses env/APP_KEY-file resolution.
- `app.routes.Site` + `http.Call.Loopback` route through real HTTP plumbing in memory:
  `http.Call.execute(req)?` returns `http.ClientResponse` with `.status`, `.header("location")`,
  `.text()?`.
- To exercise the worker/resend path, tests may `provide` `http.Client.Host` (see mail module
  tests); never make real network calls in tests. `app.modules.mail.work(20)` with
  `MAIL_TRANSPORT=log` exercises the real worker without the network.

## Request helpers (copy the module's `support.blood`)

```blood
priv fn req_get_anon(path: str) -> http.ClientRequest {
    http.ClientRequest.get("http://app.test${path}")
}
priv fn req_get(path: str, token: str) -> http.ClientRequest fails { http.InvalidHeader } {
    http.ClientRequest.get("http://app.test${path}").with_header("Cookie", "bw_session=${token}")?
}
priv fn req_post_form(path: str, token: str, form: str) -> http.ClientRequest fails { http.InvalidHeader } {
    http.ClientRequest.post("http://app.test${path}")
        .with_header("Cookie", "bw_session=${token}")?
        .with_header("Origin", "http://app.test")?
        .with_header("Content-Type", "application/x-www-form-urlencoded")?
        .with_text_body(form)
}
```

- Encode form bodies with `std.url.encode_form(mut out, "field"); out.push("="); std.url.encode_form(mut out, value)`
  (see notes support) or write literal `a=b&c=d` for simple ASCII.
- Sign in by inserting a user and minting a real session with `web.auth.mint_token` +
  `web.auth.Store.put_session`; the cookie name is `bw_session` in local env (production uses
  `__Host-bw_session`). `app.config.Live(test_config())` local keeps the readable name.
- CSRF is Origin-based: authenticated POSTs need both the `Cookie` and a matching
  `Origin: http://app.test`; test the **negative** cases too (no Origin → 403, foreign Origin →
  403, no cookie → 303 `/login`, stale token → 303 `/login`).
- Guest POSTs (login/register/forgot/passkey options) need `Origin: http://app.test`; without
  it expect 403.
- Redirects: assert status 303 + `location_of(resp)` (`resp.header("location") ?? ""`);
  follow with a GET to check the rendered page and notice text.

## What to assert for a feature

- **Anonymous:** 303 to `/login` (or `/verify-email` for `guard_verified` pages with an
  unverified user) and no side effects.
- **CSRF:** 403 on missing/foreign Origin for cookie POSTs; 403 on guest POST without Origin.
- **Validation:** 422 re-render with inline error text, preserved values, no DB row.
- **Ownership/roles:** a second user gets 404 for foreign records (show/edit/update/delete) and
  cannot see them in lists; non-members cannot read/assign team notes; role invariants
  (owner protected, last owner, transfer, admin limits).
- **Destructive confirmation:** POST without the confirm field/value is rejected; with it,
  the action succeeds and redirects with the notice.
- **Empty/success states:** empty list text + CTA; notice message after create/update/delete.
- **Migrations/seed:** tables/indexes exist; migrations are idempotent (`app.db.migrate()?`
  twice); seeds create the expected rows once and return 0 on repeat; `DEMO_EMAIL`/
  `DEMO_PASSWORD` overrides via `std.sys.EnvPatch` + `std.sys.Env.Overlay(patch)`. Production
  seed safeguard: with `env: "production"` (and no explicit `DEMO_PASSWORD`) auth/notes/posts/
  teams/notifications seeds create 0 demo records/users; only auth creates the demo user and
  only with an explicit non-empty `DEMO_PASSWORD`.
- **Mail/notifications:** with mail log transport, `app.modules.mail.enqueue(...)` writes a
  queued row; `app.modules.mail.work(20)` marks it sent (log transport); `available()` is false
  when transport is none or resend without key; `/dev/mailbox` renders rows locally and is
  404 in production; notifications write in-app rows and honour category preferences/security.
- **2FA/passkeys:** enable/login/replay/recovery/disable; challenge expiry and attempt cap;
  CSRF; owner-only rename/delete; malformed payloads fail closed. Use fixed clocks
  (`std.sys.Clock.Fixed` / control layers) rather than sleeping.
- **Raw HTML:** assert escaped output (`&lt;script&gt;`) never contains the raw payload; check
  response headers for media (`nosniff`, stored content type).
- **Dead code and regressions:** run the whole suite (`./scripts/check.sh`), not just your
  new tests.

## Real HTTP evidence (curl)

Build fast, then start the server on an unused port with a throwaway database and a captured
PID. Kill only that captured PID — never `pkill`/`pgrep`/kill-by-name (see repo rules):

```sh
./scripts/build.sh --fast
PORT=18080
DB=target/smoke.db
rm -f "$DB" "$DB-wal" "$DB-shm"
APP_ENV=local APP_URL="http://127.0.0.1:$PORT" DATABASE_PATH="$DB" MAIL_TRANSPORT=log \
  ./target/app --port "$PORT" --db "$DB" > target/smoke-server.log 2>&1 &
pid=$!
trap 'kill "$pid" 2>/dev/null || true' EXIT
for i in 1 2 3 4 5 6 7 8 9 10; do
  curl -fsS "http://127.0.0.1:$PORT/health" >/dev/null 2>&1 && break
  sleep 0.3
done
curl -s -o /dev/null -w 'home %{http_code}\n' "http://127.0.0.1:$PORT/"
# Sign in with the demo account; Origin must match the host you call.
curl -s -i -c target/smoke-cookies.txt -H "Origin: http://127.0.0.1:$PORT" \
  --data-urlencode 'email=demo@example.com' --data-urlencode 'password=password123' \
  "http://127.0.0.1:$PORT/login" | sed -n '1,8p'
# CSRF negative: same cookie, no Origin -> 403.
curl -s -o /dev/null -w 'no-origin %{http_code}\n' -b target/smoke-cookies.txt \
  --data-urlencode 'title=x' --data-urlencode 'body=y' "http://127.0.0.1:$PORT/notes"
# Real POST: 303, then follow with GET.
curl -s -o /dev/null -w 'create %{http_code} -> %{redirect_url}\n' -b target/smoke-cookies.txt \
  -H "Origin: http://127.0.0.1:$PORT" --data-urlencode 'title=Smoke' --data-urlencode 'body=Hello' \
  "http://127.0.0.1:$PORT/notes"
```

- New databases start empty unless seeded: run `./scripts/seed.sh --db "$DB"` (or
  `./target/app seed --db "$DB"`) before using the demo account. Seeding is idempotent.
- Production checks: `APP_ENV=production APP_URL=https://example.com ./target/app seed --db "$DB"`
  creates 0 demo records unless `DEMO_PASSWORD` is explicit; a malformed `APP_KEY`, a
  group/other-readable `app.key`, or a missing key in production exits non-zero with a
  non-secret message; `/dev/mailbox` returns 404. `./scripts/preflight.sh` encodes these rules.
  The auto `app.key` sits beside the effective DB (`--db "$DB"`), so isolated smoke DBs get
  their own key and never touch `data/app.key`.
- Worker + local mailbox: `MAIL_TRANSPORT=log APP_ENV=local ./target/app work --db "$DB" --limit 20`
  processes queued rows; `curl -b target/smoke-cookies.txt http://127.0.0.1:$PORT/dev/mailbox`
  shows recent rows (dev only). `scripts/work.sh --db "$DB"` wraps the worker.
- Keep evidence short: status codes, locations, a few grep lines, SQL counts. Save logs under
  `target/` (gitignored) or `/tmp`, not in tracked files. Never paste secrets/cookies.

## Browser and visual checks

- Use the preview (or a real browser) for UI changes: check 1440px and 375px, light and dark
  (OS dark + explicit `data-theme`), keyboard tab order, focus rings, form errors, empty
  states, notice alerts, confirmation copy, and that tables stack instead of overflowing.
- The default path must work with JavaScript disabled; the passkeys pages are the only
  surfaces that require `/passkeys/client.js` (module-served, `.Tap` CSP script-src 'self';
  no `public/` asset). Check the sign-in page's CSP, that `/passkeys/client.js` returns
  `text/javascript` with nosniff, that anonymous `GET /passkeys` → 303 `/login`, foreign
  passkey ids → 404, browser support, and the unconfigured-relied-party error when production
  lacks `APP_URL` (503).
- Watch the server log for 500s and never leave a server or worker running: stop the captured
  PID, clean up temp DBs under `target/`.

## Guardrails

- No new test frameworks, npm dependencies, or e2e harnesses.
- No network calls in tests; resend is exercised with a fake `http.Client` layer or by
  testing payload/retry helpers only.
- Do not weaken or delete existing tests to make a change pass; fix the code or update the
  test when the behavior contract intentionally changes, and call that out in your report.
- Keep `./scripts/check.sh` green before reporting done; report the exact commands and
  results, plus any unresolved gaps.
- Do not start a second heavy compiler while another one is running; use the scripts' lock and
  wait for it rather than launching bare `blood` in parallel.
