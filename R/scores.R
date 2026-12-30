score_columns <- function() {
  c("row", "row_hash", "scored_at", "mwh", "gross_pnl", "cost_per_mwh", "net_pnl")
}

# results get their own file so the ledger never has to be opened for a change
ledger_scores_path <- function(path) sub("\\.csv$", "_scores.csv", path)

# turns the letters of one row back into megawatts
letter_positions <- function(letters, size) {
  sides <- c(S = 1, B = -1, "." = 0)[strsplit(letters, "", fixed = TRUE)[[1]]]
  if (anyNA(sides)) stop("unknown letter in positions: ", letters)
  unname(sides) * size
}

# prices of one zone and day in clock order or nothing while any of them is missing
full_day_prices <- function(prices, day, in_zone) {
  hours <- prices[delivery_date == day & zone == in_zone][order(hour_local, occurrence)]
  wanted <- hour_grid(day)
  same_hours <- identical(hours$hour_local, wanted$hour_local) && identical(hours$occurrence, wanted$occurrence)
  # half a day of prices would score half a trade
  if (!same_hours || !all(is.finite(hours$dam) & is.finite(hours$rt))) return(NULL)
  hours
}

score_row <- function(entry, prices, cost_per_mwh) {
  hours <- full_day_prices(prices, as.Date(entry$delivery_date), entry$zone)
  # stays pending
  if (is.null(hours)) return(NULL)
  position <- letter_positions(entry$positions, as.numeric(entry$position_mw))
  if (length(position) != nrow(hours)) stop("row ", entry$row, " does not have one letter per hour")
  # four decimals is exact since prices have two and the cost has four
  data.table::data.table(
    row = entry$row, row_hash = entry$row_hash,
    mwh = sum(abs(position)),
    gross_pnl = round(sum(hourly_pnl(position, hours$dam, hours$rt, 0)), 4),
    cost_per_mwh = cost_per_mwh,
    net_pnl = round(sum(hourly_pnl(position, hours$dam, hours$rt, cost_per_mwh)), 4)
  )
}

empty_scores <- function() {
  data.table::data.table(
    row = character(), row_hash = character(), scored_at = character(), mwh = numeric(),
    gross_pnl = numeric(), cost_per_mwh = numeric(), net_pnl = numeric()
  )
}

# one message per thing that is wrong and nothing when every score fits its ledger row
score_problems <- function(log, path) {
  if (!file.exists(path)) return(character())
  scores <- data.table::fread(path, colClasses = "character", na.strings = NULL)
  if (!identical(names(scores), score_columns())) return("the scores file has different columns")
  first <- function(bad, message) if (any(bad)) sprintf(message, which(bad)[1]) else character()
  entry <- log[match(scores$row, log$row)]
  unknown <- is.na(entry$row_hash) | entry$row_hash != scores$row_hash
  # the other checks need the ledger row
  if (any(unknown)) return(first(unknown, "score %d does not belong to a ledger row"))

  number <- function(name) suppressWarnings(as.numeric(scores[[name]]))
  amounts <- vapply(c("mwh", "gross_pnl", "cost_per_mwh", "net_pnl"), number, numeric(nrow(scores)))
  # a single score comes back as a plain vector
  amounts <- matrix(amounts, nrow = nrow(scores), dimnames = list(NULL, c("mwh", "gross", "cost", "net")))
  scored <- parse_utc(scores$scored_at)
  if (!all(is.finite(amounts)) || anyNA(scored)) return("a number or time in the scores cannot be read")
  traded <- nchar(gsub(".", "", entry$positions, fixed = TRUE)) * as.numeric(entry$position_mw)
  c(
    first(duplicated(scores$row), "score %d is for a row that already has one"),
    first(as.numeric(scored) < as.numeric(realtime_available_at(entry$delivery_date)), "score %d was made before its delivery day was over"),
    first(abs(amounts[, "mwh"] - traded) > 1e-6, "score %d has other mwh than its ledger row"),
    # rounding to four decimals can be off by a hair
    first(abs(amounts[, "gross"] - amounts[, "mwh"] * amounts[, "cost"] - amounts[, "net"]) > 2e-4, "score %d does not add up")
  )
}

read_scores <- function(log, path) {
  problems <- score_problems(log, path)
  if (length(problems) > 0) stop("score check failed: ", paste(problems, collapse = "; "))
  if (!file.exists(path)) return(empty_scores())
  text <- c("row", "row_hash", "scored_at")
  # numbers without decimals would come back as integers
  data.table::fread(path, colClasses = list(character = text, numeric = setdiff(score_columns(), text)))
}

# rows without a score whose delivery day is over
due_rows <- function(log, scores, now) {
  waiting <- log[!row %in% scores$row]
  if (nrow(waiting) == 0) return(waiting)
  waiting[as.numeric(realtime_available_at(delivery_date)) <= as.numeric(now)]
}

# scores what it can and hands back how many rows that was
append_scores <- function(prices, ledger_path, cost_per_mwh, now = Sys.time(), deadline_hour = 5L) {
  path <- ledger_scores_path(ledger_path)
  log <- read_ledger(ledger_path, deadline_hour)
  due <- due_rows(log, read_scores(log, path), now)
  new <- data.table::rbindlist(lapply(seq_len(nrow(due)), function(i) score_row(due[i], prices, cost_per_mwh)))
  if (nrow(new) == 0) return(0L)
  new[, scored_at := utc_text(now)]
  data.table::setcolorder(new, score_columns())
  # a score is written once so a price corrected later does not move it
  data.table::fwrite(new, path, append = file.exists(path))
  # read it back so a bad write shows up today
  read_scores(log, path)
  nrow(new)
}

# fresh prices for only the months that have rows waiting
fetch_scoring_prices <- function(cfg, days, now, live_dir = "data/live", download = download_live_months) {
  months <- unique(do.call(c, lapply(as.list(days), function(day) live_months(day, day, cfg$ledger$first_month, now))))
  # always asks again since nyiso may have posted a missing day late
  files <- function(feed) download(feed, months, live_dir, refresh = TRUE)
  data.table::rbindlist(Map(read_price_month, files("dam"), files("rt"), MoreArgs = list(zones = cfg$data$zones)))
}

# safe to call at any hour and as often as you like
run_scoring <- function(cfg, ledger_path, clock = Sys.time, fetch = fetch_scoring_prices) {
  now <- clock()
  deadline_hour <- cfg$timing$bid_deadline_hour
  log <- read_ledger(ledger_path, deadline_hour)
  due <- due_rows(log, read_scores(log, ledger_scores_path(ledger_path)), now)
  # nothing to score means nothing to download
  if (nrow(due) == 0) return(0L)
  prices <- fetch(cfg, sort(unique(as.Date(due$delivery_date))), now)
  append_scores(prices, ledger_path, cfg$execution$cost_per_mwh, now, deadline_hour)
}

score_summary <- function(log, scores) {
  sprintf("%d rows scored, %d pending", nrow(scores), nrow(log) - nrow(scores))
}

# both files checked and read together for the tear sheet
read_scored_ledger <- function(path, deadline_hour = 5L) {
  log <- read_ledger(path, deadline_hour)
  list(log = log, scores = read_scores(log, ledger_scores_path(path)))
}
