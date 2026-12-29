# Roadmap

## Done in the foundation

- download, parse and check NYISO day-ahead and real-time prices
- one point-in-time signal (28 day average DART by zone and hour)
- walk-forward choice of the trading threshold, with a gap between training and test
- costs, two baselines and basic risk numbers
- `targets` pipeline, tests and CI on a small committed sample

## Next, in this order

1. Make the pipeline rerun only what a config change affects.
2. Load forecasts by the time they were saved, and add the forecast-change signal.
3. Add the other signals: same hour last week, a volatility filter and ridge regression.
4. Log every configuration tried, then measure overfitting: deflated Sharpe, probability of backtest overfitting, and
   block-bootstrap intervals.
5. Cost sweep, break-even cost, exposure by zone and hour, and results without the best and worst days.
6. HTML tear sheet with a real screenshot.
7. Forward ledger that records tomorrow's positions before prices are out.
8. Open the 2025 holdout once, with everything else frozen, then release v1.0.0.

## Rules that stay fixed

- The signal list and all settings are written down before the holdout is opened.
- The holdout is opened once. Whatever it says goes in the README.
- Every configuration tried is counted, including the ones that did badly.
