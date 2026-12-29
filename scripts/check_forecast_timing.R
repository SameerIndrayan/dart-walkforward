# usage: Rscript scripts/check_forecast_timing.R (needs data/raw from fetch_data.R)
library(data.table)
source("R/hours.R")
source("R/forecasts.R")

zips <- list.files("data/raw", pattern = "isolf_csv.zip$", full.names = TRUE)
if (length(zips) == 0) stop("no forecast files in data/raw")
# same save time the parser uses which is rounded up to the next minute
members <- rbindlist(lapply(zips, forecast_versions))
members[, deadline := bid_deadline(first_day)]
cat("forecast files:", nrow(members), "\n")
cat("same day file saved before the bid deadline:", members[saved_at <= deadline, .N], "\n")
# the file named for d minus 1 also covers day d
members[, next_deadline := bid_deadline(first_day + 1L)]
cat("previous day file saved by the bid deadline:", members[saved_at <= next_deadline, .N], "\n")
cat("median hours after the deadline for the same day file:", members[, round(median(as.numeric(difftime(saved_at, deadline, units = "hours"))), 2)], "\n")
