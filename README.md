# dart-walkforward

A walk-forward backtest of three simple trading signals on the New York power market, written in R. It uses real NYISO prices,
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
3. Build three signals for each zone and hour, using only what was published before the bid deadline:
   - **Lagged DART**: the average gap over the last 28 fully published days. For delivery on day D that window ends on D-2.
   - **Same hour last week**: the gap in the same hour on day D-7.
   - **Load forecast change**: how many percent the load forecast for this hour is above or below the forecast for the
     same hour on day D-7. Each is the forecast known when that day's bid was due. If load is going up, buy day-ahead,
     because a demand surprise should push the real-time price up. If it is going down, sell.

   Each signal is declared in `R/signals.R` with its settings fixed in `config.yml`. The run stops if a signal is in one
   place and not the other.
4. Test each signal the same way. Every 30 days, look at the previous 180 days and choose how big the signal has to be before trading. The choices are
   $0, $1, $2, $5, or never trade. For the load signal the same numbers are percentages. Two days are skipped between the training and test windows.
5. Trade 1 MW per zone and hour. Sell day-ahead if the signal is positive, buy if negative. Charge $0.3833 per MWh: the
   $0.1333 NYISO fee for 2024 plus $0.25 of slippage, which is my assumption.
6. Compare with two baselines on the same days: always sell day-ahead, and a random direction.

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
  N -->|load signal only| E
  E --> F[walk-forward folds]
  F --> G[execution and costs]
  G --> H[risk summary]
  H --> I[summary.csv, trials.csv, equity.png]
```

`targets` runs these steps and skips the ones whose inputs did not change. Each box is one file in `R/`. The
point-in-time joins are in `sql/`: one file per signal, and `bid_forecast.sql` for the forecasts.

Each section of `config.yml` is tracked separately, so an edit reruns only the steps that use it:

| Change | What reruns |
|---|---|
| one monthly price file | that month, then everything after the quality check |
| one monthly forecast file | that month, the forecast check and join, the load signal and its backtest, then results |
| `last_month` moved later | the new months, then everything after the quality checks |
| one signal under `signals` | that signal and its backtest, then results |
| `timing` | every signal and backtest, results, and the forecast join |
| `walkforward` | folds, backtest and results |
| `execution` (size and costs) | backtest and results |
| `baseline` | results only |

On the full study, changing the slippage reads no prices again and takes 8 seconds with all three signals (one run on my
laptop).

## Results

Out of sample, 2 July 2021 to 31 December 2024 (1,279 days, 43 test windows), after costs. Produced by
`Rscript -e 'targets::tar_make()'`, which writes `output/raw/summary.csv`.

| Strategy | MWh traded | Net P&L | Net per MWh | Sharpe | Max drawdown | 95% daily shortfall | Worst day | Hit rate |
|---|---|---|---|---|---|---|---|---|
| Lagged DART signal | 116,431 | -$44,045 | -$0.38 | -0.45 | $112,503 | $3,263 | -$17,555 | 45.4% |
| Same hour last week | 71,604 | -$72,124 | -$1.01 | -0.97 | $100,378 | $3,044 | -$19,120 | 51.7% |
| Load forecast change | 159,235 | $392,697 | $2.47 | 1.34 | $36,820 | $4,053 | -$11,384 | 50.9% |
| Always sell day-ahead | 337,667 | -$172,492 | -$0.51 | -0.46 | $350,350 | $12,469 | -$148,163 | 55.2% |
| Random direction | 337,667 | -$108,225 | -$0.32 | -2.37 | $110,004 | $1,365 | -$3,510 | 29.9% |

![Cumulative net profit and loss of the three signals and both baselines](docs/img/equity.png)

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

**The two price signals lose money.** Before costs, lagged DART earned about half a cent per MWh, so almost any fee wipes
it out. Same hour last week lost $0.62 per MWh even before costs.

- The thresholds chosen in training looked good on the training days and not after. The first number is what I would
  have reported without walk-forward testing:

  | Signal | Average training Sharpe | Out-of-sample Sharpe | Windows that chose not to trade |
  |---|---|---|---|
  | Lagged DART | 1.04 | -0.45 | 14 of 43 |
  | Same hour last week | 0.62 | -0.97 | 27 of 43 |
  | Load forecast change | 1.69 | 1.34 | 14 of 43 |

- One past day is a noisier guess than an average of 28. Same hour last week made money on 51.7% of the days it traded,
  but its losing days were larger. Its worst month was August 2022, at -$37,872.
- Most of the damage to lagged DART came in one month. It lost $93,879 in December 2022, when a winter storm pushed New York
  City real-time prices above $3,000. The other months together made money, but you cannot drop the bad month after
  seeing it.
- Always selling day-ahead won on 55% of days and still lost the most. A few price spikes cost more than all the small
  wins.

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

- Three signals so far. The others planned are in [docs/ROADMAP.md](docs/ROADMAP.md).
- Same hour last week and load forecast change were added after I had seen earlier results on these years, including the
  loss in December 2022. Their 7 days, and the buy-when-load-rises direction, were fixed before they were run and nothing
  was changed after. Every signal and threshold tried is in `trials.csv`, but the results are not
  adjusted for the number of tries yet.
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
