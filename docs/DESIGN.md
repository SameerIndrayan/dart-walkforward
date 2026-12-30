# Design: dart-walkforward

## Problem
In New York's wholesale power market, the same megawatt-hour has a day-ahead price and a real-time price. A virtual trader bets on the gap between them (DART, day-ahead minus real-time) in a given zone and hour, and must commit before the day-ahead market closes.

The question is whether any simple time-series signal predicts that gap well enough to make money after fees, without using information that did not exist at bid time, and after counting every variant that was tried. Rare price spikes can erase months of small gains, so average return alone misleads.

The project is a scheduled R pipeline that loads NYISO price and load-forecast files and runs walk-forward backtests under transaction costs. It also writes each new day's positions to an append-only ledger before the outcome is known, so the forward record cannot be tuned after the fact. A finding that no signal survives costs is a valid result and is reported as such.

Target roles: Quantitative research intern (e.g. Schonfeld, job 11289), and also data science, research analyst and quantitative analyst internships. It shows backtesting: point-in-time data handling, walk-forward out-of-sample testing, transaction costs, risk metrics and overfitting control.

## Data (real, public)
- NYISO day-ahead zonal LBMP (monthly zip of daily CSVs; change the yyyymm01 date for other months): http://mis.nyiso.com/public/csv/damlbmp/20240101damlbmp_zone_csv.zip (Publicly posted by NYISO with no key or sign-in. No open licence; use is subject to NYISO's website legal notice. Raw files are downloaded by the pipeline and not committed.)
- NYISO time-weighted hourly real-time zonal LBMP: http://mis.nyiso.com/public/csv/rtlbmp/20240101rtlbmp_zone_csv.zip (Same NYISO website terms; not redistributed.)
- NYISO ISO load forecast, archived by publication date: http://mis.nyiso.com/public/csv/isolf/20240101isolf_csv.zip (Same NYISO website terms; not redistributed.)

Project type: orchestrated-elt-job

## Architecture
simulation-engine; UI: static-published-report; stack: R, targets (pipeline orchestration and caching), cron or launchd (local daily schedule), DuckDB (R client, SQL for the point-in-time joins), data.table, glmnet, ggplot2, R Markdown (self-contained HTML tear sheet), testthat, renv

## Modules
- ingest: download monthly NYISO zips, cache them, record checksums, and handle daylight-saving days with 23 or 25 hours
- quality: check for missing hours, duplicate zone-hours and schema changes, and stop the run on failure
- pointintime: build features using only data published before the day-ahead bid deadline, with a conservative load-forecast vintage and lagged real-time prices
- signals: a small set of pre-declared signals (lagged DART mean by hour, same hour last week, load-forecast change, volatility filter, ridge regression)
- walkforward: rolling train, validate and test windows with an embargo and a final holdout period that is opened once
- execution: turn signals into virtual supply or demand positions with size limits, per-MWh fees and a cost sweep, assuming a price taker
- risk: daily profit and loss, drawdown, tail loss, exposure by zone and hour, and the effect of removing the best and worst days
- overfit: log every configuration tried, compute the deflated Sharpe ratio and the probability of backtest overfitting, and bootstrap by blocks of days
- ledger: scheduled job that appends tomorrow's frozen positions with a hash chain and scores them once prices are published
- report: render the tear sheet and write up what failed; docs/HOW_IT_WORKS.md explains each step

## Results to measure
- Net profit per MWh traded after costs, out of sample
- Annualised Sharpe ratio of daily net profit and loss, with a block-bootstrap confidence interval
- Maximum drawdown in dollars for a fixed 1 MW position limit
- 95 percent daily expected shortfall and worst single day
- Hit rate and turnover
- Break-even cost per MWh at which the edge disappears
- In-sample to out-of-sample Sharpe decay
- Deflated Sharpe ratio and probability of backtest overfitting across all logged trials
- Comparison with two baselines: always sell day-ahead, and random direction

## Tests
- Hand-calculated profit for a four-hour example, checking both signs (virtual supply earns day-ahead minus real-time) and fees
- Leakage test: changing any price published after the bid deadline must leave that day's positions unchanged
- Walk-forward windows never overlap between training and test, and the embargo is respected
- Spring-forward and fall-back days produce the correct hour counts and joins
- Drawdown, Sharpe and expected shortfall match values worked by hand on short series
- A planted synthetic signal is recovered, and pure noise yields no significant deflated Sharpe ratio (synthetic data used only in tests)
- Ledger hash chain detects an edited or back-dated row
- The targets pipeline rebuilds only the affected steps when one month of input changes

