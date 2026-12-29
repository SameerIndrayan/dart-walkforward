build_signal_table <- function(prices, lookback_days, min_days, deadline_hour, sql_path = "sql/lagged_dart.sql") {
  days <- unique(prices$delivery_date)
  # work the times out once per day then join since date parsing is slow
  clock <- data.table::data.table(
    delivery_date = days,
    bid_deadline = bid_deadline(days, deadline_hour),
    available_at = realtime_available_at(days)
  )
  timed <- merge(prices, clock, by = "delivery_date")

  sql <- paste(readLines(sql_path), collapse = "\n")
  # as.integer means only whole numbers can land in the query
  sql <- gsub("{lookback_days}", as.integer(lookback_days), sql, fixed = TRUE)
  sql <- gsub("{min_days}", as.integer(min_days), sql, fixed = TRUE)
  query_tables(list(prices = timed), sql)
}

# newest forecast version each bid could have seen
join_bid_forecasts <- function(bids, forecasts, deadline_hour, sql_path = "sql/bid_forecast.sql") {
  days <- unique(bids$delivery_date)
  clock <- data.table::data.table(delivery_date = days, bid_deadline = bid_deadline(days, deadline_hour))
  timed <- merge(bids, clock, by = "delivery_date")
  out <- query_tables(list(bids = timed, forecasts = forecasts), paste(readLines(sql_path), collapse = "\n"))
  # duckdb hands times back in utc so label them new york again
  for (col in c("bid_deadline", "saved_at")) data.table::setattr(out[[col]], "tzone", market_tz)
  out[]
}

query_tables <- function(tables, sql) {
  # keep duckdb out of the home folder
  con <- DBI::dbConnect(duckdb::duckdb(shared_home = FALSE))
  on.exit(DBI::dbDisconnect(con, shutdown = TRUE), add = TRUE)
  for (name in names(tables)) DBI::dbWriteTable(con, name, tables[[name]])
  data.table::as.data.table(DBI::dbGetQuery(con, sql))
}
