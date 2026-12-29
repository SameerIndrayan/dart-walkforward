with versions as (
  select first_day, saved_at, delivery_date, hour_local, occurrence, zone, load_mw
  from forecasts
  -- if two files carry the same save time take the later named one so reruns match
  qualify row_number() over (
    partition by delivery_date, hour_local, occurrence, zone, saved_at
    order by first_day desc
  ) = 1
)
select
  b.delivery_date,
  b.hour_local,
  b.occurrence,
  b.zone,
  b.bid_deadline,
  v.first_day,
  v.saved_at,
  v.load_mw
from bids b
-- left keeps a bid with no forecast in time as a null instead of dropping it
asof left join versions v
  on v.zone = b.zone
  and v.delivery_date = b.delivery_date
  and v.hour_local = b.hour_local
  and v.occurrence = b.occurrence
  -- asof takes the newest save that still passes this line
  and b.bid_deadline >= v.saved_at
order by b.delivery_date, b.zone, b.hour_local, b.occurrence