## Demo
A one-page tear sheet built from real NYISO data. It shows cumulative net profit for each signal and baseline, with training, test and holdout periods shaded. Beside it are a drawdown chart, a zone-by-hour heatmap of the spread, and a curve of Sharpe ratio against assumed cost. A table lists every configuration tried with its in-sample and out-of-sample results and its deflated Sharpe ratio. A final panel shows the forward ledger since the first real run, however short it is.

## Changes made while building
- Raw NYISO files are still not committed, but a small cut of real prices (two zones, 35 days) is, so tests and CI run offline. DATA.md states the terms.
- The load-forecast file named for day D is saved about 2.5 hours after the 5 a.m. bid deadline for D, so the point-in-time step has to choose a forecast by save time and not by file name.
- Staying flat is one of the walk-forward choices, so a signal with no training edge is not forced to trade.
- Signals are averaged as exact decimals in DuckDB. Floating point sums across threads made results change between runs.
- The foundation uses 2021 to 2024 for research and keeps 2025 as the single holdout.
- Each config section is its own target, and zones are split from the date range, so an edit reruns only the steps that use it.
- Forecasts are kept as one row per zone, hour and version. The version is the day in the file name, and the save time is rounded up to the next minute because R's unzip drops the seconds.
- The forecast for a bid comes from a DuckDB as-of join on save time (`sql/bid_forecast.sql`). It reads only the zone, day and hour of each bid, never the prices. A bid with no forecast in time stays in the table with a missing load.
- Signals live in a registry (`R/signals.R`) with a name, function, SQL file and setting names. The fixed values stay in
  the config because the small sample needs shorter windows. The run stops unless both list the same signals.
- Test windows are built from the days in the price data and not from a signal, so every signal is scored on the same rows.
- Load forecast change compares the forecast each day's own bid could see, not the newest one for the older day, so both
  sides are about equally old. It is a percent so large and small zones share the threshold list, and more load means buy.
- A signal says in the registry whether it uses the forecast. Only then does its table get a load column, so a price signal
  cannot read it and does not rerun when a forecast file changes.
- The volatility filter is a second pass over each signal and not a signal of its own. It keeps the thresholds the first pass
  chose, so the difference between the two rows comes only from the filter.
- The filter was thought of after seeing the December 2022 loss, so its 2021 to 2024 result is not a clean out-of-sample
  test. Its window (28 days, same as lagged DART) and its choices (50%, 75%, 90%, no filter) were committed before the full run.
- One dollar cutoff is used for all zones and hours in a window. It works as a risk limit, so it mostly hits the zones and
  hours that swing most. Test days with unknown volatility stand aside when a cutoff is on.
- "No filter" must be a choice, and it wins ties. Without it the filter could never lose in training.
- Volatility is computed from exact decimal sums, because DuckDB's own standard deviation uses floats.
- Ridge is refit in every fold, so its signal depends on the fold. Its table carries a `fold` column and leaves out the days it
  was fitted on. The threshold and cutoff are then picked on the validation days only, by the same code as the other signals.
- The 180 training days are split into 118 to fit, 2 skipped and 60 to validate. The model is not fitted again on all 180
  after lambda is chosen, so the weights that trade are the ones that were validated.
- Scaling is done in this repo and not inside glmnet, so a test can check that only fit days are used. The gap is scaled too, so
  one list of lambdas means the same thing in calm and wild months.
- The ridge inputs, lambdas and split were committed before the full run.
- The trial log (`data/trial_log.csv`) is committed and only ever appended to. One row is one signal with one threshold rule
  and one cutoff rule over the whole study, so 40 rows today. Rows per window stay in `trials.csv`.
- A fixed threshold or cutoff is scored on the test days only for the log. Nothing downstream reads those numbers.
- The hash covers signal, threshold, cutoff, settings and dates. A changed result under an old hash adds a row and does not
  replace one, and trials are counted by distinct hash.
- Only settings that can change that row are hashed. A new cutoff list leaves the unfiltered rows alone.
- Lambdas are not separate trials. They are chosen on forecast error inside each window and never compared on profit.
- Intervals come from a circular block bootstrap of test days with 14 day blocks, 10,000 resamples and percentile limits. The block
  length, level and seed are in the config and were committed before the full run. Only the final daily profits are resampled,
  so the thresholds stay as chosen.
