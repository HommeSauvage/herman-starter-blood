---
name: blood-storage
description: Store and serve files with app.modules.storage. Covers upload forms, attachments, documents, generated exports, private and public files, signed links that expire, temporary files, deleting, and choosing the local disk or S3, R2, or MinIO. Use whenever a feature accepts, creates, or shows a file. For photos on a page, read blood-images too if it is there.
---

# Files

Every file is a row in `stored_files` plus bytes on a disk. Keep only the file's id in your own table.
To add a file to a form, follow `docs/recipes/uploads.md`. To try the module by hand, open
`/dev/storage` in the running app.

## Functions

All in `app.modules.storage`. They fail with its `Error`; `problem(e)` turns one into a sentence for
the person and logs the detail.

| Call | Does |
|---|---|
| `read_form(req)`, `form.text("name")` | Reads a form with or without files |
| `take_upload(form, field, owner_id, rules)` | Checks the chosen file and stores it as temporary |
| `put(bytes, NewFile { ... })` | Stores bytes the app made, such as an export |
| `keep(id, owner_id)`, `keep_in(mut tx, id, owner_id)` | Makes a temporary file permanent |
| `find(id)` | The `File`: name, mime, size, sha256, owner, visibility, expiry |
| `get(id)`, `exists(id)` | The bytes; whether they are really there |
| `copy(id, NewFile { ... })`, `move_to(id, "s3")` | A second file; the same file on another disk |
| `delete(id)`, `delete_in(mut tx, id)` | Deletes it and the files made from it |
| `set_visibility(id, true)`, `set_expiry(id, at_ms)` | Public or private; when to delete a permanent file |
| `url(id)`, `temporary_url(id, seconds)` | Its address; an address anyone can use until it expires |
| `respond(req, id)` | Sends a file after your own access check |

## Temporary and permanent

A new file is deleted after a day unless it is kept. Call `keep_in` in the transaction that saves the
record. A file the app makes itself can start permanent, with or without an end:

```blood
let file = app.modules.storage.put(csv, app.modules.storage.NewFile {
    owner_id: user.id.clone(), name: "orders.csv", permanent: true, expires_at_ms: now + 604_800_000i64,
})?
```

An expired file stops opening at once. A job removes the bytes within about 5 minutes, and tries again
every hour when a disk refuses. Deleting an account does the same with all files the person owns.

## Who can open it

- A file is private: its owner can open `url(id)`, and everyone else gets a 404.
- `set_visibility(id, true)` opens it to everyone.
- For a link in an email, use `temporary_url`. Anyone who has the link can open it.
- For records shared with a team, add a route of your own: load the record, ask the gate as for any
  other page, then return `app.modules.storage.respond(req, record.file_id)`. Link to that route.

## Types

The type comes from the bytes, never from the name. `detect` knows JPEG, PNG, GIF, WebP, AVIF, PDF, ZIP,
plain text, and common audio and video. Word and Excel files are `application/zip`. CSV is `text/plain`.
Never accept `text/html` or `image/svg+xml`.

Pictures open in the page and everything else downloads.

## Disks

`STORAGE_DISK=local` keeps files in `storage/` beside the database. `STORAGE_DISK=s3` uses a bucket.
The variables are in `.env.example`, and `./scripts/preflight.sh` says what is missing. Each file
remembers its disk, so a switch affects new files only. Keep the old disk's settings while it has files.

A new bucket stays private. Files reach people through the app, which checks who is asking.

## Limits

- Files pass through the app's memory. Keep uploads to a few tens of megabytes. There is no direct
  upload to S3, no resumable upload, and no seeking in video.
- The server answers one request at a time. Reading or writing S3 makes the others wait, usually a
  fraction of a second and 30 seconds at most. Copy and convert many files in a job (`blood-jobs`).
- One file per upload field. For several files, use several fields or several forms.
- An upload must arrive within 60 seconds.
- Nothing scans files for viruses.

## Test

Provide `std.sys.MemFs()` instead of `std.sys.Host`, and files stay in memory. Copy the `provide` line
and the multipart helper from `tests/modules/storage/`.
