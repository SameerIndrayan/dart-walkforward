ledger_columns <- function() {
  c(
    "row", "written_at", "delivery_date", "strategy", "zone", "position_mw", "positions",
    "threshold", "cutoff", "settings_hash", "prev_hash", "row_hash"
  )
}

# what the first row points back to
ledger_genesis <- strrep("0", 64)

# rows and last hash sit in a second file since a chain cannot tell that its end was cut off
ledger_tip_path <- function(path) sub("\\.csv$", "_tip.csv", path)

sha256_text <- function(text) digest::digest(text, algo = "sha256", serialize = FALSE)

# hash of every column but the hash itself
hash_ledger_rows <- function(rows) {
  columns <- lapply(setdiff(ledger_columns(), "row_hash"), function(name) as.character(rows[[name]]))
  # new lines cannot be inside a cell so two different rows never make the same text
  lines <- do.call(paste, c(columns, sep = "\n"))
  vapply(lines, sha256_text, character(1), USE.NAMES = FALSE)
}

# everything stays text so the hash sees exactly what is in the file
read_ledger_text <- function(path) {
  data.table::fread(path, colClasses = "character", na.strings = NULL)
}

utc_text <- function(time) format(time, "%Y-%m-%dT%H:%M:%SZ", tz = "UTC")

parse_utc <- function(text) as.POSIXct(text, format = "%Y-%m-%dT%H:%M:%SZ", tz = "UTC")

# the next delivery day on the new york calendar wherever this computer is
tomorrow_in_market <- function(now) as.Date(format(now, "%Y-%m-%d", tz = market_tz)) + 1L

# one message per thing that is wrong and nothing when the ledger holds up
ledger_problems <- function(path, deadline_hour = 5L) {
  tip_path <- ledger_tip_path(path)
  # no files at all just means the first run has not happened
  if (!file.exists(path) && !file.exists(tip_path)) return(character())
  if (!file.exists(path)) return("the ledger is gone but its tip file is still there")
  if (!file.exists(tip_path)) return("the tip file is gone")
  log <- read_ledger_text(path)
  if (!identical(names(log), ledger_columns())) return("the ledger has different columns")
  n <- nrow(log)
  if (n == 0) return("the ledger has no rows")
  first <- function(bad, message) if (any(bad)) sprintf(message, which(bad)[1]) else character()

  problems <- c(
    first(hash_ledger_rows(log) != log$row_hash, "line %d was edited"),
    first(log$prev_hash != c(ledger_genesis, log$row_hash[-n]), "line %d does not follow the line before it"),
    first(log$row != as.character(seq_len(n)), "line %d has the wrong row number")
  )
  tip <- read_ledger_text(tip_path)
  # catches lines cut from the end
  if (!identical(tip$rows, as.character(n)) || !identical(tip$row_hash, log$row_hash[n])) {
    problems <- c(problems, "the last line is not the one in the tip file")
  }
  # dates in a broken chain mean nothing
  if (length(problems) > 0) return(problems)

  written <- parse_utc(log$written_at)
  delivery <- as.Date(log$delivery_date, format = "%Y-%m-%d")
  if (anyNA(written) || anyNA(delivery)) return("a time or date cannot be read")
  c(
    first(c(FALSE, diff(as.numeric(written)) < 0), "line %d is back-dated: written before the line above it"),
    # tomorrow only and before 5 am or the day ahead prices could be out
    first(
      delivery != tomorrow_in_market(written) | as.numeric(written) >= as.numeric(bid_deadline(delivery, deadline_hour)),
      "line %d was not written in time for its delivery day"
    ),
    first(duplicated(log, by = c("delivery_date", "strategy", "zone")), "line %d repeats a position")
  )
}

# an empty table before the first run
read_ledger <- function(path, deadline_hour = 5L) {
  problems <- ledger_problems(path, deadline_hour)
  if (length(problems) > 0) stop("ledger check failed: ", paste(problems, collapse = "; "))
  if (file.exists(path)) return(read_ledger_text(path))
  data.table::setDT(stats::setNames(rep(list(character()), length(ledger_columns())), ledger_columns()))[]
}

# adds one day and hands back how many rows that was
append_ledger <- function(positions, path, now = Sys.time(), deadline_hour = 5L) {
  # never build on a ledger that is already broken
  log <- read_ledger(path, deadline_hour)
  day <- unique(positions$delivery_date)
  if (length(day) != 1) stop("the ledger takes one delivery day at a time")
  # the first version stays even if a second run would now say something else
  if (as.character(day) %in% log$delivery_date) return(0L)
  if (day != tomorrow_in_market(now)) stop("only tomorrow can be written and not ", day)
  if (now >= bid_deadline(day, deadline_hour)) stop("bids for ", day, " are closed so nothing was written")
  n <- nrow(log)
  if (n > 0 && as.numeric(now) < as.numeric(parse_utc(log$written_at[n]))) stop("the clock is behind the last ledger row")

  rows <- data.table::copy(positions)[, lapply(.SD, as.character)]
  rows[, `:=`(row = as.character(n + seq_len(.N)), written_at = utc_text(now), prev_hash = "", row_hash = "")]
  data.table::setcolorder(rows, ledger_columns())
  previous <- if (n > 0) log$row_hash[n] else ledger_genesis
  # one at a time since each hash goes into the next row
  for (i in seq_len(nrow(rows))) {
    data.table::set(rows, i, "prev_hash", previous)
    previous <- hash_ledger_rows(rows[i])
    data.table::set(rows, i, "row_hash", previous)
  }
  dir.create(dirname(path), recursive = TRUE, showWarnings = FALSE)
  # old lines are never written again
  data.table::fwrite(rows, path, append = n > 0)
  data.table::fwrite(data.table::data.table(rows = n + nrow(rows), row_hash = previous), ledger_tip_path(path))
  # read it back so a bad write shows up today
  read_ledger(path, deadline_hour)
  nrow(rows)
}

# skipping bad looking days would also be a way to cheat so gaps are counted
ledger_summary <- function(log) {
  days <- unique(as.Date(log$delivery_date))
  if (length(days) == 0) return("no rows yet")
  span <- as.integer(max(days) - min(days)) + 1L
  sprintf("%d rows for %d days from %s to %s, %d days missing", nrow(log), length(days), min(days), max(days), span - length(days))
}
