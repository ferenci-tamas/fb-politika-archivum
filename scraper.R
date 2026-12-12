# NULL/empty-safe coalescing helper
`%||%` <- function(a, b) if (is.null(a) || length(a) == 0) b else a

# Post ID: `postId` (posts scraper) or `legacyId` (groups scraper: the numeric
# post ID, whereas its `id` is an encoded string), with `id` as a last resort.
get_post_id <- function(p) p[["postId"]] %||% p[["legacyId"]] %||% p[["id"]] %||% NA_character_

# Full-resolution fbcdn image URL. These URLs carry the stored size in
# `cstp=mxWxH` and the requested (downscaled) size in `ctp=...`; `ctp` is not
# covered by the `oh` signature, so dropping it returns the full-size image.
# (Editing `stp` instead fails with 403 "URL signature mismatch".)
fbcdn_full_res <- function(u) sub("[?&]$", "", sub("([?&])ctp=[^&]*&?", "\\1", u))

# --- Media: one row per attached figure/video (linked by postId) -------------
# Extract downloadable media rows (figures/videos) from a single post record.
# The posts scraper stores the items under `media`, the groups scraper under
# `attachments`; the items themselves have the same structure in both. `[[` is
# used for exact name matching (`$` would partially match e.g. `mediaset_token`).
extract_post_media <- function(p) {
  items <- p[["media"]] %||% p[["attachments"]]
  if (length(items) == 0) return(NULL)
  pid <- get_post_id(p)
  rbindlist(lapply(items, function(x) {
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

# --- Shared posts: promoted to records of their own ---------------------------
# A sharing post's `sharedPost` holds the shared post in the regular layout but
# without an ID. Its ID is that of the directly scraped post with the same URL,
# else the numeric post ID in its URL (/posts/, /permalink/, story_fbid=), else
# the URL itself. The ID is stored on the sharing post (-> `sharedPostId`), and
# each shared post that was not scraped directly is appended once as a record of
# its own (-> own row in posts, own media and links, flagged `fromShare`). Its
# pageName/pageUrl/facebookId are those of the page or group where it was shared
# (first sharer), so it stays attached to the scraped page/group.
promote_shared_posts <- function(recs) {
  ids  <- vapply(recs, get_post_id, character(1))
  urls <- vapply(recs, function(p) p$url %||% NA_character_, character(1))
  sharers <- which(vapply(recs, function(p) !is.null(p[["sharedPost"]]), logical(1)))
  sp_url <- vapply(recs[sharers], function(p) p$sharedPost$url %||% NA_character_, character(1))
  sp_id <- fcoalesce(ids[match(sp_url, urls, incomparables = NA)],
                     stringr::str_match(sp_url, "(?:/posts/|/permalink/|story_fbid=)([0-9]+)")[, 2],
                     sp_url)
  recs[sharers] <- Map(function(p, id) { p$sharedPost$postId <- id; p }, recs[sharers], sp_id)
  promoted <- sharers[!is.na(sp_id) & !sp_id %in% ids & !duplicated(sp_id)]
  c(recs, lapply(recs[promoted], function(p) {
    sp <- p$sharedPost
    sp$pageName <- if (is.character(p$pageName)) p$pageName else p$groupTitle  # sharedPost's own `pageName` is a user object
    sp$facebookUrl <- p$facebookUrl
    sp$facebookId  <- p$facebookId
    sp$fromShare   <- TRUE
    sp
  }))
}