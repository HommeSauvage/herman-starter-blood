# Recipe — uploads and media

There is no uploads module. When a feature needs files from users, add them to that feature's module
and follow every rule here.

## Rules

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
   copy URL, empty state with upload CTA, delete confirm; works at 390px in both themes.
