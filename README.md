# dart-walkforward

A walk-forward backtest of four simple trading signals on the New York power market, written in R. It uses real NYISO prices,
charges costs on every trade, and only lets each decision see prices and forecasts that were already published.

## Problem

In New York's wholesale market the same megawatt-hour has two prices: one set the day before (day-ahead) and one set
on the day (real-time). A virtual trader bets on the gap, called DART (day-ahead minus real-time), and never delivers
any power. Bids are due by 5 a.m. on the day before delivery.

The question here is whether past gaps, or a change in the load forecast, predict tomorrow's gap for a zone and hour well
enough to make money after costs. Two things make it easy to fool yourself:

- using a price or forecast that was not out yet at 5 a.m.
- picking settings on the same days you report

## Approach

1. Load four years (2021 to 2024) of hourly day-ahead and real-time prices for 11 load zones.
2. Stop the run if any zone-hour is missing or repeated. Days with 23 or 25 hours are handled. NYISO's daily load
   forecasts are read and checked the same way, each with the time it was saved. Every bid is
   joined to the newest forecast saved before its deadline.
3. Build four signals for each zone and hour, using only what was published before the bid deadline:
   - **Lagged DART**: the average gap over the last 28 fully published days. For delivery on day D that window ends on D-2.
   - **Same hour last week**: the gap in the same hour on day D-7.
   - **Load forecast change**: how many percent the load forecast for this hour is above or below the forecast for the
     same hour on day D-7. Each is the forecast known when that day's bid was due. If load is going up, buy day-ahead,
     because a demand surprise should push the real-time price up. If it is going down, sell.

   - **Ridge regression**: a linear model that combines ten inputs: three past gaps, two load forecast changes, the hour and
     weekend or not. It predicts the gap in dollars, and it is fitted again for every test window.

   Each signal is declared in `R/signals.R` with its settings fixed in `config.yml`. The run stops if a signal is in one
   place and not the other.
4. Test each signal the same way. Every 30 days, look at the previous 180 days and choose how big the signal has to be before trading. The choices are
   $0, $1, $2, $5, or never trade. For the load signal the same numbers are percentages. Two days are skipped between the training and test windows.
   Ridge splits the 180 days: it fits on the first 118, skips 2, and uses the last 60 to choose how strongly to shrink the
   weights (lambda) and the threshold. Inputs are scaled with the averages and spreads of the 118 fit days only.
5. Test each signal a second time with a volatility filter. It stands aside when the gap for that zone and hour has swung
   too much over the last 28 published days. "Too much" is a dollar cutoff worked out on the training days only: the
   choices keep the calmest 50%, 75% or 90% of training hours, or use no filter. I had this idea after seeing the December 2022
   loss, so it is not a fair test on 2022.
6. Trade 1 MW per zone and hour. Sell day-ahead if the signal is positive, buy if negative. Charge $0.3833 per MWh: the
   $0.1333 NYISO fee for 2024 plus $0.25 of slippage, which is my assumption.
7. Compare with two baselines on the same days: always sell day-ahead, and a random direction.

2025 is kept as a holdout. The code refuses to load it for now.

[docs/HOW_IT_WORKS.md](docs/HOW_IT_WORKS.md) walks through each step with small numbers.

## Architecture

```mermaid
flowchart LR
  A[NYISO monthly zips] --> B[ingest]
  X[committed sample] --> D
  B --> C[prices parser]
  C --> D[quality check]
  A --> L[forecast parser]
  X --> L
  L --> M[forecast quality check]
  M -->|DuckDB as-of join| N[forecast known at bid time]
  D -->|zone-hours to bid on| N
  D -->|DuckDB SQL| E[point-in-time signals]
  R[signal registry] --> E
  N -->|load signal and ridge| E
  E --> F[walk-forward folds]
  E -->|ridge inputs| K[ridge fit in each fold]
  K --> F
  D -->|DuckDB SQL| V[recent volatility]
  F --> G[execution and costs]
  F -->|chosen thresholds| W[volatility filter, cutoff from training days]
  V --> W
  W --> G
  G --> H[risk summary]
  H --> I[summary.csv, trials.csv, equity.png]
  K --> J[fits.csv]
  F -->|every fixed threshold| T[trial_log.csv, append only]
  W -->|every fixed cutoff| T
```

