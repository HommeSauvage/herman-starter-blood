# Recipe — uploads and media

`uploads` (range 600–699, "safe image library" at `/media`) is **catalog-only / paused** and
is not installed in the default starter. When it is available in the catalog and installed,
use it as-is. If a brief needs image uploads and the module is unavailable, build the minimal
version inside an installed module following every rule below — do not relax them.

## If the uploads module is installed

- Routes: `GET /media` (owner's library grid + multipart upload form + notices),
  `POST /media` (upload), `GET /media/{id}` (detail/preview/visibility/delete),
  `GET /media/{id}/file` (bytes), `POST /media/{id}` (update alt/public),
  `POST /media/{id}/delete` (confirm + delete row/file).
- Storage: files live under the uploads directory derived from `DATABASE_PATH`:
  `$(dirname DATABASE_PATH)/uploads` (`data/uploads` locally, `/data/uploads` on the
  platform volume; `data/uploads` for `:memory:`). Keep SQLite and uploads on the same
  persistent volume; on the platform that means `DATABASE_PATH=/data/db` (or `/data/app.db`)
  so uploads land in `/data/uploads`.
- Run `./scripts/preflight.sh`: it reports the uploads dir, writability, whether the module
  is installed, and warns if a production uploads dir is outside `/data`.
- Ownership: only the owner manages files; `/media/{id}/file` is readable by the owner always
  and by others only when `is_public` is on; missing/unauthorized → 404.
- Removal: remove the uploads module with `./scripts/modules.sh remove uploads --yes` (no
  dependents); rows/files remain on disk as residue — clean them up deliberately if desired.

## Non-negotiable rules if you implement uploads inline

1. **Auth + verified guard** on all routes (`guard_verified`), CSRF via the guard on every
   POST; owner-scoped SQL for read/update/delete.
2. **Sniff content** — accept only real raster images (PNG/JPEG/WebP/GIF) by magic bytes
   (e.g. `std.mime.sniff` or explicit signatures). Never trust filename or client
   `Content-Type`. Reject SVG, HTML, PDF, scripts, and polyglots.
3. **Limits** — enforce request size (≈6 MiB) and file size (≤5 MiB), required file, and
   sensible dimension caps; reject truncated/malformed bodies with friendly errors. Parse
   `multipart/form-data` yourself (boundary, headers, binary parts, CRLF) with limits and no
   path traversal.
4. **Storage** — random id + safe extension under the uploads directory beside SQLite;
   original filename is display-only. Validate absolute paths before any filesystem operation.
5. **Serving** — send stored bytes with the stored `Content-Type`,
   `X-Content-Type-Options: nosniff`, `Content-Disposition: inline` with a sanitized
   filename, and sensible `Cache-Control`. Never serve user-controlled HTML/SVG as active
   content. `is_public` defaults off; toggling is owner-only.
6. **Output** — escape alt text and filenames everywhere (`v.text`); previews use
   `/media/{id}/file`; delete requires a confirm field/page + `.btn-danger`.
7. **Persistence** — document that uploads live beside SQLite; production requires
   `DATABASE_PATH` on `/data`. Backups must include the uploads dir. Do not write into
   `public/` or the container filesystem.
8. **Tests + evidence** — crafted multipart bodies (PNG/JPEG/GIF/WebP magic, spoofed
   SVG/HTML, oversized, truncated, boundary tricks, XSS in alt), owner/public ACLs, response
   headers, delete; plus a real `curl -F` multipart upload and `/media/{id}/file` byte check
   (public vs private). Keep evidence under 50 lines.
9. **UI** — responsive `.grid`/`.card` tiles with previews, alt text, visibility badge,
   copy URL, empty state with upload CTA, delete confirm; works at 375px in both themes.
