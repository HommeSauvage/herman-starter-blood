---
name: blood-deploy
description: Build and deploy the app. Covers the Dockerfile, herman.yaml, production environment variables, the background worker, the /data volume, where uploaded files go and whether they are backed up, and a local smoke test of the image. Use before changing Dockerfile or herman.yaml, deploying, or debugging production.
---

# Deploy

The image holds one binary (`target/app`) and `public/`. There is no Node. `herman.yaml` tells Herman
Hosting how to build it, check it, and migrate it.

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
| `QUEUE_WORKER_ENABLED` | `true` | `false` stops the server from starting the worker |
| `STORAGE_DISK` | `local` or `s3` | Where new files go. See "Files" below |
| `AWS_BUCKET`, `AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY` | your values | Required for `s3` |
| `AWS_REGION` | `us-east-1` by default | `auto` for Cloudflare R2 |
| `AWS_ENDPOINT_URL_S3` | unset for AWS | The service's address for R2, MinIO, and others |
| `AWS_USE_PATH_STYLE_ENDPOINT` | unset | Defaults to `true` with an endpoint, `false` for AWS |
| `STORAGE_PREFIX` | unset | Put in front of every key in a shared bucket |
| `HOST`, `PORT`, `APP_ROOT` | set by the image | |

A malformed `APP_KEY` or an unreadable key file stops the app at startup. Check with
`./scripts/preflight.sh`.

`.env` is read by the local scripts only. Never commit secrets.

## herman.yaml

Use only `build`, `runtime`, and `databases`.

- `releaseCommand` migrates before the new version starts. The app also migrates when it boots.
- The web process starts the background worker itself. Do not add `schedules` (hosting does not run
  them) or a second process (it could not see the database). Use a job: `blood-jobs`.

## State

Everything that lasts is in `/data`: the database, `app.key`, and the `storage` folder. SQLite
means one running instance. Restoring a database without its key turns existing two-factor setups into
recovery-code sign-ins.

## Files

With `STORAGE_DISK=local`, uploaded files are in `/data/storage`, on the same volume as the database, so
they survive a deploy and a restart.

**The platform's database backup does not include them.** Herman Hosting copies the SQLite file and
nothing else in `/data`. After a restore or the loss of the volume, the rows are back and the files
are not. The same is true of `app.key`. If the files matter, use `STORAGE_DISK=s3` with a bucket that
keeps versions, or copy `/data/storage` yourself.

Use an `https://` endpoint in production. Outgoing requests are limited to HTTPS and public addresses,
and an `http://` endpoint lifts that for the whole app.

To switch a running app to S3, set the variables and deploy. New files go to the bucket, and old ones
keep working from the volume. `app.modules.storage.move_to(id, "s3")` moves one; do it in a job. When
the bucket is the only copy of a file, do not empty it or change `AWS_BUCKET`.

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
