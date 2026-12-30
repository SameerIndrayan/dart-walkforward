# Worked example: one hour, 14 days

This page follows one zone and one hour through the main steps of the backtest, with few enough numbers to check with a calculator. You start with 14 pairs of prices, turn
them into signals, pick a threshold on five days, trade the next three, and end with a loss of $146.34.

The prices are real: WEST zone, the hour from 8 to 9 a.m., 1 to 14 March 2024, from the sample in `data/extract/`. The code is the same as in the full study. Only the
amount of data and the windows are smaller:

| Setting | Here | Full study |
|---|---|---|
| Days in the signal average | 3 | 28 |
| Training days | 5 | 180 |
| Days skipped | 2 | 2 |
| Test days | 3 | 30 |
| Zones and hours | 1 zone, 1 hour | 11 zones, all hours |

I looked at seven hours in each of the two sample zones and took this one because it has a sell, a buy, a tie between thresholds and a price spike. It was chosen to explain the
method, and three test days say nothing about whether the signal works. For that, see the [results](../README.md#results).

This command prints the four tables with a hidden name above them:

```sh
Rscript scripts/worked_example.R
```

## Step 1: the gap and the signal

DART is the day-ahead price minus the real-time price, in dollars per MWh. For 1 March:

```
26.33 - 31.37 = -5.04
```

The signal here is lagged DART, the average gap of the last three days that were known when the bid was due. The bid for 12 March is due at 5 a.m. on 11 March. The
last full day at that moment is 10 March, so the three days are 8, 9 and 10 March:

```
(7.98 + 2.27 + 3.96) / 3 = 4.74
```

So the signal for a day uses the gaps from four, three and two days before, and never the day right before. The first four days do not have three known days behind
them, so they have no signal.

<!-- table: signals -->
| Delivery day | Day-ahead | Real-time | DART | Signal |
|---|---|---|---|---|
| 1 March | 26.33 | 31.37 | -5.04 | none |
| 2 March | 21.59 | 20.25 | 1.34 | none |
| 3 March | 21.33 | 18.20 | 3.13 | none |
| 4 March | 27.00 | 15.30 | 11.70 | none |
| 5 March | 28.01 | 17.59 | 10.42 | -0.19 |
| 6 March | 27.87 | 38.95 | -11.08 | 5.39 |
| 7 March | 28.45 | 21.64 | 6.81 | 8.42 |
| 8 March | 28.40 | 20.42 | 7.98 | 3.68 |
| 9 March | 20.18 | 17.91 | 2.27 | 2.05 |
| 10 March | 20.32 | 16.36 | 3.96 | 1.24 |
| 11 March | 29.19 | 68.37 | -39.18 | 5.69 |
| 12 March | 28.83 | 166.34 | -137.51 | 4.74 |
| 13 March | 26.54 | 25.93 | 0.61 | -10.98 |
| 14 March | 28.42 | 21.35 | 7.07 | -57.58 |

Try 6 March yourself. It needs the gaps of 2, 3 and 4 March, and the answer is in the table.

## Step 2: what one trade earns

- A signal above the threshold means sell 1 MW day-ahead. That earns the DART.
- A signal below minus the threshold means buy 1 MW day-ahead. That earns minus the DART.
- Anything in between means no trade.

Every traded MWh costs the fee plus my guess for slippage:

```
0.1333 + 0.25 = 0.3833
```

On 7 March the signal is 8.42, so the trade is a sell. On 5 March the signal is -0.19, so with a threshold of $0 the trade is a buy:

```
6.81 - 0.3833 = 6.4267
-10.42 - 0.3833 = -10.8033
```

## Step 3: pick the threshold on the training days

The training days are 5 to 9 March. Each column is the profit after cost with one threshold. A day without a trade counts as zero and is not left out.

<!-- table: training -->
| Delivery day | $0 | $1 | $2 | $5 | never trade |
|---|---|---|---|---|---|
| 5 March | -10.8033 | 0.0000 | 0.0000 | 0.0000 | 0.0000 |
| 6 March | -11.4633 | -11.4633 | -11.4633 | -11.4633 | 0.0000 |
| 7 March | 6.4267 | 6.4267 | 6.4267 | 6.4267 | 0.0000 |
| 8 March | 7.5967 | 7.5967 | 7.5967 | 0.0000 | 0.0000 |
| 9 March | 1.8867 | 1.8867 | 1.8867 | 0.0000 | 0.0000 |
| Sharpe ratio | -2.62 | 2.24 | 2.24 | -2.97 | 0.00 |

The Sharpe ratio is the average daily profit divided by its standard deviation, times the square root of 365. For the $2 column, first the average, then the variance (divided by 4,
one less than the number of days), then the standard deviation, then the ratio:

```
(0 - 11.4633 + 6.4267 + 7.5967 + 1.8867) / 5 = 0.8894
((0 - 0.8894)^2 + (-11.4633 - 0.8894)^2 + (6.4267 - 0.8894)^2 + (7.5967 - 0.8894)^2 + (1.8867 - 0.8894)^2) / 4 = 57.506
sqrt(57.506) = 7.583
0.8894 / 7.583 * sqrt(365) = 2.24
```

$1 and $2 tie because they make the same trades: no training signal is between 1 and 2 in size. On a tie the code takes the wider band. So the threshold is **$2**.

"Never trade" scores zero. If every other column were negative it would win, and the test days would have no trades.

## Step 4: skip two days, then trade

10 and 11 March are skipped. When the first test bid is due, at 5 a.m. on 11 March, the real-time price for 8 a.m. that day does not exist, so 11 March cannot be used for
training. The study skips one more day to be safe.

The test days are 12 to 14 March. The threshold stays at $2 whatever happens.

<!-- table: test -->
| Delivery day | Signal | Trade | DART | Before cost | After cost | Running total |
|---|---|---|---|---|---|---|
| 12 March | 4.74 | sell | -137.51 | -137.51 | -137.8933 | -137.8933 |
| 13 March | -10.98 | buy | 0.61 | -0.61 | -0.9933 | -138.8866 |
| 14 March | -57.58 | buy | 7.07 | -7.07 | -7.4533 | -146.3399 |

The first row lost because the real-time price jumped to $166.34 after selling at $28.83. On 13 and 14 March the average included spike days, so the signal was negative and
the trade was a buy, but the gap was positive again. The After cost column is:

```
-137.51 - 0.3833 = -137.8933
-0.61 - 0.3833 = -0.9933
-7.07 - 0.3833 = -7.4533
```

## Step 5: add it up

<!-- table: result -->
| Measure | Value |
|---|---|
| Threshold picked | $2 |
| Net profit | -146.3399 |
| MWh traded | 3 |
| Net profit per MWh | -48.7800 |
| Max drawdown | 146.3399 |
| Worst day | -137.8933 |
| Hit rate | 0% |

```
-137.8933 - 0.9933 - 7.4533 = -146.3399
-146.3399 / 3 = -48.7800
```

The drawdown is the biggest fall from a high point. The total starts at zero and only goes down, so here the drawdown is the whole loss.

One hour made 94% of the loss. Large days matter in the full study too, so the README also shows the results without the best and worst days.

## What one day of cheating would do

Say the bid for 12 March could see the gap of 11 March. The average would then use 9, 10 and 11 March:

```
(2.27 + 3.96 - 39.18) / 3 = -10.98
137.51 - 0.3833 = 137.1267
```

The signal turns into a buy, and the worst day of the example becomes a gain of $137.13. But the bid was due at 5 a.m. on 11 March, and the hour with the -39.18 gap started at 8 a.m.
No one could have known it. This is why every price has a time when it became available, and the SQL compares that time with the bid deadline.

## What this leaves out

The full study does this for every zone and hour, picks one threshold for all of them together, and adds up the profit of each day before the Sharpe ratio. Then it moves the
windows forward 30 days and starts again. The other signals, the volatility filter, the intervals and the correction for the number of tries are in [HOW_IT_WORKS.md](HOW_IT_WORKS.md).
