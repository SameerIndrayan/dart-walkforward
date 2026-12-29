# day numbers for one resample made of runs of neighbouring days
block_days_picked <- function(starts, block_days, days) {
  # each column is one block
  picked <- outer(seq_len(block_days), starts - 1L, `+`)
  # past the last day wrap round to the first so every day is equally likely
  picked <- (as.vector(picked) - 1L) %% days + 1L
  # the last block gets cut so the length stays the same
  picked[seq_len(days)]
}

# one column per resample
draw_block_days <- function(days, block_days, resamples, seed) {
  if (block_days > days) stop("a block of ", block_days, " days does not fit in ", days, " test days")
  days <- as.integer(days)
  set.seed(seed)
  blocks <- ceiling(days / block_days)
  vapply(
    seq_len(resamples),
    function(i) block_days_picked(sample.int(days, blocks, replace = TRUE), block_days, days),
    integer(days)
  )
}

# one row per day and one column per strategy
strategy_matrix <- function(daily, column) {
  runs <- split(daily, by = "strategy")
  for (run in runs) {
    # the same row has to be the same day everywhere or the differences mean nothing
    if (!identical(run$delivery_date, runs[[1]]$delivery_date)) stop("strategies do not cover the same days: ", run$strategy[1])
  }
  # blocks are only neighbours if no day is missing
  if (any(diff(as.integer(runs[[1]]$delivery_date)) != 1)) stop("test days are not consecutive")
  do.call(cbind, lapply(runs, `[[`, column))
}

# lowest and highest value once the tails are cut off
percentile_interval <- function(values, level) {
  # dropping resamples with no answer would quietly pick the ones that have one
  if (anyNA(values)) return(c(NA_real_, NA_real_))
  tail <- (1 - level) / 2
  stats::quantile(values, c(tail, 1 - tail), names = FALSE)
}

bootstrap_intervals <- function(daily, settings, baselines = c("always_sell", "random")) {
  pnl <- strategy_matrix(daily, "pnl")
  mwh <- strategy_matrix(daily, "mwh")
  score <- list(
    sharpe = function(days) apply(pnl[days, , drop = FALSE], 2, annualised_sharpe),
    net_per_mwh = function(days) {
      vapply(colnames(pnl), function(name) net_per_mwh(pnl[days, name], mwh[days, name]), numeric(1))
    }
  )
  # every strategy gets the same days so a storm hits both sides of a difference
  picked <- draw_block_days(nrow(pnl), settings$block_days, settings$resamples, settings$seed)
  out <- data.table::data.table(strategy = colnames(pnl))
  for (metric in names(score)) {
    actual <- score[[metric]](seq_len(nrow(pnl)))
    # strategies down and resamples across
    draws <- apply(picked, 2, score[[metric]])
    dim(draws) <- c(ncol(pnl), ncol(picked))
    limits <- apply(draws, 1, percentile_interval, level = settings$level)
    out[, paste0(metric, c("_low", "_high")) := list(limits[1, ], limits[2, ])]
    for (baseline in baselines) {
      b <- match(baseline, colnames(pnl))
      # take the baseline away inside each resample and only then cut the tails
      gaps <- sweep(draws, 2, draws[b, ])
      limits <- apply(gaps, 1, percentile_interval, level = settings$level)
      name <- paste0(metric, "_minus_", baseline)
      out[, paste0(name, c("", "_low", "_high")) := list(actual - actual[b], limits[1, ], limits[2, ])]
    }
  }
  out[]
}
