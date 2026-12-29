# Changelog

## [Unreleased]

### Changed

- Changing one part of the config reruns only the steps that use it. A new cost no longer reads prices or builds signals
  again, and adding a month only reads the new one. ([#22])
