with target as (
  select delivery_date, hour_local, occurrence, zone, dam, rt, bid_deadline
  from prices
),
history as (
  -- average the repeated november hour so both 1 am rows a week later see one number
  select
    delivery_date, hour_local, zone, available_at,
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
  -- no such hour that day gives null and the trader stays flat
  cast(h.dart as double) as signal
from target t
left join history h
  on h.zone = t.zone
  and h.hour_local = t.hour_local
  -- one exact day and never the nearest one
  and h.delivery_date = t.delivery_date - {days_back}
  -- the real guard only prices already published when bids are due
  and h.available_at <= t.bid_deadline
order by t.delivery_date, t.zone, t.hour_local, t.occurrence
