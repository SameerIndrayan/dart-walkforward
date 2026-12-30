unlock_columns <- function() c("unlocked_at", "tag", "commit", "config_hash", "first_day", "last_day")

# one line per value like walkforward.train_days=180
settings_lines <- function(x, name = NULL) {
  if (!is.list(x)) {
    # 28 and 28L have to print the same
    values <- if (is.numeric(x)) number_text(x) else as.character(x)
    return(paste0(name, "=", paste(values, collapse = "|")))
  }
  # radix so another language setting cannot change the order
  keys <- if (is.null(names(x))) seq_along(x) else sort(names(x), method = "radix")
  unlist(lapply(keys, function(key) settings_lines(x[[key]], paste(c(name, key), collapse = "."))))
}

# the ledger section is left out since it can only list new gaps in 2026 prices
frozen_hash <- function(cfg) sha256_text(paste(settings_lines(cfg[setdiff(names(cfg), "ledger")]), collapse = "\n"))

# empty text when git has no answer
git_text <- function(...) {
  out <- suppressWarnings(system2("git", shQuote(c(...)), stdout = TRUE, stderr = FALSE))
  if (is.null(attr(out, "status"))) paste(out, collapse = "\n") else ""
}

# commit of the tag once git agrees that nothing moved since
frozen_commit <- function(tag, path) {
  commit <- git_text("rev-parse", "--verify", "--quiet", paste0(tag, "^{commit}"))
  if (!nzchar(commit)) stop("there is no tag called ", tag, " so the settings are not frozen")
  if (commit != git_text("rev-parse", "HEAD")) stop("the current commit is not the one tagged ", tag)
  # new files count too since a new file in R would be loaded
  if (nzchar(git_text("status", "--porcelain"))) stop("commit or undo your changes first since the tag does not cover them")
  # deleting the record is not a way to get a second try
  if (nzchar(git_text("log", "--all", "--format=%h", "--", path))) stop("git has an older ", path, " so the holdout was opened before")
  commit
}

# nothing when the holdout was never opened
read_unlock <- function(path) {
  if (!file.exists(path)) return(NULL)
  record <- data.table::fread(path, colClasses = "character")
  if (!identical(names(record), unlock_columns()) || nrow(record) != 1) stop("the unlock record is damaged: ", path)
  record
}

# passes only with the settings the holdout was opened with
require_unlock <- function(cfg, path) {
  record <- read_unlock(path)
  if (is.null(record)) stop("the holdout is still closed, see scripts/unlock_holdout.R")
  hash <- frozen_hash(cfg)
  if (hash != record$config_hash) {
    stop(
      "refused: the holdout was opened on ", record$unlocked_at, " with settings ", substr(record$config_hash, 1, 12),
      " and these are ", substr(hash, 1, 12)
    )
  }
  record
}

# opens the holdout once and hands back true only for that first time
unlock_holdout <- function(cfg, path, tag, now = Sys.time(), commit_of = frozen_commit) {
  if (file.exists(path)) {
    # same settings again is fine and leaves the record as it was
    require_unlock(cfg, path)
    return(FALSE)
  }
  if (is.null(cfg$holdout)) stop("this config has no holdout section")
  last_day <- as.Date(cfg$holdout$last_day)
  if (as.Date(format(now, "%Y-%m-%d", tz = market_tz)) <= last_day) stop("the holdout is not over yet")
  record <- data.table::data.table(
    unlocked_at = utc_text(now), tag = tag, commit = commit_of(tag, path), config_hash = frozen_hash(cfg),
    first_day = as.character(cfg$data$holdout_start), last_day = as.character(last_day)
  )
  write_table(record, path)
  # a record that cannot be read back is found now and not after the download
  require_unlock(cfg, path)
  TRUE
}
