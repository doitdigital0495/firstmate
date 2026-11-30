#!/usr/bin/env bash
# fm-holds-sweep.sh - retire obsolete captain follow-ups and stale decision keys.
# Usage: fm-holds-sweep.sh [--apply]
# The default is read-only. --apply closes matching records in the owning home
# and lists their IDs in <data>/holds-sweep-YYYY-MM-DD.XXXXXX (UTC).
# Only captain-only follow-up rows or keyed needs-decision entries older than
# 24 hours, with known timestamps, no linked live work and no pending recorded
# captain answer, qualify. Uncertain or work-bearing records need manual triage.
set -eu
case "${1-}" in
  -h|--help) awk 'NR > 1 && /^#/ {sub(/^# ?/, ""); print} !/^#/ && NR > 1 {exit}' "$0"; exit 0 ;;
esac
exec "$(dirname "${BASH_SOURCE[0]}")/fm-captain-hold.sh" sweep "$@"
