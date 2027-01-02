---
name: blood-jobs
description: Run work in the background with app.jobs. Covers slow work after a request (calling an AI or another API, imports, reports), delayed work such as reminders and expiry, and repeated work such as daily digests and cleanup, plus retries, cancelling, and testing. Use whenever something must happen later, regularly, or without making the page wait.
---

# Background jobs

A job is a row in the app's database. The worker beside the server runs it, usually within a second.
There is nothing to start or configure, locally or in production.

## Add one

In the module that owns the work, for example `invoices`:

```blood
// In a handler. The payload is the record's id: load the record again in the job.
app.jobs.add("invoices.make_pdf", invoice_id)?
app.jobs.add_at("invoices.remind", invoice_id, due_at_ms)?

// Once per id while it waits. The same id cancels it.
app.jobs.add_once("remind:${invoice_id}", "invoices.remind", invoice_id, due_at_ms)?
app.jobs.cancel("remind:${invoice_id}")?

// Saved together with the record, or not at all.
sql.tx_write { mut tx =>
    let _ = tx.exec(sql"INSERT INTO invoices ...")?
    app.jobs.add_in(mut tx, "invoices.make_pdf", invoice_id)?
}?
```

These fail with `sql.Error`. Handle it like any other failed save: the user must not see success.

## Run it

Export both functions from `modules/<id>/<id>.blood`, then run `./scripts/modules.sh lock`. A kind
must start with the module's id.

```blood
pub fn run_job(kind: str, payload: str) -> Result<(), str> needs { sql.Db, http.Client, std.sys.Clock, std.sys.Random, std.sys.Fs, std.sys.Stdio, std.sys.Env, app.config.AppConfig } {
    if kind == "invoices.make_pdf" { return make_pdf(payload) }
    if kind == "invoices.remind" { return remind(payload) }
    if kind == "invoices.cleanup" { return cleanup() }
    .Err("unknown job ${kind}")
}

/// Times are UTC. Return [] when nothing repeats.
pub fn recurring_jobs() -> Vec<app.jobs.Recurring> {
    [app.jobs.daily_at("invoices.cleanup", 3i64, 0i64)]
}
```

`every_minutes(kind, n)` and `hourly(kind)` also exist. Runs missed while the app was off happen once.

## Rules

- **Safe to repeat.** A job can run twice. Check the record first ("already reminded? return .Ok"),
  and send an idempotency key to APIs that take one.
- **Gone is done.** If the record was deleted, return `.Ok(())`.
- Return `.Err("reason")` to try again after 1, 5, 15, and 60 minutes. After 5 attempts it is marked
  `failed` and kept for 30 days. Never put secrets in the reason or the payload.
- Jobs run one at a time, and one must finish within 10 minutes. Set a timeout on every HTTP call.
  Split a big import into one job per part.
- A job cut off by a crash or a deploy runs again 10 minutes later.
- Show the state in your own table (`status` on the record), so the page can say "Working on it" or
  "Failed". Pages do not update by themselves.
- There is no `Request` in a job. For links use `APP_URL`, and the `_with_base` functions in
  `notifications`.
- Email needs no job: `mail.enqueue` already queues it.

## Check

Failed jobs appear in the server log as `jobs: <kind> ...`. To look at the queue:
`SELECT kind, status, attempts, last_error FROM jobs`.

In a test, call `run_job` directly and check the rows, twice if it has side effects. To test that an
action adds a job, count the rows in `jobs`.
