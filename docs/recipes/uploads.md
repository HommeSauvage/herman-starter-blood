# Add a file to a form

Example: a receipt on an expense. The `storage` module does the storing, checking, and serving. The
feature keeps one column: the file's id. `blood-storage` lists every function. For a photo that a page
shows, read `blood-images` as well.

1. Generate the module, and add a column to its table in `modules/expenses/expenses.blood`. Add
   `receipt_id` to `Item` and to its queries.

   ```sql
   receipt_id TEXT NOT NULL DEFAULT ''
   ```

2. Raise the request limit on the routes that receive the form. Without this the server refuses
   anything above 1 MiB.

   ```blood
   pub const RECEIPT_MAX: u64 = 5_242_880u64   // 5 MB

   b.add(.Post, "/expenses", CREATE, app.modules.storage.upload_policy(RECEIPT_MAX))?
   ```

3. Add the field to the form in `pages.blood`. The form must have the `enctype`.

   ```blood
   v.attr("enctype", "multipart/form-data")
   app.ui.upload(mut v, app.ui.Upload {
       label: "Receipt", name: "receipt", accept: "image/jpeg,image/png,application/pdf",
       hint: "JPEG, PNG, or PDF, up to 5 MB.", error: errors.receipt.clone(), required: true,
       file_id: draft.receipt_id.clone(), file_name: draft.receipt_name.clone(),
   })
   ```

   `file_id` is what keeps the file when the form is shown again with an error in another field. Add
   `receipt_id` and `receipt_name` to `Draft`, and `receipt` to `Errors` and `is_valid`.

4. Read the form with `read_form` instead of `http.Form`, and take the file. It is stored as
   temporary, so nothing has to be undone when the rest of the form is wrong.

   ```blood
   let form = app.modules.storage.read_form(req) catch { e => return app.ui.error_page(400u16, "Upload failed", app.modules.storage.problem(e)) }
   let draft = Draft { name: form.text("name").trim().clone(), details: form.text("details").trim().clone() }
   let errors = validate(draft)
   let rules = app.modules.storage.Rules { max_bytes: RECEIPT_MAX, types: ["image/jpeg", "image/png", "application/pdf"] }
   let taken: Result<Option<app.modules.storage.File>, app.modules.storage.Error> = try { app.modules.storage.take_upload(form, "receipt", user.id, rules)? }
   match taken {
       .Ok(.Some(file)) => {
           draft.receipt_id = file.id.clone()
           draft.receipt_name = file.name.clone()
       },
       .Ok(.None) => (),
       .Err(e) => errors.receipt = app.modules.storage.problem(e),
   }
   if !is_valid(errors) { return page_new(move user, draft, errors, 422u16) }
   ```

   The handler also needs `http.Client` and `std.sys.Fs` in its `needs`.

5. Save the record and keep the file in one transaction. `keep_in` comes first: when it returns
   false the file is gone, and nothing should be saved.

   ```blood
   let saved: Result<bool, sql.Error> = try {
       sql.tx_write { mut tx =>
           if !app.modules.storage.keep_in(mut tx, draft.receipt_id, user.id)? { return false }
           let _ = tx.exec(sql"INSERT INTO expenses (id, user_id, name, details, receipt_id, created_at_ms, updated_at_ms) VALUES (${id}, ${user.id}, ${draft.name}, ${draft.details}, ${draft.receipt_id}, ${now}, ${now})")?
           true
       }?
   }
   ```

6. Link to it with `app.modules.storage.url(item.receipt_id)`. Only the owner can open it. For
   records shared with a team, see "Who can open it" in `blood-storage`.

7. Delete it with the record: `app.modules.storage.delete_in(mut tx, item.receipt_id)?` in the same
   transaction. When a form replaces a file, keep the new one and delete the old one the same way.

8. Run `./scripts/modules.sh lock`, which records the dependency on `storage`.

9. Test it: a good file, an HTML file named `.png`, another user opening the address (404), and a
   form with an error in another field. Then try a real file in the running app.
