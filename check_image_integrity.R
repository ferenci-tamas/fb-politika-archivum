# Check the integrity of every file in `dir`. The real format is taken from the
# magic bytes rather than the extension (many .avif/.png/.webp files here are
# actually JPEGs). Each image is then checked for its end-of-file marker, which
# is lost when a download is truncated, and fully decoded. Videos are skipped.
# Returns a data.table with one row per file; status is "ok", "warning" (decodes,
# but the decoder complained), "broken", or "skipped".
check_images <- function(dir = "./files") {
  # TRUE if raw vector `b` contains bytes `x` starting at position `at`
  has_at <- function(b, x, at = 1) {
    length(b) >= at + length(x) - 1 && all(b[at:(at + length(x) - 1)] == x)
  }
  # Real format from the magic bytes (the extensions in ./files are unreliable)
  sniff <- function(b) {
    if (!length(b)) return("empty")
    if (has_at(b, as.raw(c(0xff, 0xd8, 0xff)))) return("jpeg")
    if (has_at(b, as.raw(c(0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a)))) return("png")
    if (has_at(b, charToRaw("GIF8"))) return("gif")
    if (has_at(b, charToRaw("RIFF")) && has_at(b, charToRaw("WEBP"), 9)) return("webp")
    if (has_at(b, charToRaw("ftyp"), 5)) {
      heif <- c("avif", "avis", "heic", "heix", "mif1")
      is_heif <- any(vapply(heif, \(x) has_at(b, charToRaw(x), 9), logical(1)))
      return(if (is_heif) "avif/heic" else "video")
    }
    "unknown"
  }
  check_one <- function(f) {
    size <- file.size(f)
    hdr <- readBin(f, "raw", 64)
    type <- sniff(hdr)
    if (type == "video") return(list(type, size, "skipped", "video file"))
    if (type == "empty") return(list(type, size, "broken", "empty file"))
    if (type == "unknown") {
      txt <- rawToChar(hdr[hdr >= as.raw(0x20) & hdr < as.raw(0x7f)])
      return(list(type, size, "broken", paste("not an image:", txt)))
    }
    b <- readBin(f, "raw", size)
    ends_with <- function(x) size >= length(x) && all(b[(size - length(x) + 1):size] == x)
    complete <- switch(type,
      jpeg = ends_with(as.raw(c(0xff, 0xd9))),                                      # EOI marker
      png  = ends_with(as.raw(c(0x49, 0x45, 0x4e, 0x44, 0xae, 0x42, 0x60, 0x82))),  # IEND chunk
      gif  = ends_with(as.raw(0x3b)),                                               # GIF trailer
      webp = size >= readBin(b[5:8], "integer", size = 4, endian = "little") + 8,   # RIFF length
      TRUE)
    # Full decode, collecting errors and warnings. magick silently ignores libjpeg
    # warnings (e.g. truncation), so JPEG/PNG go through the jpeg/png packages.
    warns <- character(0)
    err <- withCallingHandlers(
      tryCatch({
        switch(type,
          jpeg = jpeg::readJPEG(b, native = TRUE),
          png  = png::readPNG(b, native = TRUE),
          magick::image_read(b))
        NULL
      }, error = conditionMessage),
      warning = function(w) {
        warns <<- c(warns, conditionMessage(w))
        invokeRestart("muffleWarning")
      })
    status <- if (!complete || !is.null(err)) "broken" else if (length(warns)) "warning" else "ok"
    detail <- paste(c(if (!complete) "missing end marker (truncated)", err, unique(warns)),
                    collapse = "; ")
    list(type, size, status, detail)
  }
  paths <- list.files(dir, full.names = TRUE)
  paths <- paths[!dir.exists(paths)]
  res <- lapply(seq_along(paths), function(i) {
    if (i %% 1000 == 0) message(i, " / ", length(paths))
    check_one(paths[i])
  })
  data.table(
    file   = basename(paths),
    type   = vapply(res, `[[`, character(1), 1),
    size   = vapply(res, `[[`, numeric(1), 2),
    status = vapply(res, `[[`, character(1), 3),
    detail = vapply(res, `[[`, character(1), 4)
  )
}

# img_check <- check_images("./files")
# img_check[status == "broken"]