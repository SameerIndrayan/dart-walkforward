with target as (
  select delivery_date, hour_local, occurrence, zone, dam, rt, bid_deadline
  from prices
),
history as (
  -- average the repeated november hour so one day is one vote
  select
    delivery_date, hour_local, zone, available_at,
    -- exact decimals since summing floats in parallel gives a different last digit each run
    cast(avg(cast(dam - rt as decimal(12, 2))) as decimal(12, 4)) as dart
  from prices
  group by delivery_date, hour_local, zone, available_at
)
select
  t.delivery_date,
  t.hour_local,
  t.occurrence,
  t.zone,
  t.dam,
  t.rt,
  count(h.dart)::integer as history_days,
  -- too little history gives null and the trader stays flat
  case when count(h.dart) >= {min_days} then avg(h.dart) end as signal
from target t
left join history h
  on h.zone = t.zone
  and h.hour_local = t.hour_local
  -- window is the last n days that could be known which end at d minus 2
  and h.delivery_date >= t.delivery_date - {lookback_days} - 1
  and h.delivery_date < t.delivery_date
  -- the real guard only prices already published when bids are due
  and h.available_at <= t.bid_deadline
group by all
order by t.delivery_date, t.zone, t.hour_local, t.occurrence
