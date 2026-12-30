# usage: Rscript scripts/run_holdout.R [rehearse]
library(data.table)
for (f in list.files("R", full.names = TRUE)) source(f)

given <- commandArgs(TRUE)
if (!identical(given, character()) && !identical(given, "rehearse")) stop("the only option is rehearse")
rehearse <- length(given) == 1
cfg <- read_config("config.yml")
# a rehearsal is the same code on 2024 where the right answer is known
first_day <- as.Date(if (rehearse) "2024-01-01" else cfg$data$holdout_start)
last_day <- as.Date(if (rehearse) "2024-12-31" else cfg$holdout$last_day)
input <- fetch_holdout(cfg, first_day, last_day, "data/holdout_unlock.csv")
run <- run_frozen(input$prices, input$forecasts, cfg, holdout_folds(cfg, first_day, last_day))
same <- check_against_research(run$positions, fread("results/daily.csv")[, delivery_date := as.Date(delivery_date)], cfg$execution$cost_per_mwh)
cat(same, "strategy days are the same as in the research run\n")

gaps <- realtime_gaps(input$prices)
cat("days without every real time price:", if (length(gaps) > 0) format(gaps) else "none", "\n")
scored <- score_frozen(run$positions, cfg, first_day, last_day)
print(scored$summary[, .(strategy, days_traded, mwh, net_pnl, net_per_mwh, sharpe, sharpe_low, sharpe_high)])
cat("verdict on", cfg$holdout$primary, "-", holdout_verdict(scored$summary, cfg$holdout$primary), "\n")

# a rehearsal leaves nothing behind
if (!rehearse) {
  # four decimals is exact since prices have two and the cost has four
  write_once(copy(scored$daily)[, pnl := round(pnl, 4)], "results/holdout_daily.csv")
  write_once(scored$summary, "results/holdout_summary.csv")
  write_once(run$trials, "results/holdout_trials.csv")
  # only the new files since the older ones are in checksums.csv
  write_once(file_checksums(grep("^data/holdout/", input$files, value = TRUE)), "data/checksums_holdout.csv")
}