- All strategies share the same drawn days, and a difference from a baseline is taken inside each resample.
- If any resample has no answer (no trades, or no spread) the interval is empty. Dropping those would bias it.
- Bootstrap settings are not in the trial hash, because they do not change any trade.
- The deflated Sharpe ratio follows Bailey and Lopez de Prado (2014). The number of tries and the spread of their Sharpes both
  come from the trial log, using only rows with the same test days and the newest row for each hash. All 40 count, also
  the four that never trade.
- The formulas work on daily Sharpes and `summary.csv` shows yearly ones. Baselines get no deflated value because they were never picked.
- The deflation step reads the log after the run has added to it, so a new try lowers every deflated Sharpe in the same run.
- The probability of backtest overfitting follows Bailey, Borwein, Lopez de Prado and Zhu (2017). 16 blocks give 12,870 splits.
  The number was committed before the full run. Blocks differ by at most one day, so no test day is dropped.
- The log only keeps totals, so the daily profit of each setup is built again from the backtests of the same run (`trial_days`).
  Setups logged under older settings cannot be split. `overfit.csv` shows `trials` and `logged_trials` so a gap is visible.
- A winner exactly on the median counts as a miss, as in the paper. Tied winners get their average rank, because some setups
  make the same trades and the order of the list should not matter.
- The cost sweep keeps the finished trades and only changes what each MWh pays. Choosing thresholds again at every cost would be a
  new set of tries, and it would answer another question.
- Cost is linear in MWh, so the break-even is one division and not a search. It can be negative, and it is empty when nothing traded.
- The sweep runs over the total cost, because the profit only depends on the sum of fee and slippage. `break_even_slippage` takes the fee off.
- The sweep table has the baselines but the figure does not. They trade every hour, so at $4 the random one has a Sharpe of -29.
- The zone and hour table and the daily table are built from the same positions (`strategy_books`), so their totals must agree. A test checks it.
- Both 1 a.m. hours of the November day count in hour 1, so the heatmap always has 24 columns.
- Turnover is MWh traded, because a virtual position never lasts more than its own hour. It is also shown as a share of the 1 MW limit
  and as day-ahead dollars, with absolute prices because prices can be negative.
- Dropped days are removed and not set to zero, so the Sharpe uses only the days that are left. If the study has too few days to drop, the cells are empty.
- The heatmap uses one color scale for the four signals, centered on zero. Filtered rows and baselines are only in `exposure.csv`.
- The output files the README quotes are committed in `results/`. `overfit_splits.csv` stays out because it is over a megabyte, and a count per winning
  signal replaces it. `notes.csv` has the few numbers that need hourly trades or slow reruns. No NYISO price file is committed with them.
- Publishing is its own script and not a pipeline step, so the sample run and the tests cannot overwrite the real results. It stops if the full run is out of date.
- The README is checked and not generated, so the text stays readable. A number in the Results section that nothing checks is an error too.
- The tear sheet is a pipeline step. All its tables and figures are made in `R/tearsheet.R` and the R Markdown file only places them. `targets` cannot
  see which functions a template calls, so a changed figure would otherwise leave an old page behind.
- The figures shade the first training window only. Later training windows overlap earlier test windows, so one figure shows all windows as bars.
- The page gives every logged setup its own deflated Sharpe ratio. A setup from older settings has no daily profit in the run, so its cell says "none".
- The page is static, with PNG figures inside the file and no scripts to load, so it opens offline. The full one is committed as `docs/tearsheet.html`, and a test compares its tables with `results/`.
- The README picture is taken with a local Chrome and is not a pipeline step, so the study itself does not need a browser. The same page can give a
  slightly different picture on another computer because of its fonts, so the test compares checksums of the committed files and not a new capture.
- The holdout is a row in the period table and is not shaded, because the figures only cover 2021 to 2024. The forward ledger has its own panel at the end.
- The ledger is a script and not a pipeline step. A pipeline step can be rebuilt, and a row must never be written a second time.
- It has a row per strategy and zone with one letter per hour. All eight strategies are written, because choosing one now would be a pick made
  after seeing the results. The baselines are not in it, since always selling needs no record.
