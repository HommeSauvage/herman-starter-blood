# Accounts: how the sign-in features fit together

Read this before changing `modules/auth` or `modules/passkeys`. The rules are in `blood-security`.

## Email verification

Sign-up creates an unverified account and emails a link that works once, for 24 hours. Until it is
used, `guard_verified` sends the person to `/verify-email`. Only Profile stays open, so they can fix
a mistyped address. Changing the address later needs the password, resets verification, and tells
the old address.

## Password reset

`/forgot-password` gives the same answer whether or not the account exists. The link works once, for
30 minutes. A reset signs out every session.

## Two-factor codes

1. `/settings/two-factor` asks for the password, then shows a QR code and a setup key.
2. The first correct code turns it on and shows 10 recovery codes, once.
3. At sign-in, a correct password leads to `/two-factor-challenge`. No session exists yet.

- A code works once. The setup code cannot also be used to sign in.
- After 10 wrong codes in 10 minutes the account's second step is locked, across all challenges, and
  the person is alerted.
- Secrets are encrypted with `APP_KEY`. If one cannot be read, a recovery code is still required.
- Turning it off needs the password and a code, and signs out the other sessions.

## Passkeys

- People add them at `/passkeys` after confirming their password, and sign in at
  `/passkeys/sign-in`. The password stays, so losing a passkey does not lock anyone out.
- A passkey is tied to the site's address, `APP_URL` in production. Changing the domain invalidates
  all of them.
- The browser part is `modules/passkeys/client_js.blood`, served at `/passkeys/client.js`.
- A passkey sign-in does not ask for a two-factor code. It already proves two things.

## Deleting an account

Settings, Profile, Delete account. It asks for the password, refuses while the person owns a team
with other members, and then calls `delete_account_data` in every module.

## Trying it locally

Links show on the page and in `/dev/mailbox`. Chrome's developer tools have a virtual authenticator
for passkeys, under More tools, WebAuthn.
