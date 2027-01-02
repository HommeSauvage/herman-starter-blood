---
name: blood-deploy
description: Build and deploy the app. Covers the Dockerfile, herman.yaml, production environment variables, the every-minute worker, the /data volume, and a local smoke test of the image. Use before changing Dockerfile or herman.yaml, deploying, or debugging production.
---

# Deploy

The image holds one binary (`target/app`) and `public/`. There is no Node. `herman.yaml` tells Herman
Hosting how to build it, check it, migrate it, and run the worker.

## Environment

| Variable | Production | Notes |
|---|---|---|
| `APP_ENV` | `production` | Set by the image |
| `APP_URL` | `https://your-domain` | **Required.** Used in emails and for passkeys. Without it, sign-up and resets are refused |
| `MAIL_TRANSPORT` | `resend` | Without email, sign-up is refused, because addresses cannot be verified |
| `RESEND_API_KEY`, `MAIL_FROM` | your values | The sender's domain must be verified in Resend |
| `TRUST_FORWARDED_HOST` | `1` behind a trusted proxy | Lets rate limits and the session list see real addresses. Only when the app cannot be reached directly |
| `DATABASE_PATH` | `/data/db` | Set by the platform |
| `APP_KEY` | 32 bytes, hex or base64 | Optional. If unset, `app.key` is created beside the database |
| `DEMO_PASSWORD` | unset | Setting it creates a demo account |
| `HOST`, `PORT`, `APP_ROOT` | set by the image | |

A malformed `APP_KEY` or an unreadable key file stops the app at startup. Check with
`./scripts/preflight.sh`.

`.env` is read by the local scripts only. Never commit secrets.

## herman.yaml

Only `build`, `runtime`, `databases`, and `schedules` are allowed.

- `releaseCommand` migrates before the new version starts. The app also migrates when it boots.
- The `mail` schedule runs `./target/app work` every minute. It calls `work(limit)` in every module
  that has one, so new background work needs no new schedule. A run has 60 seconds.

## State

Everything that lasts is in `/data`: the database, `app.key`, and uploads if there are any. SQLite
means one running instance. Restoring a database without its key turns existing two-factor setups into
recovery-code sign-ins.

## Try the image

```sh
docker build -t app .
docker run --rm -p 8080:8080 -v "$PWD/data:/data" -e APP_URL=http://localhost:8080 app
curl -s localhost:8080/health      # ok
```

The build compiles with Blood 0.0.30 and links the crypto library, so it needs network access and
several gigabytes of memory. The compiler version is pinned in `Dockerfile`, `package.blood`, and
`scripts/toolchain.sh`. Change all three together.

After deploying, sign up with a real address and check that the email arrives within a minute.
