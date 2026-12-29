# usage: Rscript scripts/make_extract.R (needs data/raw from fetch_data.R)
library(data.table)
source("R/ingest.R")
source("R/prices.R")
source("R/hours.R")
source("R/forecasts.R")

zones <- c("N.Y.C.", "WEST")

cut <- function(month, first, last) {
  dam <- file.path("data/raw", feed_file_name("dam", month))
  rt <- file.path("data/raw", feed_file_name("rt", month))
  prices <- read_price_month(dam, rt, zones)[delivery_date >= as.Date(first) & delivery_date <= as.Date(last)]
  fwrite(prices, file.path("data/extract", paste0("prices_", first, "_", last, ".csv")))
}

# spring forward is march 10
cut("2024-03-01", "2024-03-01", "2024-03-31")
# fall back is november 3
cut("2024-11-01", "2024-11-01", "2024-11-04")

# first and last are the days the files are named for and each one runs six days
cut_forecasts <- function(month, first, last) {
  zip_path <- file.path("data/raw", feed_file_name("forecast", month))
  rows <- read_forecast_zip(zip_path, zones)[first_day >= as.Date(first) & first_day <= as.Date(last)]
  fwrite(rows, file.path("data/extract", paste0("forecasts_", first, "_", last, ".csv")))
}

# the whole month so a bid and the one a week before it both have a forecast
cut_forecasts("2024-03-01", "2024-03-01", "2024-03-31")
# versions made before and after the clock change
cut_forecasts("2024-11-01", "2024-11-01", "2024-11-04")
