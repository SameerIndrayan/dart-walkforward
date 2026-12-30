# usage: Rscript scripts/publish_results.R (needs a finished full run)
library(data.table)
for (f in list.files("R", full.names = TRUE)) source(f)

cfg <- read_config("config.yml")
from <- "output/raw"
# another cache folder can be given as the first argument
store <- c(commandArgs(TRUE), targets::tar_config_get("store"))[1]
old <- targets::tar_outdated(store = store)
if (length(old) > 0) stop("run targets::tar_make() first since these are out of date: ", paste(old, collapse = ", "))
read_step <- function(name) targets::tar_read_raw(name, store = store)

dir.create("results", showWarnings = FALSE)
# the last two are made below from steps too big to commit
copied <- setdiff(result_files(), c("overfit_winners", "notes"))
stopifnot(file.copy(file.path(from, paste0(copied, ".csv")), "results", overwrite = TRUE))
figures <- c("equity.png", "cost_sweep.png", "exposure.png")
stopifnot(file.copy(file.path(from, figures), "docs/img", overwrite = TRUE))
stopifnot(file.copy(file.path(from, "tearsheet.html"), "docs/tearsheet.html", overwrite = TRUE))

daily <- read_step("daily")
trial_days <- read_step("trial_days")
splits <- read_step("split_table")
log <- read_trial_log("data/trial_log.csv")

days <- sort(unique(daily$delivery_date))
block <- day_blocks(length(days), cfg$overfit$blocks)
# blocks where most days are in 2022
blocks_2022 <- which(tapply(year(days) == 2022, block, mean) > 0.5)
splits[, blocks_2022 := vapply(strsplit(in_blocks, "|", fixed = TRUE), function(b) sum(as.integer(b) %in% blocks_2022), integer(1))]
splits[, signal := log$signal[match(winner, log$config_hash)]]
winners <- splits[, .(splits = .N, missed = sum(below_median)), keyby = .(blocks_2022, signal)]
write_table(winners, "results/overfit_winners.csv")

runs <- read_step("backtest")
names(runs) <- vapply(runs, function(run) run$positions$strategy[1], character(1))
load <- copy(runs$forecast_change$positions)
ridge <- runs$ridge$positions
load[, pnl := hourly_pnl(position_mw, dam, rt, cfg$execution$cost_per_mwh)]
storm <- as.Date("2022-12-24")
# only the hours it bought that day
bought <- load[delivery_date == storm & position_mw < 0]
# all zones and hours together against the same day a week before
bids <- read_step("bid_forecasts")
load_on <- function(day) bids[delivery_date == day, sum(load_mw)]
# same rows in the same order or the comparison means nothing
stopifnot(identical(load[, .(delivery_date, hour_local, occurrence, zone)], ridge[, .(delivery_date, hour_local, occurrence, zone)]))
both <- load$position_mw != 0 & ridge$position_mw != 0
known <- !is.na(ridge$signal)
gap <- ridge$dam - ridge$rt
zone_days <- dcast(load[, .(pnl = sum(pnl)), by = .(delivery_date, zone)], delivery_date ~ zone, value.var = "pnl")
zone_pairs <- cor(as.matrix(zone_days[, !"delivery_date"]))

# 2023 and 2024 on their own with the same blocks and seed
late <- bootstrap_intervals(daily[year(delivery_date) > 2022], cfg$bootstrap)[strategy == "forecast_change"]
others <- c(
  lapply(c(1, 7, 28, 56), function(n) modifyList(cfg$bootstrap, list(block_days = n))),
  list(modifyList(cfg$bootstrap, list(seed = cfg$bootstrap$seed + 1)))
)
# the lowest end of any load signal interval under other blocks and another seed
# one process each since they take a while and every one sets its own seed
other_low <- min(unlist(parallel::mclapply(others, mc.cores = 4, function(settings) {
  row <- bootstrap_intervals(daily, settings)[strategy %in% c("forecast_change", "forecast_change_filtered")]
  min(unlist(row[, .(sharpe_low, net_per_mwh_low)]))
})))

pnl <- strategy_matrix(trial_days, "pnl")
chance_of_miss <- function(pnl, blocks) mean(cscv_splits(pnl, blocks)$below_median)
idle <- colSums(abs(pnl)) == 0
pbo <- mean(splits$below_median)
# 200 made up studies of 20 skill free setups over 160 days
set.seed(20240101)
noise <- replicate(200, {
  fake <- matrix(rnorm(160 * 20), 160)
  colnames(fake) <- 1:20
  chance_of_miss(fake, 8)
})
versions <- unique(read_step("checked_forecasts")$first_day)

notes <- c(
  storm_load_change = load_on(storm) / load_on(storm - 7) - 1,
  storm_day_ahead = mean(bought$dam),
  storm_real_time = mean(bought$rt),
  december_nyc_high = load[zone == "N.Y.C." & format(delivery_date, "%Y-%m") == "2022-12", max(rt)],
  ridge_load_agree = mean(load$position_mw[both] == ridge$position_mw[both]),
  ridge_rmse = sqrt(mean((ridge$signal - gap)[known]^2)),
  zero_rmse = sqrt(mean(gap[known]^2)),
  zone_correlation = median(zone_pairs[upper.tri(zone_pairs)]),
  hour_8_without_storm = load[hour_local == 8 & delivery_date != storm, sum(pnl)],
  late_sharpe_low = late$sharpe_low,
  late_sharpe_high = late$sharpe_high,
  other_intervals_low = other_low,
  pbo_4_blocks = chance_of_miss(pnl, 4),
  pbo_8_blocks = chance_of_miss(pnl, 8),
  pbo_10_blocks = chance_of_miss(pnl, 10),
  pbo_12_blocks = chance_of_miss(pnl, 12),
  pbo_without_flat = chance_of_miss(pnl[, !idle], cfg$overfit$blocks),
  noise_this_low = mean(noise <= pbo),
  forecast_files = length(versions),
  # bids that had to use a file older than the one for the day before
  late_forecast_files = uniqueN(bids[first_day < delivery_date - 1L, delivery_date])
)
write_table(data.table(name = names(notes), value = notes), "results/notes.csv")
cat("wrote", length(result_files()), "files to results and", length(figures), "figures to docs/img and the tear sheet to docs\n")
