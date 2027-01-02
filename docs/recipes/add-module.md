# Add a feature module

Example: invoices that belong to one user.

1. Generate it and check that it works before changing anything.

   ```sh
   ./scripts/modules.sh new invoices
   ./scripts/blood.sh test --engine native -k "invoices"
   ```

2. Change the table in `modules/invoices/invoices.blood`. The migration has not run anywhere yet, so
   edit it directly. After it has run on a database you want to keep, add a new one instead.

   ```sql
   CREATE TABLE invoices (id TEXT PRIMARY KEY, user_id TEXT NOT NULL, number TEXT NOT NULL,
     amount_cents BIGINT NOT NULL, due_at_ms BIGINT NOT NULL DEFAULT 0, ...)
   ```

   Update the `Item` struct and each query in `store.blood`. A selected column must have the same name
   as its struct field.

3. Change `Draft`, `Errors`, and `validate` in `store.blood`, and `read_draft` in
   `handlers.blood`. Store money as whole cents. Parse numbers with
   `std.num.parse_i64(text) catch { _ => ... }` and report a bad number as a field error.

4. Change the columns and fields in `pages.blood`. `blood-ui` lists the components.

5. Update `tests/modules/invoices/`: the values it posts, and one test for each rule you added.

6. Finish.

   ```sh
   ./scripts/modules.sh lock
   ./scripts/check.sh
   ```

If people should see each other's records, continue with `team-scoped-crud.md`.
