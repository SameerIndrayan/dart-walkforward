# Changelog

## [Unreleased]

### Added

- Refactor the most tangled module ([#47]).
- A worked example in `docs/WORKED_EXAMPLE.md` that follows one zone and one hour over 14 real days, from the prices to the final loss, with every sum written out.
  `scripts/worked_example.R` prints its tables, and tests check the tables and the sums. ([#48])

### Fixed

- The quality check took its first and last day from the files, so a month that was cut off at either end passed. The run now stops when a price day or a forecast file is
  missing at the start or end of the months in the config. The holdout run had the same hole, and would have scored a missing last day as a day with no trades. All the
  2021 to 2025 files pass the stricter check, so no result changed. ([#46])

## [1.0.0] - 2026-12-30

First release. It has the 2021 to 2024 backtest, the 2025 holdout result and an empty forward ledger. [docs/RELEASE_v1.0.0.md](docs/RELEASE_v1.0.0.md) is the short version.

### Added

- Release notes for 1.0.0 with the results, the known limits and how to cite it. The README now starts from `git clone` and says what to expect from the sample run.
  Tests compare the numbers in the notes with `results/` and check that CI runs the same setup commands as the README. ([#42])
- The README has a CI badge for the main branch, a diagram with every file in `R/`, a list of the command behind each number, and sections on what I learned and next steps.
  Tests check the diagram, the command list and the links between files. ([#41])
- One run on the 2025 holdout, with the result in the README and on the tear sheet. The load forecast change signal, named in advance, lost $2,976 after costs with a Sharpe
  of -0.08. `scripts/unlock_holdout.R` records the time and a hash of the settings, and refuses to open the holdout again with other settings. `scripts/run_holdout.R` runs the year,
  and `rehearse` runs the same code on 2024 and compares it with the backtest. ([#40])
- Scores for the forward ledger. `scripts/score_ledger.R` writes the profit of each row to `data/forward_ledger_scores.csv` once its day is over and both prices are
  out, and leaves the ledger file alone. Rows without prices stay pending. The tear sheet has a last panel with the ledger start date, the scored and pending rows and the
  profit per strategy. `scripts/nightly.sh` runs both steps, with a cron line in the README and a launchd file in `scripts/dart-ledger.plist`. The ledger still has no rows. ([#39])
- Forward ledger. `scripts/write_ledger.R` adds tomorrow's positions for every signal to `data/forward_ledger.csv` before the 5 a.m. bid deadline, and each row carries
  the hash of the row before it. `scripts/check_ledger.R` fails on an edited, removed or back-dated row, and CI runs it. It downloads only months from January
  2026 on, set in a new `ledger` section of the config. The ledger has no rows yet. ([#38])
- `scripts/screenshot.R` captures the top of the tear sheet with headless Chrome and saves the README picture in `docs/img/`. A test fails when
  the picture was taken of an older page. ([#37])
- One-page HTML tear sheet with the results table, equity, drawdown, zone and hour heatmap, cost curve and every logged setup, with training and
  test periods marked. The pipeline writes it to `tearsheet.html` for the sample and the full study, and the full one is in
  `docs/tearsheet.html`. Running the pipeline now needs pandoc. ([#36])
- Output files of the full 2021 to 2024 run in `results/`, a table of all 40 setups in the README with the ones that failed, and
  `scripts/check_readme.R`, which fails when a number in the README results differs from those files. CI runs it. The pipeline also
  writes the profit of every day to `daily.csv`. ([#35])
- Net profit, MWh sold and MWh bought by zone and hour for every strategy in `exposure.csv`, with a heatmap in `exposure.png`. Turnover is in
  `summary.csv`, and `concentration.csv` has the results without the best and worst 1, 5 and 10 days. The load signal keeps $84,785 of its
  $392,697 without its best ten days, and ridge loses money without its best five. ([#34])
- Break-even cost of every strategy in `summary.csv`, and the same trades scored at costs from $0 to $4 per MWh in `cost_sweep.csv` and
  `cost_sweep.png`. The load signal breaks even at $2.85 per MWh and ridge at $3.13, against the $0.3833 charged. The load signal's
  is -$0.03 over 2023 and 2024. The range is in a new `cost_sweep` section of the config. ([#33])
- Probability of backtest overfitting in `overfit.csv`, with every split in `overfit_splits.csv`. The best of the 40 setups on half of
  the test days ranks at or below the median on the other half in 28% of 12,870 splits, against about 50% for noise. The number of
  blocks is in a new `overfit` section of the config. ([#32])
- Probabilistic and deflated Sharpe ratios in `summary.csv`, with the skew, kurtosis and number of logged tries behind them. After
  40 tries, luck alone would be expected to give a best Sharpe of 1.72, so the load signal's 1.34 gets a deflated value of 0.07 and
  no signal is significant. ([#31])
- 95% block-bootstrap intervals in `summary.csv` for Sharpe, net profit per MWh and the difference from each baseline. The load
  signal's Sharpe of 1.34 has an interval of 0.73 to 2.28. For every other signal the interval includes zero. The block length, number
  of resamples, level and seed are in a new `bootstrap` section of the config. ([#30])
- Append-only trial log in `data/trial_log.csv`: one row for each signal, threshold and cutoff tried, with settings, dates,
  training and out-of-sample results and a hash. The full study has 40 setups. Reruns add nothing, and a test fails if
  `config.yml` has a setup the log does not. ([#29])
- Fourth signal: a ridge regression on past price gaps, load forecast changes and the calendar, refit in every training
  window. It makes $2.75 per MWh out of sample after costs with a Sharpe of 0.71, less than the load signal alone, and two
  days in December 2022 made 87% of it. `fits.csv` lists every lambda tried with its weights. ([#28])
- Each signal is also tested with a volatility filter that stands aside when recent price gaps swung more than a cutoff
  picked on training days. It halves the lagged DART loss to $20,745 but lowers the other two signals. The idea came after
  seeing the December 2022 loss. `summary.csv` has a row for each filtered signal, and `trials.csv` lists the cutoffs. ([#27])
- Third signal: the percent change in the load forecast from the same hour a week earlier. It makes $2.47 per MWh out of
  sample after costs, but nearly all of that comes from 2022 and it loses money in 2023 and 2024. ([#26])
- Second signal: the price gap in the same hour a week earlier. It loses $1.01 per MWh out of sample after costs, against
  $0.38 for the first signal. ([#25])
- Signals are declared in one registry and each gets the same walk-forward test. `summary.csv` has a row per signal, and
  `trials.csv` has a new `strategy` column.
- Load forecasts are read as one row per zone, hour and forecast version, with the time each version was saved. The run
  stops if a forecast is incomplete. ([#23])
- Every bid is matched to the newest load forecast saved before its deadline. When a file came out late, the bid uses
  the version before it. ([#24])
- The base that the rest builds on: download and quality checks for NYISO day-ahead and real-time prices, the 28 day average signal, walk-forward choice of the
  threshold, costs, two baselines, risk numbers, a `targets` pipeline, and tests and CI on a small committed sample.

### Changed

- The committed sample now has every March 2024 load forecast, not five, so the new signal can trade in it.
- The `signal` section of the config is now `signals`, with one block of settings per signal.
- Changing one part of the config reruns only the steps that use it. A new cost no longer reads prices or builds signals
  again, and adding a month only reads the new one. ([#22])

### Fixed

- The README gave the average prices of all zone-hours on 24 December 2022 as the prices the load signal traded at. It bought at
  $195, not $191, and real-time prices in those hours averaged $749, not $752.
- `scripts/check_forecast_timing.R` ignored the seconds in save times and counted five forecasts as on time that were
  saved just after the deadline. It now finds 1,451 of 1,461 on time, not 1,456.
- Two identical runs could trade differently, because floating point sums changed in the last digit. The signals now add exact decimals.
- The quality check missed a day that was absent from both the day-ahead and the real-time files.
- The holdout run stopped on two 2025 forecast files that cover five days and not six. It now asks for five. No bid uses the sixth day.

### Known limits

- No signal is proven. The load signal's 2021 to 2024 profit is nearly all from 2022, it is not significant after correcting for 40 tries, and it lost money in 2025.
- The forward ledger has no rows, so there is no live record.
- $0.25 of the $0.3833 cost per MWh is a guess, and it is the same in every hour. Real slippage is likely to be worse on storm days.
- Every bid is assumed to clear and to have no effect on the price.
- 2021 to 2025 is used up as test data. A new signal needs new days.
- The volatility filter was thought of after seeing the December 2022 loss, so its results on those years are not a fair test.
- Prices are the ones NYISO posts today, also where an old price was corrected later.
- An R that compiles packages from source, such as the one from conda, may fail to build duckdb. The README says what to use.

The full list is in the [README](README.md#limitations).
