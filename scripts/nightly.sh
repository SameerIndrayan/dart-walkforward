#!/bin/sh
# usage: sh scripts/nightly.sh from cron or launchd
# both start in another folder
cd "$(dirname "$0")/.." || exit 1
date
Rscript scripts/write_ledger.R
wrote=$?
# old rows can still be scored when tomorrow could not be written
Rscript scripts/score_ledger.R
scored=$?
# the exit status says if either one failed
[ "$wrote" -eq 0 ] && [ "$scored" -eq 0 ]
