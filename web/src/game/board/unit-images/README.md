# Unit images

One square webp per Unit profile: `<profile_id>.webp`, and `<profile_id>.siege.webp` for the Siege
Mode look. A profile with no file is drawn as a plain filled Base.

Add only art this project has the right to publish. Make the files from your own copies with
`node web/scripts/import-unit-images.mjs <folder>`: it takes the folder's png, jpg and webp files,
each already named after its profile, crops the centre square and writes it here at 256 px. It
needs ImageMagick (`magick`) and downloads nothing. A name that is no profile, or two files with the
same name, refuse the whole folder.