`targets` runs these steps and skips the ones whose inputs did not change. Each box is one file in `R/`. The
point-in-time joins are in `sql/`: one file per signal, and `bid_forecast.sql` for the forecasts.

Each section of `config.yml` is tracked separately, so an edit reruns only the steps that use it:

| Change | What reruns |
|---|---|
| one monthly price file | that month, then everything after the quality check |
| one monthly forecast file | that month, the forecast check and join, the load signal and ridge with their backtests, then results |
| `last_month` moved later | the new months, then everything after the quality checks |
| one signal under `signals` | that signal and its backtest, then results |
| `timing` | every signal and backtest, results, and the forecast join |
| `walkforward` | folds, ridge fits, backtests and results |
| `volatility_filter` | the filtered backtests and results, and volatility if its window changed |
| `execution` (size and costs) | backtests and results |
| `baseline` | results only |

Results include the trial log, so any change to the settings of a full run adds rows to `data/trial_log.csv`.

On the full study, changing the slippage reads no prices again and takes 25 seconds for all four signals with and without
the filter (one run on my laptop).

## Results

Out of sample, 2 July 2021 to 31 December 2024 (1,279 days, 43 test windows), after costs. Produced by
`Rscript -e 'targets::tar_make()'`, which writes `output/raw/summary.csv`.

| Strategy | MWh traded | Net P&L | Net per MWh | Sharpe | Max drawdown | 95% daily shortfall | Worst day | Hit rate |
|---|---|---|---|---|---|---|---|---|
| Lagged DART signal | 116,431 | -$44,045 | -$0.38 | -0.45 | $112,503 | $3,263 | -$17,555 | 45.4% |
| Same hour last week | 71,604 | -$72,124 | -$1.01 | -0.97 | $100,378 | $3,044 | -$19,120 | 51.7% |
| Load forecast change | 159,235 | $392,697 | $2.47 | 1.34 | $36,820 | $4,053 | -$11,384 | 50.9% |
| Ridge regression | 85,655 | $235,527 | $2.75 | 0.71 | $68,176 | $4,663 | -$20,920 | 48.1% |
| Lagged DART, filtered | 86,823 | -$20,745 | -$0.24 | -0.32 | $54,660 | $2,220 | -$15,137 | 53.6% |
| Same hour last week, filtered | 65,286 | -$75,405 | -$1.15 | -1.09 | $99,195 | $2,709 | -$19,120 | 51.0% |
| Load forecast change, filtered | 144,322 | $345,333 | $2.39 | 1.23 | $36,820 | $3,380 | -$11,384 | 49.8% |
| Ridge regression, filtered | 63,500 | $47,441 | $0.75 | 0.33 | $35,993 | $3,165 | -$14,040 | 46.7% |
| Always sell day-ahead | 337,667 | -$172,492 | -$0.51 | -0.46 | $350,350 | $12,469 | -$148,163 | 55.2% |
| Random direction | 337,667 | -$108,225 | -$0.32 | -2.37 | $110,004 | $1,365 | -$3,510 | 29.9% |

![Cumulative net profit and loss of the four signals without and with the volatility filter, next to both baselines](docs/img/equity.png)

**The load forecast signal made money, but nearly all of it in 2022.** The total looks good and I would not trust it yet:

| Year | MWh traded | Net P&L | Sharpe |
|---|---|---|---|
| 2021 (from 2 July) | 41,657 | $4,621 | 0.33 |
| 2022 | 74,137 | $406,120 | 2.66 |
| 2023 | 26,928 | -$14,120 | -0.58 |
| 2024 | 16,513 | -$3,923 | -0.35 |

