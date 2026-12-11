# NULL/empty-safe coalescing helper
`%||%` <- function(a, b) if (is.null(a) || length(a) == 0) b else a

# Full-resolution fbcdn image URL. These URLs carry the stored size in
# `cstp=mxWxH` and the requested (downscaled) size in `ctp=...`; `ctp` is not
# covered by the `oh` signature, so dropping it returns the full-size image.
# (Editing `stp` instead fails with 403 "URL signature mismatch".)
fbcdn_full_res <- function(u) sub("[?&]$", "", sub("([?&])ctp=[^&]*&?", "\\1", u))

# --- Media: one row per attached figure/video (linked by postId) -------------
# Extract downloadable media rows (figures/videos) from a single post record.
extract_post_media <- function(p) {
  if (is.null(p$media) || length(p$media) == 0) return(NULL)
  pid <- p$postId %||% NA_character_
  rbindlist(lapply(p$media, function(x) {
    tn <- x[["__typename"]] %||% NA_character_
    # Skip "mediaset" wrapper items that carry no real media type.
    if (is.null(tn)) return(NULL)
    if (identical(tn, "Video")) {
      # Multi-video posts (album grid) nest the video node under video_grid_renderer.
      v <- x$video_grid_renderer$video %||% x
      list(
        postId        = pid,
        media_type    = tn,
        media_id      = x$id %||% NA_character_,
        media_url     = v$permalink_url %||% v$url %||% NA_character_,
        download_url  = v$videoDeliveryLegacyFields$browser_native_hd_url %||%
                          v$videoDeliveryLegacyFields$browser_native_sd_url %||% NA_character_,
        thumbnail_url = x$thumbnail %||% NA_character_
      )
    } else if (identical(tn, "Photo")) {
      list(
        postId        = pid,
        media_type    = tn,
        media_id      = x$id %||% NA_character_,
        media_url     = x$url %||% NA_character_,
        download_url  = x$photo_image$uri %||% x$image$uri %||% x$thumbnail %||% NA_character_,
        thumbnail_url = x$thumbnail %||% NA_character_
      )
    } else if (identical(tn, "GenericAttachmentMedia")) {
      list(
        postId        = pid,
        media_type    = tn,
        media_id      = x$id %||% NA_character_,
        media_url     = NA_character_,
        download_url  = x$large_share_image$uri %||%
                          x$flexible_height_share_image$uri %||% x$thumbnail %||% NA_character_,
        thumbnail_url = x$thumbnail %||% NA_character_
      )
    } else if (identical(tn, "ProfilePicAttachmentMedia")) {
      list(
        postId        = pid,
        media_type    = tn,
        media_id      = x$id %||% NA_character_,
        media_url     = NA_character_,
        download_url  = x$image$uri %||% x$flexible_height_image$uri %||% x$thumbnail %||% NA_character_,
        thumbnail_url = x$thumbnail %||% NA_character_
      )
    } else {
      list(
        postId        = pid,
        media_type    = tn,
        media_id      = x$id %||% NA_character_,
        media_url     = NA_character_,
        download_url  = x$thumbnail %||% NA_character_,
        thumbnail_url = x$thumbnail %||% NA_character_
      )
    }
  }), fill = TRUE)
}

# Build a media table (with derived filename) from a list of post records.
# Drops scraper artifacts: "mediaset_token" pointers (no __typename), which are
# album references rather than actual downloadable figures/videos. Image download
# URLs are rewritten to full resolution (thumbnail_url stays low-res). The filename
# is the last path segment of the download URL (fallback: media URL), stripped
# of any query string / fragment.
build_media_table <- function(posts_list) {
  m <- rbindlist(lapply(posts_list, extract_post_media), fill = TRUE)
  m <- m[!is.na(media_type)]
  m[, download_url := fbcdn_full_res(download_url)]
  m[, filename := {
    src <- fifelse(!is.na(download_url), download_url, media_url)
    base <- sub("[?#].*$", "", src)
    base <- sub("^.*/", "", base)
    fifelse(nzchar(base), base, NA_character_)
  }]
  m[]
}