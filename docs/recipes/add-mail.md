# Send an email from a feature

Example: tell a customer that an invoice is ready.

1. Decide who it is for. If the person has an account here, use a notification, which also lands in
   their inbox and respects their settings. Skip to step 4.

   ```blood
   let _ = app.modules.notifications.notify(req, user_id, "product", "invoice_ready", "Invoice ${number} is ready", "You can view and pay it now.", "/invoices/${id}")
   ```

2. Otherwise queue an email, and tell the sender the truth about it.

   ```blood
   let sent = app.modules.mail.available() && app.modules.mail.enqueue(
       "invoice_ready", customer_email, "Invoice ${number}",
       "Your invoice is ready:\n\n${app.modules.mail.absolute_link(req, "/pay/${token}")}\n\nIt is due on ${due}.",
   )
   web.http.see_other("/invoices/${id}?notice=${if sent { "sent" } else { "not_sent" }}")
   ```

3. Limit it. Anything that emails an address a user typed can be used to send spam. See
   `rate_hit` in `blood-security`.

4. Run `./scripts/modules.sh lock`, so the dependency on `mail` or `notifications` is recorded.

5. Try it: use the feature and open `/dev/mailbox`. The running app sends it within a second.

6. Test it: with `mail_transport: "log"`, do the action and check `to_email` and `body_text` in
   `mail_outbox`. With `"none"`, check that the page says the email was not sent.