- The 30 day test windows keep counting from July 2021, so the ledger needs no new setting for when thresholds are chosen again.
- Only the next day can be written, from midnight to 5 a.m. New York time on the day before. Earlier, the newest full day of prices would be missing. Later, bids are closed.
- The clock is read again at the moment of writing, so a slow download cannot put a row in after the deadline.
- A hash chain cannot see rows cut from its end, so the row count and last hash are kept in a second file. Someone who rewrites both files
  can still fool the check. Pushing each night's rows before the deadline is what covers that.
- NYISO never posted 19 days of hourly real-time prices in July 2026. They are named in the config, so a new gap still stops the run. Filling them from
  the five minute feed would need a second price source that the backtest never used.
- Scores are in their own file and point to a ledger row by number and hash. A score column inside the ledger would mean rewriting rows that are hashed.
- A row is scored only when its zone has both prices for every hour of the day, also hours it did not trade. That way a row cannot be scored on the good half of a day.
- The first score stays. The cost is saved with it, so a later change of the cost setting shows up in the file and does not move old scores.
- The scores have no hash chain. Unlike a position, a score can be worked out again by anyone from the ledger and the public prices.
- Months with pending rows are downloaded again on every try, because NYISO may post a missing day late. When nothing is due there is no download.
- The ledger is read at the top of `_targets.R` and not as a file step, because a file step needs the file to exist. A new row or score only rebuilds the page.
- The panel has no Sharpe ratio, because a few days are too short for one.
- Pushing is not part of `nightly.sh`. A script that pushes should be turned on by hand.
- 1.0.0 is a finished study and not a finished track record. The release did not wait for the ledger, because the question about 2021 to 2025 is already answered.
- A later change of a published result needs a new version. Ledger rows do not, because they only add to the record.
- The days the quality check expects come from the config and not from the files, because files that stop early would otherwise set their own end date. The live
  forecast check is the exception, since a late file is normal there.

## Plan for the 2025 holdout
Written and committed before any 2025 file was downloaded. The commit is tagged `holdout-freeze`.

- The settings are `config.yml` at that tag. Nothing is chosen from 2025 except what the walk-forward rule picks by itself.
- The 30 day windows keep counting from July 2021. The window that starts on 13 December 2024 runs into January 2025, and only its 2025 days are scored.
  Later windows train on 180 days that end two days before their first test day, so they do train on earlier parts of 2025, the way a live trader would.
- The verdict is about one signal: load forecast change without the filter, because it had the best result on 2021 to 2024. The other seven rows and both
  baselines are reported but do not decide anything.
- **Held up** means a net profit after costs and a 95% interval for the Sharpe ratio that is above zero. **Failed** means no net profit. Anything between
  is **inconclusive**. One signal was named in advance, so there is no correction for the number of tries.
- The cost stays at $0.3833 per MWh, also if the 2025 fee was different.
- A day where any real-time price is missing gets no trades and a profit of zero in every strategy, and it is not trained on. A missing day-ahead price stops the run.
- The holdout run is a script and not a pipeline step. It must give the same daily profits as `results/daily.csv` for the days both cover, or it stops.
  The same code was run on all of 2024 first (`scripts/run_holdout.R rehearse`), and every strategy day matched.
- The unlock record holds the time, the commit and a hash of the settings. The `ledger` section is not hashed, because it lists gaps in 2026 prices.
- A rerun has to agree with the saved result. If it does not, it stops and the first result stays.

## After the 2025 holdout was opened
- The result was "failed". The README has all ten rows.
- One code change came after the unlock and before any signal was built. Two forecast files have five days and not six, so the holdout run only asks for
  the first five of every file. No bid used a file from more than two days before, and the joined forecasts are identical with and without the sixth day.
- The unlock compares settings and not code, because a crash like that one has to be fixable. A code change that moves the result is caught by the saved files.
- The holdout tables have their own section in the README and on the tear sheet, so they are never mixed with the 2021 to 2024 numbers or the 40 logged tries.
- The tear sheet reads the saved holdout files at the top of `_targets.R`. The sample page leaves them out.

## Worked example
- It uses real sample prices and the functions of the study, not a second version of the math, so it cannot explain something the code does not do.
- One zone and one hour means a day has one trade at most, so daily profit is one subtraction. The windows are short enough to do the Sharpe ratio on paper.
- The hour was picked after looking at 14 zone and hour pairs, because it shows a sell, a buy, a tie and a spike. The page says so, and it is not a trial because nothing is chosen from it.
