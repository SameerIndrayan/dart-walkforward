nyiso_base_url <- "https://mis.nyiso.com/public/csv"

nyiso_feeds <- list(
  dam = list(dir = "damlbmp", stem = "damlbmp_zone"),
  rt = list(dir = "rtlbmp", stem = "rtlbmp_zone"),
  forecast = list(dir = "isolf", stem = "isolf")
)

month_sequence <- function(first_month, last_month) {
  seq(as.Date(first_month), as.Date(last_month), by = "month")
}

# every day of the months that are loaded whatever the files really hold
month_days <- function(first_month, last_month) {
  month_of <- function(day) as.Date(format(as.Date(day), "%Y-%m-01"))
  after <- seq(month_of(last_month), by = "month", length.out = 2)[2]
  seq(month_of(first_month), after - 1L, by = "day")
}

feed_file_name <- function(feed, month) {
  spec <- nyiso_feeds[[feed]]
  if (is.null(spec)) stop("unknown feed: ", feed)
  # nyiso names every monthly zip after the first of the month
  paste0(format(as.Date(month), "%Y%m01"), spec$stem, "_csv.zip")
}

feed_url <- function(feed, month) {
  name <- feed_file_name(feed, month)
  paste(nyiso_base_url, nyiso_feeds[[feed]]$dir, name, sep = "/")
}

is_valid_zip <- function(path) {
  # an html error page saved as .zip fails here instead of deep in the parser
  file.exists(path) && identical(readBin(path, "raw", 2L), charToRaw("PK"))
}

download_month <- function(feed, month, raw_dir, attempts = 3L, refresh = FALSE) {
  dest <- file.path(raw_dir, feed_file_name(feed, month))
  # cached files are never fetched twice unless a running month asks for it
  if (!refresh && is_valid_zip(dest)) return(dest)
  dir.create(raw_dir, recursive = TRUE, showWarnings = FALSE)
  # write to a temp name so a killed download cant look finished
  part <- paste0(dest, ".part")
  on.exit(unlink(part), add = TRUE)
  for (i in seq_len(attempts)) {
    status <- tryCatch(
      utils::download.file(feed_url(feed, month), part, mode = "wb", quiet = TRUE),
      error = function(e) 1L,
      warning = function(w) 1L
    )
    if (identical(as.integer(status), 0L) && is_valid_zip(part)) {
      file.rename(part, dest)
      return(dest)
    }
    # back off a bit before asking again
    Sys.sleep(i)
  }
  stop("could not download ", feed_url(feed, month))
}

file_checksums <- function(paths) {
  data.table::data.table(
    file = basename(paths),
    bytes = file.size(paths),
    sha256 = vapply(paths, digest::digest, "", algo = "sha256", file = TRUE, USE.NAMES = FALSE)
  )
}
