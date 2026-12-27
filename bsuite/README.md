# BSuite

The Blood reader builds both variants from [the same application](../bebookreader/src)
and package lock. Run `./build.sh all` inside [bebookreader](../bebookreader).
The suite build applies the patches to a temporary copy and adds these Blood
modules in the reader namespace. The original build uses the unchanged source.

## Search

[search.blood](search.blood) chooses a byte in a short ASCII query and scans
for its two case variants. Each candidate must still match the entire query.
This works in paragraphs containing arbitrary UTF-8, since an ASCII byte
cannot land inside a multibyte character. Queries containing S or K fall back
to the existing Unicode matcher when a block contains the corresponding long
s or Kelvin sign. Non-ASCII and long queries also use that matcher. Both
paths return original byte offsets, non-overlapping matches and the same
grapheme-aware excerpts.

## Cover rendering

[cover.blood](cover.blood) shares one reduced JPEG between the half-block view
and the shelf thumbnail during a single open. The decoder scale and SVG image
offset must match. The reader retains up to 1,048,576 pixels in a single slot.
Larger reduced images and different scales require separate decodes. Each view
keeps its original resize, SVG transforms and overlays. PNG encoding is unchanged.

The reader delays expanding an image URL inside an EPUB wrapper until it
knows whether it needs the whole drawing. For ordinary base64 images it
decodes the XML byte slice directly. Escaped, percent-encoded or wrapped URLs
can still use the original parser. The archive, image and SVG limits apply
to both builds. Neither path fetches external images.

[reader.patch](reader.patch) connects these modules to the original reader.
[epub.patch](epub.patch) routes XHTML text to [epub_runs.blood](epub_runs.blood),
which copies normalized runs in bulk and skips entity parsing for plain text.
