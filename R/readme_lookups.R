# single numbers looked up in the results files for the readme sentences
summary_value <- function(r, name, column) r$summary[strategy == name][[column]]

strategy_days <- function(r, name) r$daily[strategy == name]

best_days <- function(r, name) strategy_days(r, name)[order(-pnl)]

# result without the best or worst days
dropped_value <- function(r, name, side, count, column = "net_pnl") {
  r$concentration[strategy == name & dropped == side & days_each_side == count][[column]]
}

# tests for a day that go into net_on and even_on
storm_day <- function() as.Date("2022-12-24")

on_storm <- function(day) day == storm_day()

in_december_2022 <- function(day) format(day, "%Y-%m") == "2022-12"

in_2022 <- function(day) data.table::year(day) == 2022

after_2022 <- function(day) data.table::year(day) > 2022

# profit of the days that pass a test
net_on <- function(r, name, test) strategy_days(r, name)[test(delivery_date), sum(pnl)]

monthly_net <- function(r, name) {
  strategy_days(r, name)[, .(net = sum(pnl)), by = .(month = format(delivery_date, "%Y-%m"))]
}

# what every mwh paid
charged_cost <- function(r) summary_value(r, "random", "break_even_cost") - summary_value(r, "random", "net_per_mwh")

# cost is on every mwh so adding it back gives the break-even of any set of days
even_on <- function(r, name, test) {
  charged <- charged_cost(r)
  strategy_days(r, name)[test(delivery_date), charged + sum(pnl) / sum(mwh)]
}

# both ends of an interval as text and moved by the same amount
interval_text <- function(r, name, column, show, shift = 0) {
  ends <- vapply(paste0(column, c("_low", "_high")), function(end) summary_value(r, name, end), numeric(1))
  paste(show(shift + ends), collapse = " to ")
}

# part of a column total that sits in some of the rows
share_of <- function(table, rows, column) sum(table[rows][[column]]) / sum(table[[column]])

# newest row of every setup in the log
newest_setups <- function(r) unique(r$log, by = "config_hash", fromLast = TRUE)

# every signal has to have the same number of each kind
tries_per_signal <- function(setups, rows) {
  count <- unique(setups[rows, .N, by = signal]$N)
  if (length(count) != 1) stop("signals were not tried the same number of times")
  count
}

# share of splits the winner missed for each number of 2022 blocks in the half that picked it
miss_rates <- function(r) r$overfit_winners[, .(rate = sum(missed) / sum(splits)), keyby = blocks_2022]
