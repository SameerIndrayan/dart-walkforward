# how much dart moved around lately for each zone and hour in dollars per mwh
build_volatility <- function(prices, window, deadline_hour, sql_path = "sql/volatility.sql") {
  build_signal_table(prices, window, deadline_hour, sql_path)
}
