---
name: blood-images
description: Show uploaded photos well with app.modules.images. Covers profile pictures, product photos, covers, galleries, and logos, with smaller versions, cropping, srcset, and removal of location data. Use whenever a feature accepts or shows a picture that a person uploads, or needs a new picture size.
---

# Images

The module takes a JPEG, PNG, or WebP, removes its metadata, stores it with `app.modules.storage`, and
makes smaller versions in a background job. Keep only the file's id in your own table. To try it, open
`/dev/images` in the running app.

## Add a photo to a form

Follow `docs/recipes/uploads.md`, with these differences. The example is a photo on a product.

1. The route, and the field in the form:

   ```blood
   b.add(.Post, "/products", CREATE, app.modules.storage.upload_policy(app.modules.images.MAX_BYTES))?

   app.ui.upload(mut v, app.ui.Upload {
       label: "Photo", name: "photo", accept: app.modules.images.ACCEPT,
       hint: "JPEG, PNG, or WebP, up to 20 MB.", error: errors.photo.clone(), required: true,
       file_id: draft.photo_id.clone(), file_name: draft.photo_name.clone(),
   })
   ```

2. In the handler, `images.take_upload` instead of `storage.take_upload`. Save with
   `storage.keep_in`, as in the recipe.

   ```blood
   let rules = app.modules.images.Rules { required: true }
   let taken: Result<Option<app.modules.storage.File>, app.modules.storage.Error> = try { app.modules.images.take_upload(form, "photo", user.id, rules)? }
   ```

3. Show it. Load in the handler, which needs `std.sys.Stdio`, and draw in the page:

   ```blood
   let photo = app.modules.images.load(item.photo_id, "card")
   ```

   ```blood
   if photo is .Some(picture) { app.modules.images.draw(mut v, picture, item.name) }
   ```

   The last argument is the alt text: what the picture shows. Pass `""` only when the text beside it
   already says so. `load` gives `.None` when the picture is gone.

4. Run `./scripts/modules.sh lock`.

## Sizes

They are in `modules/images/presets.blood`, and no address can ask for another one.

| Preset | Gives |
|---|---|
| `avatar` | A 96 by 96 square, and 192 by 192 for sharp screens |
| `card` | Cropped to 4:3, 400 and 800 pixels wide |
| `photo` | The whole picture, at most 480, 960, and 1600 pixels on its longer side |

Add one for each new kind of place. `crop: true` fills the box and cuts from the middle. `crop: false`
keeps everything. Set `sizes` to how wide the picture really is on the page. A changed preset replaces
the versions of each picture the next time a page shows it. A picture is never made larger than it is.

## Until the versions are ready

They are made the first time a page shows the picture, usually within seconds. Until then `draw` uses the
original, which is already clean and upright but can be large. Nothing needs to be done, and the next
visit gets the small ones. They are made once per preset.

## Who can see it

The versions follow the original: private to its owner, or public after
`app.modules.storage.set_visibility(id, true)` or with `Rules { is_public: true }`. Make a picture public
only when the page that shows it is public.

For a page that already checked access, such as a team's list, use `load_shared` instead of `load`. Its
addresses open for anyone who has them, for one to two hours.

Deleting the picture with `app.modules.storage.delete` or `delete_in` deletes the versions, and so does
deleting the account.

## Limits

- No GIF, HEIC, AVIF, or SVG. iPhones send a JPEG when the field has `accept: ACCEPT`. Animated pictures
  become still.
- Versions are JPEG, or lossless WebP or PNG when that is smaller or the picture is transparent. There
  is no lossy WebP and no AVIF encoder.
- 50 megapixels for an ordinary JPEG, 25 for PNG, WebP, and progressive JPEG, and 16,384 pixels on a side.
- The job needs up to about 350 MB of memory for the largest pictures, and about 110 MB for a phone photo.
- The colour profile of a phone's JPEG is kept. Those of PNG and WebP files are not carried over, so very
  strong colours can look slightly duller.

For pictures that did not come from a form, such as an import or a generated image, call
`app.modules.images.put(bytes, app.modules.storage.NewFile { ... })`. For a file that is already stored,
pass it `app.modules.storage.get(id)?`. The original file stays as it is, with its metadata.

## Test

Copy the `provide` line and `run_next_job` from `tests/modules/images/`. `load` before the job has
`ready == false`, and after it `true`.
