---
name: blood-testing
description: Test and prove changes. Covers the scripts, the in-memory test setup, signing in and posting forms from a test, what to assert, and checking the running app with curl or a browser. Use when adding tests or verifying a change.
---

# Testing

```sh
./scripts/check.sh --quick                                # after each edit
./scripts/blood.sh test --engine native -k "invoices"     # tests whose name contains this
./scripts/blood.sh test --engine native --failed          # only the last failures
./scripts/check.sh                                        # before you finish
```

`-k` matches namespace and test name. Exit code 2 means nothing matched. Tests that use the database
need `--engine native`. Use the scripts and not `blood` directly: one compile takes 3 to 4 GB, and
the scripts make a second one wait.

## A test

`modules.sh new` writes one that covers create, edit, delete, validation, and a second user. Start
from it, or from `tests/modules/notes/`.

```blood
test "invoices: another user gets 404" {
    provide { std.sys.Host, sql.sqlite.Memory, web.auth.sql.Store, crypto.awslc.Sys, crypto.awslc.Live, app.config.Live(test_config()), http.Client.Stub(http.ClientStubConfig.empty()), app.routes.Site, http.Call.Loopback } {
        app.db.migrate()?
        let alice = sign_in("u_alice")?
        ...
        assert get("/invoices/${id}/edit", bob)?.status == 404u16
    }
}
```

- This is the real app with an in-memory database. `http.Call.execute(req)?` goes through the real
  router and returns `.status`, `.header("location")`, and `.text()?`.
- A signed-in request needs the header `Cookie: bw_session=<token>`. A POST also needs
  `Origin: http://app.test`.
- `http.Client.Stub` answers calls to other services. Give it replies with
  `http.ClientStubCtrl.on_get(path, 200u16, "...")`, and read what was sent with
  `http.ClientStubCtrl.requests()`. Without a reply, a call fails.
- Files with the same `namespace` share helpers. Look at the other files in the folder first.
- Set `mail_transport` in the test config: `"log"` for working email, `"none"` for none.
- For time, change the stored timestamp or provide `std.sys.Clock.Fixed`. Do not sleep.

## What to cover

- Signed out: 303 to `/login`, nothing written.
- Another user's record: 404 on view, edit, update, and delete, and missing from lists.
- Wrong input: 422, the message, the typed value still there, nothing written.
- A POST without `Origin`: 403.
- Delete without `confirm`: refused.
- The rule that is special to this feature.

When a test fails because you changed the behaviour on purpose, update it and say so. Otherwise fix
the code.

## The running app

```sh
./scripts/build.sh --fast
export APP_ENV=local DATABASE_PATH=target/smoke.db
./target/app seed
./target/app --port 18080 > target/smoke.log 2>&1 & pid=$!
curl -s -c target/jar -o /dev/null -w '%{http_code}\n' -H 'Origin: http://127.0.0.1:18080' \
  -d 'email=demo@example.com' -d 'password=password123' http://127.0.0.1:18080/login
curl -s -b target/jar http://127.0.0.1:18080/invoices | grep -c '<tr'
kill "$pid"
```

Stop only the process you started, by its id. For a visual change, open the page at 1440 and 390
pixels, in light and dark. `/dev/mailbox` shows the email a flow sent.
