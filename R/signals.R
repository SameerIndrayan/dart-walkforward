# every signal is declared here before its results are looked at
signal_registry <- function() {
  list(
    lagged_dart = list(
      label = "Lagged DART signal",
      fun = build_signal_table,
      sql = "sql/lagged_dart.sql",
      uses_forecast = FALSE,
      settings = c("lookback_days", "min_days")
    ),
    same_hour_last_week = list(
      label = "Same hour last week",
      fun = build_signal_table,
      sql = "sql/same_hour_last_week.sql",
      uses_forecast = FALSE,
      settings = "days_back"
    ),
    forecast_change = list(
      label = "Load forecast change",
      fun = build_signal_table,
      sql = "sql/forecast_change.sql",
      uses_forecast = TRUE,
      settings = "days_back"
    ),
    ridge = list(
      label = "Ridge regression",
      fun = build_ridge_features,
      sql = "sql/ridge_features.sql",
      uses_forecast = TRUE,
      settings = c("lookback_days", "min_days", "days_back", "validate_days", "seed"),
      # the only setting with several values and the validation days pick one per fold
      grid = "lambdas",
      # what the table holds instead of a finished signal
      features = ridge_features(),
      fit = fit_ridge_signal
    )
  )
}

# registry entry plus its fixed values from the config
declared_signals <- function(signals_cfg, registry = signal_registry()) {
  # a signal in only one of the two places would be skipped or untested
  odd <- c(setdiff(names(signals_cfg), names(registry)), setdiff(names(registry), names(signals_cfg)))
  if (length(odd) > 0) stop("signal must be in both the config and the registry: ", paste(odd, collapse = ", "))
  if (anyDuplicated(names(signals_cfg))) stop("signal declared twice in the config")
  # registry order so tables and charts do not depend on the yaml order
  lapply(stats::setNames(nm = names(registry)), function(name) {
    settings <- signals_cfg[[name]]
    grid <- registry[[name]]$grid
    allowed <- c(registry[[name]]$settings, grid)
    if (!setequal(names(settings), allowed)) stop(name, " needs exactly these settings: ", paste(allowed, collapse = ", "))
    # a list here would be a grid of values and that is tuning
    single <- vapply(settings[setdiff(names(settings), grid)], function(x) is.numeric(x) && length(x) == 1 && x >= 1 && x == round(x), logical(1))
    if (!all(single)) stop(name, " settings must each be one whole number of at least 1")
    for (key in grid) {
      # yaml hands back a list when whole numbers and fractions are mixed
      values <- as.numeric(unlist(settings[[key]]))
      if (length(values) < 2 || anyNA(values) || any(values <= 0) || anyDuplicated(values)) {
        stop(name, " ", key, " must be at least two different numbers above 0")
      }
      settings[[key]] <- values
    }
    # no function in here since targets hashes this to decide what reruns
    list(name = name, sql = registry[[name]]$sql, uses_forecast = registry[[name]]$uses_forecast, settings = settings)
  })
}

# prices for every signal and the load known at bid time only for the ones that declared it
signal_input <- function(spec, prices, bid_forecasts) {
  # a price signal gets the same table back so a new forecast does not rebuild it
  if (!spec$uses_forecast) return(prices)
  key <- c("delivery_date", "hour_local", "occurrence", "zone")
  out <- merge(prices, bid_forecasts[, c(key, "load_mw"), with = FALSE], by = key)
  # a missing load is fine but a missing or doubled row is not
  if (nrow(out) != nrow(prices)) stop("bid forecasts do not match the prices row for row")
  out[]
}

build_signal <- function(spec, prices, deadline_hour, sql_path = spec$sql, registry = signal_registry()) {
  out <- registry[[spec$name]]$fun(prices, spec$settings, deadline_hour, sql_path)
  # a fitted signal only has its features at this point
  value <- if (is.null(registry[[spec$name]]$fit)) "signal" else registry[[spec$name]]$features
  needed <- c("delivery_date", "hour_local", "occurrence", "zone", "dam", "rt", value)
  if (!all(needed %in% names(out))) stop(spec$name, " did not return the signal columns")
  # same columns from every signal so the later steps cannot treat one differently
  out <- out[, needed, with = FALSE]
  out[, strategy := spec$name]
  data.table::setcolorder(out, "strategy")
  out[]
}

# most signals are done by now and only a fitted one needs the folds
fit_signal <- function(spec, table, folds, registry = signal_registry()) {
  fit <- registry[[spec$name]]$fit
  if (is.null(fit)) return(list(table = table, fits = NULL))
  fit(table, folds, spec$settings)
}

# same walk forward for every signal with the name kept on the trial log
backtest_signal <- function(table, folds, thresholds, position_mw, cost_per_mwh) {
  out <- run_walkforward(table, folds, thresholds, position_mw, cost_per_mwh)
  out$trials[, strategy := table$strategy[1]]
  data.table::setcolorder(out$trials, "strategy")
  out
}

stack_runs <- function(runs, part) {
  # fill since only the filtered runs have a cutoff
  data.table::rbindlist(lapply(unname(runs), `[[`, part), fill = TRUE)
}