- One day, 24 December 2022, made $130,665, a third of the total. That was the winter storm. The load forecast was 12%
  above the week before, so the signal bought day-ahead at an average of $191, and real-time prices averaged $752.
- Without its best 20 days out of 1,279 it makes $6,477. Dropping only good days is a harsh test. Without the best 10 and
  the worst 10 it still makes $166,874.
- It made money in 19 of 42 months and on 50.9% of the days it traded. 18 of its
  best 20 days were in 2022.

**Combining features beat the average of past gaps, but not the load signal alone, and two days made most of the profit.**

| Year | MWh traded | Ridge net P&L | Sharpe |
|---|---|---|---|
| 2021 (from 2 July) | 5,531 | -$12,991 | -2.28 |
| 2022 | 53,599 | $276,798 | 1.61 |
| 2023 | 24,270 | -$27,983 | -0.78 |
| 2024 | 2,255 | -$297 | -0.15 |

- 23 and 24 December 2022 made $206,035 of the $235,527. Without its best 10 days it loses $95,280. Without the best 10
  and the worst 10 it makes $21,940.
- It is mostly the load signal again. When both trade the same hour they agree 77% of the time, and their daily profits have
  a correlation of 0.87.
- The model does not trust its inputs much. In 21 of 43 windows it chose the strongest shrinkage, which leaves almost only
  the average gap of the fit days. The load weights are negative (buy when load is high) in 34 and 30 of the 43 windows.
  Each past-gap weight is negative about half the time, so they add little.
- It has almost no skill at guessing the size of the gap. Its typical miss (root mean squared error) is $44.74, and always
  guessing zero gives $44.75.

**The two price signals lose money.** Before costs, lagged DART earned about half a cent per MWh, so almost any fee wipes
it out. Same hour last week lost $0.62 per MWh even before costs.

- The thresholds chosen in training looked good on the training days and not after. The first number is what I would
  have reported without walk-forward testing:

  | Signal | Average training Sharpe | Out-of-sample Sharpe | Windows that chose not to trade |
  |---|---|---|---|
  | Lagged DART | 1.04 | -0.45 | 14 of 43 |
  | Same hour last week | 0.62 | -0.97 | 27 of 43 |
  | Load forecast change | 1.69 | 1.34 | 14 of 43 |
  | Ridge regression | 1.94 | 0.71 | 18 of 43 |

  The ridge training number covers only the 60 days that picked lambda and the threshold.

- One past day is a noisier guess than an average of 28. Same hour last week made money on 51.7% of the days it traded,
  but its losing days were larger. Its worst month was August 2022, at -$37,872.
- Most of the damage to lagged DART came in one month. It lost $93,879 in December 2022, when a winter storm pushed New York
  City real-time prices above $3,000. The other months together made money, but you cannot drop the bad month after
  seeing it.
- Always selling day-ahead won on 55% of days and still lost the most. A few price spikes cost more than all the small
  wins.

**The volatility filter helped one signal and hurt three.** It was built because of the December 2022 loss, so its effect
on that month is not evidence that it works.

| Signal | Windows with a cutoff | MWh removed | Net P&L of the removed trades |
|---|---|---|---|
| Lagged DART | 23 of 43 | 29,608 | -$23,300 |
| Same hour last week | 5 of 43 | 6,318 | $3,281 |
| Load forecast change | 7 of 43 | 14,913 | $47,365 |
| Ridge regression | 10 of 43 | 22,155 | $188,086 |

- For lagged DART it cut the December 2022 loss from $93,879 to $47,311. In all the other months together the filter cost
  $23,267, and the signal still loses money.
- It reacts late. The storm hit on 23 December, and its prices were first usable for bids on 25 December. That
  day and the two before it still lost $35,455 with the filter on.
