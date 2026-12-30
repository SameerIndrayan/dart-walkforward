read_config <- function(path) {
  cfg <- yaml::read_yaml(path)
  last <- as.Date(cfg$data$last_month)
  # refuse to run if someone nudges the range into the holdout
  if (last >= as.Date(cfg$data$holdout_start)) stop("config reaches into the holdout period")
  if (!cfg$data$source %in% c("raw", "extract")) stop("data source must be raw or extract")
  # yaml hands back a list when whole numbers and inf are mixed
  cfg$walkforward$thresholds <- as.numeric(unlist(cfg$walkforward$thresholds))
  quantiles <- as.numeric(unlist(cfg$volatility_filter$cutoff_quantiles))
  # no filter has to be a choice or the filter could never lose in training
  if (!1 %in% quantiles) stop("cutoff_quantiles must include 1 which means no filter")
  if (any(quantiles <= 0 | quantiles > 1) || anyDuplicated(quantiles)) stop("cutoff_quantiles must be different shares above 0 and up to 1")
  cfg$volatility_filter$cutoff_quantiles <- quantiles
  boot <- cfg$bootstrap
  if (boot$block_days < 1 || boot$resamples < 1) stop("bootstrap needs at least one day per block and one resample")
  if (boot$level <= 0 || boot$level >= 1) stop("bootstrap level must be between 0 and 1")
  blocks <- cfg$overfit$blocks
  # half of them have to be a whole number of blocks
  if (is.null(blocks) || blocks < 2 || blocks %% 2 != 0) stop("overfit blocks must be an even number of at least 2")
  sweep <- cfg$cost_sweep
  if (is.null(sweep$max_per_mwh) || is.null(sweep$step_per_mwh)) stop("cost_sweep needs max_per_mwh and step_per_mwh")
  if (sweep$step_per_mwh <= 0 || sweep$step_per_mwh > sweep$max_per_mwh) stop("cost_sweep step must be above 0 and no more than the max")
  held <- cfg$holdout
  # the sample config has no holdout to open
  if (!is.null(held)) {
    if (as.Date(held$last_day) < as.Date(cfg$data$holdout_start)) stop("holdout last_day is before the holdout starts")
    if (!isTRUE(held$primary %in% names(cfg$signals))) stop("holdout primary must be one of the signals")
  }
  live <- cfg$ledger$first_month
  # the holdout is one whole year and the ledger has to start after it
  if (!is.null(live) && as.Date(live) < seq(as.Date(cfg$data$holdout_start), by = "year", length.out = 2)[2]) {
    stop("ledger reaches into the holdout period")
  }
  cfg$execution$cost_per_mwh <- cfg$execution$fee_per_mwh + cfg$execution$slippage_per_mwh
  cfg
}
