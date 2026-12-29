# Data

All data comes from NYISO's public file server. There is no key or sign-in. Files were retrieved on 2026-12-29.

| Feed | Used for | Example file |
|---|---|---|
| Day-ahead zonal prices | price you sell or buy at | https://mis.nyiso.com/public/csv/damlbmp/20240101damlbmp_zone_csv.zip |
| Time-weighted hourly real-time zonal prices | price you settle at | https://mis.nyiso.com/public/csv/rtlbmp/20240101rtlbmp_zone_csv.zip |
| ISO load forecast | downloaded, not used in a signal yet | https://mis.nyiso.com/public/csv/isolf/20240101isolf_csv.zip |

`Rscript scripts/fetch_data.R` downloads January 2021 to December 2024 into `data/raw/` (144 files). That folder is not
committed. `data/checksums.csv` has the size and SHA-256 of every file I used, so you can tell if NYISO has changed one.

## Terms

NYISO does not publish an open licence for these files. Its [legal notice](https://www.nyiso.com/legal-notice) says the
site gives no licence to its content, and it has no section about reusing market data. So the raw files are not in this
repo.

What is committed is a small cut in `data/extract/`, so that tests run offline: day-ahead and real-time prices for two
zones (N.Y.C. and WEST) over 35 days. Those are real NYISO prices, reshaped into one table by
`scripts/make_extract.R`. If you want to use the data for anything else, get it from NYISO and check their terms.

- `prices_2024-03-01_2024-03-31.csv` includes 10 March, which has 23 hours
- `prices_2024-11-01_2024-11-04.csv` includes 3 November, which has 25 hours

Some tests use made-up prices with easy arithmetic. They are built inside the test files and never appear in results.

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
- 1,456 of 1,461 previous-day files were saved in time for the next day's bid. The other five were saved late or saved
  again later.

A signal that uses the forecast therefore has to pick the newest file saved before the deadline, day by day.

## Costs

The $0.1333 per cleared MWh fee is the 2024 Rate Schedule 1 charge for virtual trades, from
[NYISO's 2024 posting](https://www.nyiso.com/documents/20142/39240890/2024-Sched-One-Posting-non-Physical-for-posting.pdf/e0e5b9a6-04b4-e0c3-bb08-ebf489192f83).
The $0.25 slippage is an assumption and has no source.