- For the load signal and ridge it mostly removed winning trades. They earn their money when prices are wild. On 24 December
  2022 ridge made $147,961 without the filter and $167 with it.
- The filter raised the average training Sharpe of lagged DART from 1.04 to 1.58. Out of sample it is -0.32.

**40 setups were tried.** A result picked from many tries looks better than it is, so the number of tries has to be known.
Every full run writes each setup to [`data/trial_log.csv`](data/trial_log.csv) with its settings, dates, average training
Sharpe, out-of-sample results and a hash of the setup. Each signal has ten:

| Setups per signal | Rows |
|---|---|
| one fixed threshold in every window ($0, $1, $2, $5, never trade) | 5 |
| threshold picked in training (the unfiltered row in the results table) | 1 |
| picked threshold with one fixed cutoff share in every window (50%, 75%, 90%) | 3 |
| picked threshold and picked cutoff (the filtered row in the results table) | 1 |

- 36 of the 40 ever trade, and 21 of those made money. The four "never trade" rows are all the same empty book.
- The best out-of-sample Sharpe of the 40 is the unfiltered load signal at 1.34. That is the number most likely to be
  flattered by luck, and it has not been corrected for the 40 tries yet.
- The fixed rows are there to be counted, not to choose from. Picking the best one now would be tuning on the test days.
- Rerunning adds nothing. If a code or data fix changes a result, a new row is added under the same hash and the old one stays.

## How to run

You need R 4.5. The first command installs the locked package versions.

```sh
Rscript -e 'renv::restore()'
Rscript tests/testthat.R
```

Run offline on the small committed sample (two zones, March 2024 prices and forecasts):

```sh
DART_CONFIG=config-extract.yml Rscript -e 'targets::tar_make()'
```

Run the full study. This downloads 144 monthly files from NYISO the first time (96 of prices, 48 of forecasts):

```sh
Rscript -e 'targets::tar_make()'
```

The sample is only there to show that the code runs. Its 15 test days say nothing about the signals.

## Limitations

- Four signals and one filter so far. What is planned next is in [docs/ROADMAP.md](docs/ROADMAP.md).
- Same hour last week and load forecast change were added after I had seen earlier results on these years, including the
  loss in December 2022. Their 7 days, and the buy-when-load-rises direction, were fixed before they were run and nothing
  was changed after. Every setup tried is in the trial log, but the results are not adjusted for the number of tries yet.
- The trial log starts on 29 December 2026. The settings committed before that are the same ones, so their setups are in it, but
  anything run and not committed earlier would be missing. Ridge's five lambdas are not separate trials, because they were
  compared on forecast error and never on profit. They are in `fits.csv`.
- Ridge was on the plan from the start, but its load inputs were chosen after I had seen the load signal do well on these
  years. Its inputs, lambda list and 60 day split were committed before the full run and not changed after.
- Ridge minimises squared error, so one storm in the fit days can move every weight. Prices were not capped.
- The volatility filter was thought of after seeing December 2022. Its window and list of cutoffs were fixed before it was
  run, and each cutoff comes from training days, but the idea itself comes from the test period. Only new data can test it fairly.
- The load signal compares two forecasts. It does not measure how wrong a forecast turned out to be, and other traders
  can see the same public file.
- No confidence intervals yet, so I cannot say how much of the gap between strategies is luck.
- The $0.25 slippage is a guess. The 2024 fee is used for every year, and other settlement charges and collateral are
  left out.
- Every bid is assumed to clear and to have no effect on the price.
- The 11 zones move together, so this is much less than 11 independent bets.
- Prices are the ones NYISO posts today. If an old price was corrected later, the backtest sees the corrected one.

- Ten of the 1,461 forecast files carry a save time after the next day's bid deadline. If NYISO only saved them again,
  the first time is lost, so they count as late even if traders had an earlier copy. Those ten bids use the file from the day before.

Data source and terms are in [docs/DATA.md](docs/DATA.md).
