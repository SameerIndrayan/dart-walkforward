with target as (
  select delivery_date, hour_local, occurrence, zone, bid_deadline
  from prices
),
history as (
  -- average the repeated november hour so one day is one vote
  select
    delivery_date, hour_local, zone, available_at,
    cast(avg(cast(dam - rt as decimal(12, 2))) as decimal(12, 4)) as dart
  from prices
  group by delivery_date, hour_local, zone, available_at
),
sums as (
  select
    t.delivery_date,
    t.hour_local,
    t.occurrence,
    t.zone,
    count(h.dart) as n,
    -- exact sums since the built in stddev uses floats and its last digit depends on row order
    cast(sum(h.dart) as decimal(18, 4)) as total,
    cast(sum(h.dart * h.dart) as decimal(30, 8)) as squares
  from target t
  left join history h
    on h.zone = t.zone
    and h.hour_local = t.hour_local
    -- same window as lagged dart so it ends at d minus 2
    and h.delivery_date >= t.delivery_date - {lookback_days} - 1
    and h.delivery_date < t.delivery_date
    -- the real guard only prices already published when bids are due
    and h.available_at <= t.bid_deadline
  group by all
)
select
  delivery_date,
  hour_local,
  occurrence,
  zone,
  -- sample standard deviation and null when there is too little history
  case when n >= {min_days} then
    sqrt(cast(cast(n as decimal(5, 0)) * squares - total * total as double) / (n * (n - 1)))
  end as volatility
from sums
order by delivery_date, zone, hour_local, occurrence
