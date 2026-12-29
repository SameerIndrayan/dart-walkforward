build_signal_table <- function(prices, lookback_days, min_days, deadline_hour, sql_path = "sql/lagged_dart.sql") {
  days <- unique(prices$delivery_date)
  # work the times out once per day then join since date parsing is slow
  clock <- data.table::data.table(
    delivery_date = days,
    bid_deadline = bid_deadline(days, deadline_hour),
    available_at = realtime_available_at(days)
  )
  timed <- merge(prices, clock, by = "delivery_date")

  # keep duckdb out of the home folder
  con <- DBI::dbConnect(duckdb::duckdb(shared_home = FALSE))
  on.exit(DBI::dbDisconnect(con, shutdown = TRUE), add = TRUE)
  DBI::dbWriteTable(con, "prices", timed)

  sql <- paste(readLines(sql_path), collapse = "\n")
  # as.integer means only whole numbers can land in the query
  sql <- gsub("{lookback_days}", as.integer(lookback_days), sql, fixed = TRUE)
  sql <- gsub("{min_days}", as.integer(min_days), sql, fixed = TRUE)
  data.table::as.data.table(DBI::dbGetQuery(con, sql))
}
