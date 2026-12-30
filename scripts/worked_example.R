# usage: Rscript scripts/worked_example.R (prints the tables of docs/WORKED_EXAMPLE.md)
suppressPackageStartupMessages(library(data.table))
for (f in list.files("R", full.names = TRUE)) source(f)

cfg <- read_config("config-extract.yml")
cost <- cfg$execution$fee_per_mwh + cfg$execution$slippage_per_mwh
# windows this short are only for doing the sums on paper
lookback <- 3
train_days <- 5
test_days <- 3

prices <- read_extract(cfg$data$extract)[zone == "WEST" & hour_local == 8 & delivery_date <= as.Date("2024-03-14")]
signals <- build_signal_table(
  prices, list(lookback_days = lookback, min_days = lookback), cfg$timing$bid_deadline_hour, "sql/lagged_dart.sql"
)
# the first three signals would have less than three known days behind them
folds <- make_folds("2024-03-05", "2024-03-14", train_days, test_days, cfg$walkforward$embargo_days)
run <- run_walkforward(signals, folds, cfg$walkforward$thresholds, cfg$execution$position_mw, cost)
train <- fold_rows(signals, folds[1])$train

day_label <- function(day) paste(as.integer(format(day, "%d")), "March")
# four decimals since the cost has four
dollars <- function(x) plain(x, 4)
side <- function(position) c("buy", "none", "sell")[sign(position) + 2]
band <- function(threshold) ifelse(is.finite(threshold), paste0("$", threshold), "never trade")

print_table <- function(name, table) {
  cat("\n<!-- table: ", name, " -->\n", sep = "")
  cat("| ", paste(names(table), collapse = " | "), " |\n", sep = "")
  cat("|", strrep("---|", ncol(table)), "\n", sep = "")
  cat(paste0("| ", do.call(paste, c(as.list(table), sep = " | ")), " |"), sep = "\n")
}

print_table("signals", signals[, .(
  `Delivery day` = day_label(delivery_date),
  `Day-ahead` = plain(dam),
  `Real-time` = plain(rt),
  DART = plain(dam - rt),
  Signal = ifelse(is.na(signal), "none", plain(signal))
)])

# one training day per row and one threshold per column
profits <- lapply(setNames(nm = cfg$walkforward$thresholds), function(th) {
  daily_pnl(train, signal_to_position(train$signal, th, cfg$execution$position_mw), cost)$pnl
})
names(profits) <- band(cfg$walkforward$thresholds)
print_table("training", rbind(
  data.table(`Delivery day` = day_label(train$delivery_date), as.data.table(lapply(profits, dollars))),
  data.table(`Delivery day` = "Sharpe ratio", as.data.table(lapply(run$trials$train_sharpe, plain))),
  use.names = FALSE
))

test <- run$positions[, .(delivery_date, signal, position_mw, dart = dam - rt)]
test[, gross := position_mw * dart]
test[, net := daily_pnl(run$positions, run$positions$position_mw, cost)$pnl]
print_table("test", test[, .(
  `Delivery day` = day_label(delivery_date),
  Signal = plain(signal),
  Trade = side(position_mw),
  DART = plain(dart),
  `Before cost` = plain(gross),
  `After cost` = dollars(net),
  `Running total` = dollars(cumsum(net))
)])

risk <- risk_summary(daily_pnl(run$positions, run$positions$position_mw, cost))
print_table("result", data.table(
  Measure = c("Threshold picked", "Net profit", "MWh traded", "Net profit per MWh", "Max drawdown", "Worst day", "Hit rate"),
  Value = c(
    band(run$positions$threshold[1]), dollars(risk$net_pnl), plain(risk$mwh, 0), dollars(risk$net_per_mwh),
    dollars(risk$max_drawdown), dollars(risk$worst_day), percent(risk$hit_rate)
  )
))
