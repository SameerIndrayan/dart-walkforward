# the columns that say what was tried and the hash covers all of them
trial_identity <- function() c("signal", "threshold", "cutoff", "settings", "train_start", "test_start", "test_end")

trial_results <- function() {
  c("folds", "train_sharpe", "test_days", "test_mwh", "test_net_pnl", "test_net_per_mwh", "test_sharpe")
}

# one readable line per setup that does not depend on the order in the yaml
settings_text <- function(settings) {
  settings <- settings[order(names(settings), method = "radix")]
  values <- vapply(settings, function(x) {
    x <- sort(unlist(x), method = "radix")
    # 28 and 28L have to print the same or they would count as two trials
    if (is.numeric(x)) x <- number_text(x)
    paste(x, collapse = "|")
  }, character(1))
  paste0(names(settings), "=", values, collapse = "; ")
}

number_text <- function(x) sprintf("%.15g", as.numeric(x))

hash_trials <- function(trials) {
  columns <- lapply(trial_identity(), function(name) as.character(trials[[name]]))
  lines <- do.call(paste, c(columns, sep = "\n"))
  vapply(lines, function(line) tools::md5sum(bytes = charToRaw(line)), character(1), USE.NAMES = FALSE)
}

# every setup one signal is run with and nothing about how it did
list_trials <- function(spec, folds, zones, timing, walkforward, volatility_filter, execution) {
  shared <- c(
    spec$settings,
    list(zones = zones),
    timing["bid_deadline_hour"],
    walkforward[c("train_days", "test_days", "embargo_days")],
    # only the total cost reaches the profit
    execution[c("position_mw", "cost_per_mwh")]
  )
  # a picked threshold also depends on what it could pick from
  picking <- c(shared, list(threshold_choices = walkforward$thresholds))
  filtering <- c(picking, list(
    filter_lookback_days = volatility_filter$lookback_days,
    filter_min_days = volatility_filter$min_days
  ))
  # a picked cutoff depends on its own list too
  choosing <- c(filtering, list(cutoff_choices = volatility_filter$cutoff_quantiles))
  # keeping everything is the unfiltered run again so it is not a new trial
  quantiles <- setdiff(volatility_filter$cutoff_quantiles, 1)
  rows <- rbind(
    data.table::data.table(threshold = number_text(walkforward$thresholds), cutoff = "none", settings = settings_text(shared)),
    data.table::data.table(threshold = "picked", cutoff = "none", settings = settings_text(picking)),
    data.table::data.table(threshold = "picked", cutoff = number_text(quantiles), settings = settings_text(filtering)),
    data.table::data.table(threshold = "picked", cutoff = "picked", settings = settings_text(choosing))
  )
  rows[, `:=`(
    signal = spec$name,
    train_start = min(folds$train_start), test_start = min(folds$test_start), test_end = max(folds$test_end)
  )]
  rows[, config_hash := hash_trials(rows)]
  data.table::setcolorder(rows, c("config_hash", trial_identity()))
  rows[]
}

# positions on the test days if one choice had been used the whole way through
trial_positions <- function(band, share, run, filtered, position_mw) {
  if (share == "picked") return(filtered$positions$position_mw)
  if (band != "picked") return(signal_to_position(run$positions$signal, as.numeric(band), position_mw))
  if (share == "none") return(run$positions$position_mw)
  # the share is fixed but its dollar cutoff was worked out again on each training window
  limits <- filtered$trials[number_text(cutoff_quantile) == share]
  limit <- limits$cutoff[match(filtered$positions$fold, limits$fold)]
  position <- run$positions$position_mw
  # same rule as stand_aside with one limit per row
  blocked <- is.finite(limit) & (is.na(filtered$positions$volatility) | filtered$positions$volatility > limit)
  position[blocked] <- 0
  position
}

# the training sharpe of the same choice in every fold
trial_training <- function(band, share, run, filtered) {
  if (share == "picked") return(filtered$trials[chosen == TRUE, train_sharpe])
  if (share != "none") return(filtered$trials[number_text(cutoff_quantile) == share, train_sharpe])
  if (band == "picked") return(run$trials[chosen == TRUE, train_sharpe])
  run$trials[number_text(threshold) == band, train_sharpe]
}

score_trials <- function(trials, run, filtered, position_mw, cost_per_mwh) {
  results <- lapply(seq_len(nrow(trials)), function(i) {
    threshold <- trials$threshold[i]
    cutoff <- trials$cutoff[i]
    training <- trial_training(threshold, cutoff, run, filtered)
    training <- training[!is.na(training)]
    # all runs share these rows in this order
    daily <- daily_pnl(run$positions, trial_positions(threshold, cutoff, run, filtered, position_mw), cost_per_mwh)
    risk <- risk_summary(daily)
    data.table::data.table(
      folds = data.table::uniqueN(run$positions$fold),
      # plain average over the training windows
      train_sharpe = if (length(training) > 0) mean(training) else NA_real_,
      test_days = risk$days, test_mwh = risk$mwh, test_net_pnl = risk$net_pnl,
      test_net_per_mwh = risk$net_per_mwh, test_sharpe = risk$sharpe
    )
  })
  cbind(trials, data.table::rbindlist(results))
}

read_trial_log <- function(path) {
  numbers <- trial_results()
  columns <- c("logged_on", "config_hash", trial_identity(), numbers)
  header <- names(data.table::fread(path, nrows = 0))
  # appending under other headings would scramble the file
  if (!identical(header, columns)) stop("trial log has different columns: ", path)
  # types are fixed since a hash like 12e45 would be read as a number
  types <- stats::setNames(ifelse(columns %in% numbers, "numeric", "character"), columns)
  data.table::fread(path, colClasses = types, na.strings = "")
}

# same setup and same results up to the last few digits
already_logged <- function(row, log) {
  old <- log[config_hash == row$config_hash]
  same <- lapply(trial_results(), function(name) {
    a <- old[[name]]
    b <- row[[name]]
    both_missing <- is.na(a) & is.na(b)
    # another machine may round the last digits differently
    close <- !is.na(a) & !is.na(b) & abs(a - b) <= 1e-6 * pmax(1, abs(b))
    both_missing | close
  })
  # one old row has to match on every number
  any(Reduce(`&`, same))
}

# only ever adds lines and never rewrites one
append_trials <- function(trials, path, today = Sys.Date()) {
  trials <- data.table::copy(trials)
  if (anyDuplicated(trials$config_hash)) stop("two trials in one run have the same settings")
  # a day as text so it matches what is read back
  trials[, logged_on := as.character(today)]
  trials <- trials[, c("logged_on", "config_hash", trial_identity(), trial_results()), with = FALSE]
  if (file.exists(path)) {
    log <- read_trial_log(path)
    known <- vapply(seq_len(nrow(trials)), function(i) already_logged(trials[i], log), logical(1))
    trials <- trials[!known]
  }
  if (nrow(trials) == 0) return(path)
  dir.create(dirname(path), recursive = TRUE, showWarnings = FALSE)
  data.table::fwrite(trials, path, append = file.exists(path))
  path
}

# a rerun after a bug fix adds a row under the old hash and is still one setup
count_trials <- function(log) data.table::uniqueN(log$config_hash)
