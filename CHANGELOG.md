# Changelog

## [Unreleased]

### Added

- Load forecasts are read as one row per zone, hour and forecast version, with the time each version was saved. The run
  stops if a forecast is incomplete. ([#23])
- Every bid is matched to the newest load forecast saved before its deadline. When a file came out late, the bid uses
  the version before it. No signal reads these forecasts yet, so the results are unchanged. ([#24])

### Changed

- Changing one part of the config reruns only the steps that use it. A new cost no longer reads prices or builds signals
  again, and adding a month only reads the new one. ([#22])

### Fixed

- `scripts/check_forecast_timing.R` ignored the seconds in save times and counted five forecasts as on time that were
  saved just after the deadline. It now finds 1,451 of 1,461 on time, not 1,456.
