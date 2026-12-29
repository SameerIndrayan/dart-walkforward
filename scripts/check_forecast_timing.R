# usage: Rscript scripts/check_forecast_timing.R (needs data/raw from fetch_data.R)
library(data.table)
source("R/hours.R")

zips <- list.files("data/raw", pattern = "isolf_csv.zip$", full.names = TRUE)
if (length(zips) == 0) stop("no forecast files in data/raw")
members <- rbindlist(lapply(zips, function(z) as.data.table(utils::unzip(z, list = TRUE))))
# the file name carries the first day the forecast covers
members[, delivery_date := as.Date(substr(Name, 1, 8), format = "%Y%m%d")]
# the time inside the zip is the only publish time nyiso leaves us
members[, saved_at := as.POSIXct(format(Date), tz = market_tz)]
members[, deadline := bid_deadline(delivery_date)]
cat("forecast files:", nrow(members), "\n")
cat("same day file saved before the bid deadline:", members[saved_at <= deadline, .N], "\n")
# the file named for d minus 1 also covers day d
members[, next_deadline := bid_deadline(delivery_date + 1L)]
cat("previous day file saved by the bid deadline:", members[saved_at <= next_deadline, .N], "\n")
cat("median hours after the deadline for the same day file:", members[, round(median(as.numeric(difftime(saved_at, deadline, units = "hours"))), 2)], "\n")
