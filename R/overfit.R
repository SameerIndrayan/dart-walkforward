# how lopsided the daily profits are and how heavy their tails are
pnl_shape <- function(pnl) {
  gap <- pnl - mean(pnl)
  # plain averages over the days so a normal curve has kurtosis 3 and not 0
  m2 <- mean(gap^2)
  # a flat line has no shape
  if (length(pnl) < 2 || m2 == 0) return(list(skew = NA_real_, kurtosis = NA_real_))
  list(skew = mean(gap^3) / m2^1.5, kurtosis = mean(gap^4) / m2^2)
}

# chance that the true sharpe is above the benchmark with both sharpes per day and not per year
probabilistic_sharpe <- function(sharpe, benchmark, days, skew, kurtosis) {
  # big losses and fat tails make a measured sharpe less certain
  noise <- 1 - skew * sharpe + (kurtosis - 1) / 4 * sharpe^2
  stats::pnorm((sharpe - benchmark) * sqrt(days - 1) / sqrt(noise))
}

# best sharpe to expect from this many tries when none of them has any skill
lucky_sharpe <- function(trials, spread) {
  # one try is not a pick so luck gets no head start
  if (trials < 2) return(0)
  # euler mascheroni constant
  g <- -digamma(1)
  spread * ((1 - g) * stats::qnorm(1 - 1 / trials) + g * stats::qnorm(1 - 1 / (trials * exp(1))))
}

# logged setups that were scored on these test days with one row each
study_trials <- function(log, first_day, last_day) {
  # another date range is another study and its sharpes do not compare
  rows <- log[test_start == as.character(first_day) & test_end == as.character(last_day)]
  if (nrow(rows) == 0) stop("no logged trials for the test days ", first_day, " to ", last_day)
  # a fixed result is logged under the old hash so keep the newest
  unique(rows, by = "config_hash", fromLast = TRUE)
}

deflate_strategies <- function(daily, log, baselines = c("always_sell", "random")) {
  trials <- study_trials(log, min(daily$delivery_date), max(daily$delivery_date))
  tried <- count_trials(trials)
  # the log is per year and the formulas are per day
  spread <- if (tried > 1) stats::sd(trials$test_sharpe / sqrt(days_per_year), na.rm = TRUE) else 0
  bar <- lucky_sharpe(tried, spread)
  daily[, {
    shape <- pnl_shape(pnl)
    sharpe <- annualised_sharpe(pnl) / sqrt(days_per_year)
    chance <- function(benchmark) probabilistic_sharpe(sharpe, benchmark, .N, shape$skew, shape$kurtosis)
    # baselines were not picked from the tries so there is nothing to correct
    picked <- !strategy %in% baselines
    data.table::data.table(
      skew = shape$skew, kurtosis = shape$kurtosis, prob_sharpe = chance(0),
      trials = if (picked) tried else NA_integer_,
      lucky_sharpe = if (picked) bar * sqrt(days_per_year) else NA_real_,
      deflated_sharpe = if (picked) chance(bar) else NA_real_
    )
  }, by = strategy]
}
