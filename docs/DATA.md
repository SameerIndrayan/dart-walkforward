# Data

All data comes from NYISO's public file server. There is no key or sign-in. Files were retrieved on 2026-12-29.

| Feed | Used for | Example file |
|---|---|---|
| Day-ahead zonal prices | price you sell or buy at | https://mis.nyiso.com/public/csv/damlbmp/20240101damlbmp_zone_csv.zip |
| Time-weighted hourly real-time zonal prices | price you settle at | https://mis.nyiso.com/public/csv/rtlbmp/20240101rtlbmp_zone_csv.zip |
| ISO load forecast | newest one in time is joined to each bid and used by the load forecast signal and ridge | https://mis.nyiso.com/public/csv/isolf/20240101isolf_csv.zip |

`Rscript scripts/fetch_data.R` downloads January 2021 to December 2024 into `data/raw/` (144 files). That folder is not
committed. `data/checksums.csv` has the size and SHA-256 of every file I used, so you can tell if NYISO has changed one.

The 2025 holdout uses 36 more files from the same feeds. `scripts/run_holdout.R` downloaded them into `data/holdout/` on 30 December 2026, after the unlock. That folder is not
committed either, and `data/checksums_holdout.csv` has their sizes and SHA-256. No real-time price is missing in them. The load forecast files of 6 February and 8 May 2025 cover five
days and not six.

## Terms

NYISO does not publish an open licence for these files. Its [legal notice](https://www.nyiso.com/legal-notice) says the
site gives no licence to its content, and it has no section about reusing market data. So the raw files are not in this
repo.

What is committed is a small cut in `data/extract/`, so that tests run offline: day-ahead and real-time prices for two
zones (N.Y.C. and WEST) over 35 days, and 35 daily load forecasts for the same zones. Those are real NYISO numbers,
reshaped into tables by `scripts/make_extract.R`. If you want to use the data for anything else, get it from NYISO and check their terms.

- `prices_2024-03-01_2024-03-31.csv` includes 10 March, which has 23 hours
- `prices_2024-11-01_2024-11-04.csv` includes 3 November, which has 25 hours
- `forecasts_2024-03-01_2024-03-31.csv` has 31 forecast files, one per day. Six of them cover 10 March
- `forecasts_2024-11-01_2024-11-04.csv` has four forecast files. Three of them cover 3 November

Some tests use made-up prices and forecasts with easy arithmetic. They are built inside the test files and never appear in results.

## Files for the forward ledger

`scripts/write_ledger.R` downloads the same three feeds into `data/live/`, which is not committed. It takes only the months one night needs, about
eight, and refuses any month before `first_month` in the `ledger` section of the config (January 2026). A month is downloaded again until the
saved copy is from at least two days after the month ended. I read these on 30 December 2026:

- The monthly real-time file already has the current day in it, half finished. Those rows are dropped before the quality check.
- The real-time file of a full day was saved at 23:57 on most days, so yesterday is usually complete at midnight. If not, the script stops and can be run again.
- The July 2026 real-time zip has 12 of 31 days. 1 to 18 July and 20 July are missing, and the separate daily file I tried (5 July) is gone from the
  server. The config lists those 19 days under `no_realtime`. They are left blank and never filled in. Any other gap stops the run.

`scripts/score_ledger.R` downloads the day-ahead and real-time months of the rows that are waiting, again on every try. A day that is not complete yet is not an error there. Its rows
stay pending. The scores file has profits only and no NYISO prices.

## Load forecast files

NYISO makes a new forecast every day. Each file covers six days, starting with the day in its name, so an hour is
forecast up to six times. The parsed table has one row per zone, hour and version:

| Column | Meaning |
|---|---|
| `first_day` | the day in the file name, which identifies the version |
| `saved_at` | when the file was saved, from the zip. Stored in UTC in the extract |
| `delivery_date`, `hour_local`, `occurrence` | the hour being forecast. `occurrence` is 2 for the second 1 a.m. in November |
| `zone` | price zone name. The forecast says `Hud Vl` where prices say `HUD VL` |
| `load_mw` | forecast load in megawatts |

- The zip stores New York clock time with no time zone written down. I read it as New York time because the saves stay
  between about 7 and 9 a.m. in summer and winter.
- R's `unzip` drops the seconds, so `saved_at` is rounded up to the next minute. A forecast is never treated as known
  too early.
- NYISO gives both 1 a.m. hours in November the same forecast in every file from 2021 to 2024.
- The last files of December 2024 reach into January 2025. The research run drops those days, because they belong to the holdout.

The 48 monthly zips hold 1,461 versions and 2,314,224 rows for the 11 zones. All of them pass the quality checks. After
dropping the holdout days 2,310,264 rows are left.

## When each number becomes known

| Item | Known at | Source |
|---|---|---|
| Bid deadline for day D | 05:00 on D-1 | NYISO Market Services Tariff 4.2.1.1 |
| ISO load forecast used for day D | about 08:00 on D-1 | NYISO Market Services Tariff 4.2.2 |
| Real-time prices for day D | treated as known at midnight after D | conservative choice in this repo |

The tariff text I read is [MST 4.2](https://www.nyiso.com/documents/20142/40559142/MST%204.2.pdf).

The load forecast is a trap. The file named for day D looks like the right one, but it comes out after bids for day D are
due. `Rscript scripts/check_forecast_timing.R` reads the save time stored in each zip:

- 0 of 1,461 same-day files were saved before the deadline. The median was 2.5 hours late.
- 1,451 of 1,461 previous-day files were saved in time for the next day's bid. The other ten were saved late or saved
  again later. Five of those missed by less than a minute. An earlier version of this page said 1,456 because the
  dropped seconds made those five look on time.

So `sql/bid_forecast.sql` picks the newest file saved before the deadline, day by day. For the 1,461 delivery days from
2021 to 2024:

| Forecast used | Delivery days |
|---|---|
| file named for the day before | 1,450 |
| file named for two days before, because the newer one was late | 10 |
| none, because the first file in the data came out after the deadline (1 January 2021) | 1 |

The choice matters. The same-day file has a different load in 372,064 of the 385,440 zone-hours that have a forecast.

## Costs

The $0.1333 per cleared MWh fee is the 2024 Rate Schedule 1 charge for virtual trades, from
[NYISO's 2024 posting](https://www.nyiso.com/documents/20142/39240890/2024-Sched-One-Posting-non-Physical-for-posting.pdf/e0e5b9a6-04b4-e0c3-bb08-ebf489192f83).
The $0.25 slippage is an assumption and has no source.
