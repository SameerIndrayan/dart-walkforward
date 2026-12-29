read_config <- function(path) {
  cfg <- yaml::read_yaml(path)
  last <- as.Date(cfg$data$last_month)
  # refuse to run if someone nudges the range into the holdout
  if (last >= as.Date(cfg$data$holdout_start)) stop("config reaches into the holdout period")
  if (!cfg$data$source %in% c("raw", "extract")) stop("data source must be raw or extract")
  # yaml hands back a list when whole numbers and inf are mixed
  cfg$walkforward$thresholds <- as.numeric(unlist(cfg$walkforward$thresholds))
  cfg$execution$cost_per_mwh <- cfg$execution$fee_per_mwh + cfg$execution$slippage_per_mwh
  cfg
}
