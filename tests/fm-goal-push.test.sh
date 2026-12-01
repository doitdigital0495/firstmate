#!/usr/bin/env bash
# Lab-only goal automation: every launch endpoint is replaced by a recorder.
set -euo pipefail
# shellcheck source=tests/lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
T=$(fm_test_tmproot fm-goal-push)
H=$T/home
mkdir -p "$H/config" "$H/state" "$H/data" "$H/projects/demo"
export FM_HOME="$H" FM_STATE_OVERRIDE="$H/state" FM_CONFIG_OVERRIDE="$H/config"
export FM_DATA_OVERRIDE="$H/data" FM_PROJECTS_OVERRIDE="$H/projects"
unset FM_TASK_ID
G=$ROOT/bin/fm-goal.sh P=$ROOT/bin/fm-goal-push.sh Q=$ROOT/bin/fm-admission-queue.sh
export FM_GOAL_PUSH_CAPACITY="$T/capacity" FM_AUTODISPATCH_READY="$T/ready"
export FM_AUTODISPATCH_DISPATCH="$T/dispatch" FM_ADMISSION_DISPATCH="$T/dispatch"
export FM_ADMISSION_SPAWN="$T/spawn"
unset FM_AUTODISPATCH_PROJECT_MODE
export FM_CREW_STATE_BIN="$T/crew" QUEUE_CMD="$Q" GOAL_CMD="$G" PUSH_CMD="$P" LAB="$T"

# Every redirected target below is in a fresh private fixture directory.
cat > "$T/capacity" <<'SH'
#!/usr/bin/env bash
[ "$1" = --start-budget ] || exit 2
cat "$LAB/budget"
SH
cat > "$T/ready" <<'SH'
#!/usr/bin/env bash
[ "$1" = ready ] || exit 2
if [ -f "$FM_DATA_OVERRIDE/ready.csv" ]; then cat "$FM_DATA_OVERRIDE/ready.csv"; fi
SH
cat > "$T/dispatch" <<'SH'
#!/usr/bin/env bash
set -eu
printf '%s\n' "$*" >> "$LAB/dispatch.log"
if [ "$1" = relaunch ]; then rm -f "$LAB/state-$2"; exit 0; fi
if [ -f "$LAB/block-$2" ]; then
  : > "$LAB/entered-$2"
  for ((i=0; i<200; i++)); do [ ! -f "$LAB/allow-$2" ] || break; sleep .05; done
  [ -f "$LAB/allow-$2" ] || exit 1
fi
if [ -f "$LAB/steal-$2" ]; then
  "$GOAL_CMD" mark "$(<"$LAB/steal-$2")" "$2" waiting --on captain:other -- 'owner moved first' >/dev/null
fi
if [ -f "$LAB/hold-$2" ]; then
  "$QUEUE_CMD" add "$2" --reason 'lab admission hold' -- "$2" "$3"
  exit 75
fi
printf 'kind=ship\n' > "$FM_STATE_OVERRIDE/$2.meta"
SH
cat > "$T/spawn" <<'SH'
#!/usr/bin/env bash
set -eu
if [ -f "$LAB/rebind-$1.items" ]; then
  FM_HOME="$LAB/home" FM_DATA_OVERRIDE="$LAB/home/data" FM_STATE_OVERRIDE="$LAB/home/state" \
    FM_CONFIG_OVERRIDE="$LAB/home/config" "$GOAL_CMD" edit rebind --items-file "$LAB/rebind-$1.items" >/dev/null
  : > "$LAB/rebound-$1"
elif [ -f "$LAB/move-$1.registry" ]; then
  cp "$LAB/move-$1.registry" "$LAB/home/data/secondmates.md"
  : > "$LAB/rebound-$1"
fi
mode=direct-PR yolo=off prefix=fm/
if [ "$1" = replay ]; then mode=local-only yolo=on prefix=fix-; fi
"$PUSH_CMD" eligible "$FM_GOAL_PUSH_BINDING" "$1" --launch "$2" "$mode" "$yolo" "$prefix" || exit 76
printf '%s\n' "$*" >> "$LAB/spawn.log"
printf 'kind=ship\n' > "$FM_STATE_OVERRIDE/$1.meta"
SH
cat > "$T/crew" <<'SH'
#!/usr/bin/env bash
if [ -f "$LAB/state-$1" ]; then printf 'state: %s\n' "$(<"$LAB/state-$1")"
elif [ -f "$LAB/done-$1" ]; then printf 'state: done\n'; else printf 'state: working\n'; fi
SH
chmod +x "$T/"{capacity,ready,dispatch,spawn,crew}
printf '%s\n' '- demo [direct-PR] - lab project' > "$H/data/projects.md"

capacity() {
  printf '%s\n' "$1" > "$T/budget"
}
start() {
  fm_test_add_goal_cards "$T/$1.items"
  "$G" start "$1" --title "$1" --named-by lab --plan "${2:-plan.md}" --done-when 'done' --items-file "$T/$1.items" >/dev/null
}
brief() {
  mkdir -p "$H/data/$1"
  printf 'Delivery contract: mode=direct-PR\nShip branch: fm/%s\n' "$1" > "$H/data/$1/brief.md"
  printf '%s,queued,ship,demo,Test brief\n' "$1" >> "$H/data/ready.csv"
}

for id in one two three four captain blocked off held mate unrelated; do brief "$id"; done
printf '%s\n' \
  'item [id=one] [owner=main] [task=one]: start first' \
  'item [id=two] [owner=main] [task=two]: start second' \
  'item [id=three] [owner=main] [task=three]: start third' \
  'item [id=four] [owner=main] [task=four]: start later' \
  'item [id=captain] [owner=main] [class=captain] [task=captain]: human only' \
  'item [id=blocked] [owner=main] [task=blocked] [after=four]: dependency' \
  'item [id=mate] [owner=mate1] [task=mate]: nonlocal owner' \
  'item [id=missing-a] [owner=main]: needs brief' \
  'item [id=missing-b] [owner=main]: needs brief' \
  'item [id=missing-task] [owner=main] [task=missing-task]: orphan' \
  'item [id=wait] [owner=main]: stale wait' > "$T/on.items"
printf '%s\n' 'item [id=off] [owner=main] [task=off]: switched off' > "$T/off.items"
printf '%s\n' 'item [id=held] [owner=main] [task=held]: held by admission' > "$T/hold.items"
start on; start off; start hold
"$G" pause off >/dev/null
"$G" pause hold >/dev/null
"$G" mark on missing-task running -- 'lost worker' >/dev/null
printf 'goal [goal=on] [item=wait] [state=waiting] [at=%s]: no target\n' "$(( $(date +%s) - 1900 ))" >> "$H/state/goals/on.marks"
capacity 3
before=$(cksum "$H/state/goals/on.marks" "$H/state/goals/off.goal")
"$P" run
assert_equals "$before" "$(cksum "$H/state/goals/on.marks" "$H/state/goals/off.goal")" 'shadow does not mutate goal records'
assert_absent "$T/dispatch.log" 'shadow does not dispatch'
assert_absent "$T/spawn.log" 'shadow does not replay admissions'
assert_absent "$H/state/.wake-queue" 'shadow does not wake the owner'
assert_no_grep 'mark on/missing-task' "$H/state/goal-push.log" 'a lost worker is not re-marked open'
assert_grep 'shadow start on/one (one)' "$H/state/goal-push.log" 'shadow would route'
assert_no_grep 'goal wait is stale' "$H/state/goal-push.log" 'there is no stale wait notice'
pass 'shadow logs proposals and leaves records, wakes and launch calls unchanged'

printf 'enforce\n' > "$H/config/goal-push"
capacity 0
"$P" run
assert_absent "$T/dispatch.log" 'zero capacity budget holds starts'
assert_grep 'hold on/one (one): no remaining start headroom' "$H/state/goal-push.log" 'headroom block is visible'
capacity 3
"$P" run --dry-run
assert_absent "$T/dispatch.log" 'dry-run takes precedence over enforce'
"$P" run
expected=$(printf 'new %s %s --wait --mode direct-PR --yolo off\n' one "$H/projects/demo" two "$H/projects/demo" three "$H/projects/demo")
assert_equals "$expected" "$(<"$T/dispatch.log")" 'only three owner-local eligible calls reach real dispatch front door stub'
assert_equals running "$("$G" export on | jq -r '.goals[0].items[] | select(.id == "one").state')" 'started item is marked running'
assert_equals running "$("$G" export on | jq -r '.goals[0].items[] | select(.id == "missing-task").state')" 'a lost worker is never flapped through open'
assert_absent "$H/state/goals/off.marks" 'OFF goal never gets a mark'
assert_equals 1 "$(grep -c 'goal briefs needed:.*on/missing-a.*on/missing-b' "$H/state/.wake-queue")" 'missing briefs are asked in one deduped batch'
assert_no_grep 'goal wait is stale' "$H/state/.wake-queue" 'no stale wait is ever asked'
assert_equals 1 "$(grep -c 'captain item NOT on cockpit: on/captain' "$H/state/.wake-queue")" 'captain class wakes once'
assert_grep 'enforce captain_missing=1' "$H/state/goal-push.log" 'pusher counts missing captain steps'
capacity 0
"$G" mark on wait waiting --on captain:verify -- 'new keyed wait' >/dev/null
"$P" run
"$P" run
assert_equals 1 "$(grep -c 'captain item NOT on cockpit: on/wait' "$H/state/.wake-queue")" 'typed wait wakes once'
"$G" mark on wait open -- 'no longer waiting on the captain' >/dev/null
pass 'enforce starts only startable ON drive items, observes headroom and caps starts at three'

# No wait kind goes stale by age: a wait is an automatic check or a worker, never a nag.
now=$(date +%s)
printf '%s\n' 'item [id=w-none] [owner=main]: no condition' 'item [id=w-captain] [owner=main]: captain wait' \
  'item [id=w-item] [owner=main]: item wait' 'item [id=w-until] [owner=main]: until wait' \
  'item [id=w-ext-old] [owner=main]: old external wait' > "$T/waitkinds.items"
start waitkinds
{
  printf 'goal [goal=waitkinds] [item=w-none] [state=waiting] [at=%s]: wait\n' "$((now - 4000))"
  printf 'goal [goal=waitkinds] [item=w-captain] [state=waiting] [on=captain%%3Averify] [at=%s]: wait\n' "$((now - 4000))"
  printf 'goal [goal=waitkinds] [item=w-item] [state=waiting] [on=item%%3Aw-none] [at=%s]: wait\n' "$((now - 4000))"
  printf 'goal [goal=waitkinds] [item=w-until] [state=waiting] [on=until%%3A%s] [at=%s]: wait\n' "$((now + 90000))" "$((now - 4000))"
  printf 'goal [goal=waitkinds] [item=w-ext-old] [state=waiting] [on=external%%3Aci] [at=%s]: wait\n' "$((now - 4000))"
} >> "$H/state/goals/waitkinds.marks"
"$P" run
"$P" run
assert_no_grep 'goal wait is stale' "$H/state/.wake-queue" 'no wait kind wakes the owner as stale'
assert_no_grep 'goal wait is stale' "$H/state/goal-push.log" 'no wait kind is logged as stale'
assert_no_grep 'mark waitkinds' "$H/state/goal-push.log" 'the pusher never re-marks a wait'
pass 'no wait goes stale by age, and the pusher neither nags nor re-marks it'

# Publish the same canonical landing event as the PR watcher in the lab.
pr='https://github.com/example/demo/pull/1'
printf 'kind=ship\npr=%s\n' "$pr" >> "$H/state/one.meta"
bash -c '. "$1"; fm_pr_url_parse "$2" && fm_pr_poll_merge_mark_notified "$FM_STATE_OVERRIDE" one "$FM_PR_PROVIDER" "$FM_PR_HOST" "$FM_PR_PATH" "$FM_PR_NUMBER"' \
  _ "$ROOT/bin/fm-pr-lib.sh" "$pr"
# The landing must be newer than the item's latest mark (whole-second clock).
touch -d "@$(( $(date +%s) + 5 ))" "$H/state/one.pr-poll-merge-notified"
capacity 0
"$P" tick
assert_equals running "$("$G" export on | jq -r '.goals[0].items[] | select(.id == "one").state')" 'landing does not close a live worker'
: > "$T/done-one"
printf 'done [at=%s]: full local task proof\n' "$(date +%s)" > "$H/state/one.status"
"$P" tick
assert_equals "$pr" "$("$G" export on | jq -r '.goals[0].items[] | select(.id == "one" and .state == "done").pr')" 'done plus canonical landing closes the item'
pass 'landing and terminal status events reconcile a running item using its bound PR'

# A merged PR and a done worker are not enough when the owner marked the item after the landing.
pr2='https://github.com/example/demo/pull/2'
printf 'kind=ship\npr=%s\n' "$pr2" >> "$H/state/two.meta"
bash -c '. "$1"; fm_pr_url_parse "$2" && fm_pr_poll_merge_mark_notified "$FM_STATE_OVERRIDE" two "$FM_PR_PROVIDER" "$FM_PR_HOST" "$FM_PR_PATH" "$FM_PR_NUMBER"' \
  _ "$ROOT/bin/fm-pr-lib.sh" "$pr2"
touch -d "@$(( $(date +%s) - 3600 ))" "$H/state/two.pr-poll-merge-notified"
: > "$T/done-two"
printf 'done [at=%s]: full local task proof\n' "$(date +%s)" > "$H/state/two.status"
"$P" tick
assert_equals running "$("$G" export on | jq -r '.goals[0].items[] | select(.id == "two").state')" 'a mark newer than the landing keeps the item running'
assert_no_grep 'mark on/two done' "$H/state/goal-push.log" 'no done is even proposed over a newer owner mark'
touch -d "@$(( $(date +%s) + 5 ))" "$H/state/two.pr-poll-merge-notified"
"$P" tick
assert_equals "$pr2" "$("$G" export on | jq -r '.goals[0].items[] | select(.id == "two" and .state == "done").pr')" 'a landing newer than the mark closes the item'
assert_grep 'mark result on/two done: landed' "$H/state/goal-push.log" 'the log records that the done mark landed'
pass 'done proposals need a landing newer than the latest mark'

capacity 3
"$G" pause on >/dev/null
"$G" resume hold >/dev/null
: > "$T/hold-held"
"$P" tick
assert_grep 'new held ' "$T/dispatch.log" 'switch event triggers immediate pass'
"$G" pause hold >/dev/null
"$Q" retry --max-starts 3
"$P" tick
assert_absent "$T/spawn.log" 'pausing stops scoped replay; generic retry cannot bypass goal gate'
"$G" resume hold >/dev/null
"$P" tick
assert_equals "held $H/projects/demo" "$(<"$T/spawn.log")" 'resuming replays held task through admission'
assert_equals 4 "$(wc -l < "$T/dispatch.log" | tr -d ' ')" 'OFF stops additional starts, with no second dispatch for the hold'
pass 'switch events and held queue replay preserve OFF safety'

# Advance only this fixture's clock so the same persisted wait crosses expiry.
(
  export wait_clock=$(( $(date +%s) + 1 ))
  date() {
    if [ "$#" -eq 1 ] && [ "$1" = +%s ]; then printf '%s\n' "$wait_clock"; else command date "$@"; fi
  }
  export -f date
  expiry=$((wait_clock + 1))
  brief released
  printf '%s\n' 'item [id=released] [owner=main] [task=released]: wait for the clock' > "$T/release.items"
  start release
  "$G" mark release released waiting --on "until:$expiry" -- 'hold until expiry' >/dev/null
  assert_equals $'released\tblocked' "$("$G" launch-links released)" 'the launch guard blocks before expiry'
  if "$P" eligible release/released released; then fail 'the pusher guard admitted a future wait'; fi
  "$P" run
  assert_no_grep 'new released ' "$T/dispatch.log" 'the pusher does not dispatch before expiry'

  "$G" pause release >/dev/null
  wait_clock=$expiry
  assert_equals $'released\toff' "$("$G" launch-links released)" 'expiry cannot release an OFF goal'
  if "$P" eligible release/released released; then fail 'the pusher guard admitted an OFF goal'; fi
  "$P" run
  assert_no_grep 'new released ' "$T/dispatch.log" 'the pusher does not dispatch while OFF at expiry'

  "$G" resume release >/dev/null
  assert_equals $'released\tstartable' "$("$G" launch-links released)" 'the launch guard admits at expiry'
  "$P" eligible release/released released || fail 'the pusher guard blocked at expiry'
  "$P" run
  assert_equals 1 "$(grep -c '^new released ' "$T/dispatch.log")" 'the pusher dispatches at expiry exactly once'
  assert_grep 'mark result release/released running: landed' "$H/state/goal-push.log" 'the running mark matches the persisted wait'

  brief rewait
  printf '%s\n' 'item [id=rewait] [owner=main] [task=rewait]: owner replaces the wait' > "$T/rewait.items"
  start rewait
  "$G" mark rewait rewait waiting --on "until:$expiry" -- 'already expired' >/dev/null
  printf 'rewait\n' > "$T/steal-rewait"
  "$P" run
  assert_grep 'mark result rewait/rewait running: refused rc=1 (fm-goal: push mark refused: the item changed since the pusher read it)' \
    "$H/state/goal-push.log" 'a same-second replacement wait beats the pusher mark'
  assert_equals $'rewait\tblocked' "$("$G" launch-links rewait)" 'the new wait was not overwritten'
)
pass 'a bound until wait dispatches and records running at expiry only while ON'

# The pusher logs the guarded write's result, not only the attempt.
brief race-item
printf '%s\n' 'item [id=race-item] [owner=main] [task=race-item]: owner moves first' > "$T/race.items"
start race
printf 'race\n' > "$T/steal-race-item"
"$P" run
assert_grep 'enforce mark race/race-item running: started race-item' "$H/state/goal-push.log" 'the attempt is logged'
assert_grep 'mark result race/race-item running: refused rc=1 (fm-goal: push mark refused: the item changed since the pusher read it)' \
  "$H/state/goal-push.log" 'the refusal and its reason are logged'
assert_equals waiting "$("$G" export race | jq -r '.goals[0].items[] | select(.id == "race-item").state')" 'the owner mark won'
pass 'a refused pusher mark is visible in the log with its reason'

# A local mate consumes the parent view and publishes marks via its own stream.
M=$T/mate
mkdir -p "$M/config" "$M/state" "$M/data/mate-task" "$M/projects/demo"
printf 'schema=fm-secondmate-parent.v1\nroute=local\nparent_home=%s\n' "$H" > "$M/.fm-secondmate-parent"
printf 'mate1\n' > "$M/.fm-secondmate-home"
printf 'enforce\n' > "$M/config/goal-push"
printf 'Delivery contract: mode=direct-PR\nShip branch: fm/mate-task\n' > "$M/data/mate-task/brief.md"
printf 'mate-task,queued,ship,demo,Local mate test\n' >> "$M/data/ready.csv"
printf '%s\n' '- demo [direct-PR] - mate project' > "$M/data/projects.md"
printf '%s\n' "- mate1 - Lab mate (home: $M; scope: test; projects: demo; added 2026-11-27)" > "$H/data/secondmates.md"
printf '%s\n' 'item [id=mate] [owner=mate1] [task=mate-task] [project=demo]: mate owns this' > "$T/mategoal.items"
start mategoal
mate_run() {
  FM_HOME="$M" FM_STATE_OVERRIDE="$M/state" FM_CONFIG_OVERRIDE="$M/config" FM_DATA_OVERRIDE="$M/data" \
    FM_PROJECTS_OVERRIDE="$M/projects" "$P" "$@"
}
mate_run tick
assert_grep "new mate-task $M/projects/demo --wait" "$T/dispatch.log" 'mate dispatch uses its own project clone'
assert_grep '[goal=mategoal] [item=mate] [state=running]' "$H/state/mate1.status" 'mate marks the item via the parent channel'
assert_absent "$M/state/goals/mategoal.marks" 'mate never creates a second goal record'
pass 'local mate uses the parent goal view, its own dispatcher, and the parent mark channel'

# Missing briefs use the real scaffold and registry but still launch only via
# the lab recorder. A prewritten row forces the broker snapshot before drafting.
for repo in draftrepo bare route; do git init -q "$H/projects/$repo"; done
printf '%s\n' '- draftrepo [local-only +yolo branch=fix-] - lab project' \
  '- bare [direct-PR branch=] - lab project' '- route [local-only] - lab project' >> "$H/data/projects.md"
mkdir -p "$H/config/brief-addenda"
printf '%s\n' 'Contact {FILL:MIKO_ROUTE} for the lab route.' > "$H/config/brief-addenda/route.md"
brief prewritten
scope='Cover fallback rendering with the existing fixture and preserve literal data such as a/b & c\d.'
proof='Run the focused rendering regression and record the pass line.'
item() {
  printf 'item [id=%s] [owner=%s] [task=%s]%s: %s\n' "$1" "$2" "$1" "$3" "$4"
}
{
  item prewritten main '' 'Existing brief'
  item draft-good main ' [project=draftrepo]' "$scope Evidence: $proof"
  item draft-thin main ' [project=draftrepo]' 'Tiny. Evidence: test.'
  item no-evidence main ' [project=draftrepo]' "$scope No explicit proof is named."
  item blank-evidence main ' [project=draftrepo]' "$scope Evidence: "
  item no-project main '' "$scope Evidence: $proof"
  item draft-captain main ' [project=draftrepo] [class=captain]' "$scope Evidence: $proof"
  item draft-mate mate1 ' [project=draftrepo]' 'Exercise mate rendering'
  printf 'spec draft-mate %s\n' "$(jq -cn --arg scope "$scope" --arg evidence "$proof" \
    '{section:"Plan §3",scope:$scope,evidence:$evidence,kind:"ship"}')"
  item thin-mate mate1 ' [project=draftrepo]' 'Thin spec'
  printf '%s\n' 'spec thin-mate {"section":"Plan §3","scope":"Make better","evidence":"Check"}'
  item draft-bare main ' [project=bare]' "$scope Evidence: $proof"
  item wrong-project main ' [project=draftrepo]' "$scope Evidence: $proof"
  item captain-hold main ' [project=draftrepo]' "$scope Evidence: $proof"
  item addendum main ' [project=route]' "$scope Evidence: $proof"
  item placeholder main ' [project=draftrepo]' "$scope Fill {FILL:MIKO_ROUTE}. Evidence: $proof"
  item replay main ' [project=draftrepo]' 'Replay check in the lab'
  item over-cap main ' [project=draftrepo]' "$scope Evidence: $proof"
  printf 'spec replay %s\n' "$(jq -cn --arg scope "$scope" --arg proof "$proof" '{section:"Rendering validation",scope:$scope,evidence:$proof}')"
} > "$T/draft.items"
item draft-off main ' [project=draftrepo]' "$scope Evidence: $proof" > "$T/nodraft.items"
item cap-independent main ' [project=draftrepo]' "$scope Evidence: $proof" > "$T/separate.items"
start draft 'plan.md#rendering'; start nodraft; start separate
"$G" pause nodraft >/dev/null
printf '%s\n' 'draft-good,queued,ship,draftrepo,Good' 'draft-bare,queued,ship,bare,Bare' \
  'wrong-project,queued,ship,demo,Wrong project' 'captain-hold,blocked,ship,draftrepo,Not ready' \
  'addendum,queued,ship,route,Unfilled addendum' 'placeholder,queued,ship,draftrepo,Unfilled source' \
  'replay,queued,ship,draftrepo,Held then replayed' 'over-cap,queued,ship,draftrepo,Deferred' \
  'cap-independent,queued,ship,draftrepo,Separate goal' >> "$H/data/ready.csv"
assert_equals '1 of 1 items drive-ready' "$("$G" ready separate)" 'approved source is ready before its brief exists'
"$G" export separate --with-drive-ready | jq -e '
  .goals[0].drive_ready | .ready == 1 and .total == 1 and .unknown == 0' >/dev/null \
  || fail 'readiness export did not count a validated approved source'
assert_absent "$H/data/cap-independent/brief.md" 'ready and export never materialize a brief'
ready_out=$("$G" ready draft) && fail 'invalid draft sources must not all be ready'
assert_contains "$ready_out" 'addendum: fill {FILL:MIKO_ROUTE}' 'ready checks rendered addenda'
assert_contains "$ready_out" 'placeholder: fill {FILL:MIKO_ROUTE}' 'ready checks source tokens'
assert_contains "$ready_out" 'wrong-project: make the unique ship row' 'ready rejects mismatched project'
assert_contains "$ready_out" 'captain-hold: make the unique ship row' 'ready rejects held row'
: > "$T/hold-replay"
"$P" run --dry-run
assert_grep 'shadow would draft draft/draft-good' "$H/state/goal-push.log" 'shadow proposes a viable draft'
assert_absent "$H/data/draft-good/brief.md" 'shadow never writes a brief'
assert_absent "$H/state/draft-good.status" 'shadow never stamps a draft'
"$P" run
f="$H/data/draft-good/brief.md"
assert_equals 'Drafted by goal pusher from the item line' "$(head -n 1 "$f")" 'draft is visibly labeled'
expected=$(item draft-good main ' [project=draftrepo]' "$scope Evidence: $proof")
assert_equals "$expected" "$(grep -Fx -- "$expected" "$f")" 'item line is copied literally'
assert_grep 'Goal done when: done' "$f" 'brief includes the goal completion criterion'
assert_grep 'Goal plan (context only): plan.md#rendering' "$f" 'brief includes the goal plan as context, not authority'
grep -Eq '^Goal pusher source: [a-f0-9]{64} [a-f0-9]{64}$' "$f" || fail 'brief records the source and body SHA-256s'
assert_grep 'Out of scope: everything else in the goal.' "$f" 'spec limits work to the item'
assert_grep "Evidence: $proof" "$f" 'brief includes the item proof'
assert_grep 'Reusable mechanisms note' "$f" 'brief requires a reusable-mechanisms note'
if grep -q -e '{TASK}' -e '{FIRSTMATE_SPEC}' -e '{FILL:' "$f"; then fail 'draft has leftover scaffold placeholders'; fi
assert_grep ': drafted by goal pusher' "$H/state/draft-good.status" 'successful publication stamps a brief milestone'
assert_grep "new draft-good $H/projects/draftrepo --wait --mode local-only --yolo on --branch-prefix fix-" \
  "$T/dispatch.log" 'newly drafted item takes registry posture through the normal broker after its snapshot'
assert_grep "new draft-bare $H/projects/bare --wait --mode direct-PR --yolo off --branch-prefix=" \
  "$T/dispatch.log" 'broker forwards an explicitly empty branch prefix'
assert_grep 'enforce drafted draft/draft-good' "$H/state/goal-push.log" 'enforce logs the draft'
assert_equals 1 "$(grep -c 'goal briefs needed:.*draft/draft-thin.*draft/no-evidence.*draft/no-project' "$H/state/.wake-queue")" 'refusals wake the owner'
assert_equals 1 "$(grep -c 'goal briefs needed:.* - draft/draft-thin: record concrete scope' "$H/state/.wake-queue")" 'the wake says why a brief is needed'
assert_grep 'cannot draft draft/no-project: set task= and project=' "$H/state/goal-push.log" 'an ambiguous registry never invents a project'
for id in draft-thin no-evidence blank-evidence no-project draft-captain draft-mate draft-off over-cap wrong-project captain-hold addendum placeholder; do
  assert_absent "$H/data/$id/brief.md" "$id was not drafted"
done
assert_grep 'cannot draft draft/wrong-project: make the unique ship row' "$H/state/goal-push.log" 'drafter explains the mismatch'
assert_grep 'cannot draft draft/addendum: fill {FILL:MIKO_ROUTE}' "$H/state/goal-push.log" 'drafter names the unfilled route'
assert_grep 'cannot draft draft/captain-hold: make the unique ship row' "$H/state/goal-push.log" 'drafter respects the captain hold'
assert_grep 'enforce defer draft draft/over-cap: per-goal cap reached' "$H/state/goal-push.log" 'cap defers overflow'
assert_grep 'Drafted by goal pusher' "$H/data/cap-independent/brief.md" 'another goal has its own draft allowance'
git init -q "$M/projects/draftrepo"
printf '%s\n' '- draftrepo [local-only +yolo branch=mate-] - mate project' >> "$M/data/projects.md"
# A ready parent row cannot substitute for the missing owner row.
printf '%s\n' 'draft-mate,queued,ship,draftrepo,Parent namesake' >> "$H/data/ready.csv"
mate_run run
assert_absent "$M/data/draft-mate/brief.md" 'an owner cannot bind a parent ready row'
printf '%s\n' 'draft-mate,queued,ship,draftrepo,Ready only in mate home' \
  'thin-mate,queued,ship,draftrepo,Ready row but thin source' >> "$M/data/ready.csv"
ready_out=$("$G" ready draft) && fail 'other deliberately invalid draft fixtures must still be held'
assert_not_contains "$ready_out" 'draft-mate:' 'parent readiness validates the mate draft against the owner-local row'
assert_absent "$M/data/draft-mate/brief.md" 'parent readiness never materializes the owner brief'
mate_run run
assert_grep 'Ship branch: mate-draft-mate' "$M/data/draft-mate/brief.md" 'mate drafts under its own project posture'
assert_grep 'Approved plan section: Plan §3' "$M/data/draft-mate/brief.md" 'owner draft carries the approved section'
assert_grep "Scope: $scope" "$M/data/draft-mate/brief.md" 'owner draft carries the approved scope, not just the item title'
assert_grep "Evidence: $proof" "$M/data/draft-mate/brief.md" 'owner draft carries the approved evidence'
assert_grep "new draft-mate $M/projects/draftrepo --wait --mode local-only --yolo on --branch-prefix mate-" \
  "$T/dispatch.log" 'only the owner home launches its local draft'
assert_absent "$H/data/draft-mate/brief.md" 'mate never materializes its task in the parent data'
assert_absent "$M/data/thin-mate/brief.md" 'even with a ready owner row, thin structured instructions are refused'
assert_absent "$M/state/thin-mate.meta" 'the thin owner spec did not launch'
"$P" run
assert_grep 'Drafted by goal pusher' "$H/data/over-cap/brief.md" 'next pass can draft a deferred item'
pass 'goal fallback drafts viable items and routes them through the broker without widening scope or ownership'

replay="$H/data/replay/brief.md"
cp "$f" "$T/running-brief"
assert_grep $'replay\theld\tdraft/replay' <("$Q" list --goal-push) 'clean draft reached the held queue'
"$P" eligible draft/replay replay --launch "$H/projects/draftrepo" local-only on fix-
if "$P" eligible draft/replay replay --launch "$H/projects/demo" direct-PR off fm/; then
  fail 'queued launch arguments must match the approved registry contract'
fi
assert_grep 'Approved plan section: Rendering validation' "$replay" 'inline spec supplies approved section'
assert_grep "Scope: $scope" "$replay" 'inline spec supplies scope despite a short title'
cp "$replay" "$T/approved-brief"
# The saved queue checks the new backlog and the bytes originally admitted.
cp "$H/data/ready.csv" "$T/approved-rows"
awk -F, '$1 != "replay"' "$T/approved-rows" > "$H/data/ready.csv"
"$Q" retry --goal-task replay
assert_absent "$H/state/replay.meta" 'ready row held after queuing cannot replay'
cp "$T/approved-rows" "$H/data/ready.csv"
printf '%s\n' 'Replacement written by hand, without any draft markers.' > "$replay"
"$Q" retry --goal-task replay
assert_absent "$H/state/replay.meta" 'removing provenance cannot unpin a held draft'
cp "$T/approved-brief" "$replay"
printf '\nHand-edited note.\n' >> "$replay"
"$P" run
assert_grep 'hold draft/replay (replay): generated brief is stale or edited' "$H/state/goal-push.log" 'edited brief is held with an actionable fix'
assert_grep 'Hand-edited note.' "$replay" 'pusher never replaces a hand edit'
cp "$T/approved-brief" "$replay"
# Edit only the approved spec, leaving the title and the saved bytes intact.
awk '$1 == "spec" && $2 == "replay" { sub(/record the pass line/, "record the full summary") } { print }' "$T/draft.items" > "$T/revised.items"
assert_grep 'record the full summary' "$T/revised.items" 'fixture makes a meaningful spec edit'
"$G" edit draft --items-file "$T/revised.items" >/dev/null 2>&1
ready_out=$("$G" ready draft) && fail 'stale draft must not be ready'
assert_contains "$ready_out" 'replay: generated brief is stale or edited' 'ready identifies the stale revision'
"$Q" retry --goal-task replay
assert_absent "$H/state/replay.meta" 'edited goal source cannot replay stale admission'
cmp -s "$replay" "$T/approved-brief" || fail 'stale brief was unexpectedly rewritten'
cmp -s "$f" "$T/running-brief" || fail 'running brief changed'
"$G" edit draft --items-file "$T/draft.items" >/dev/null 2>&1
"$Q" retry --goal-task replay
assert_grep "replay $H/projects/draftrepo" "$T/spawn.log" 'restored approved source replays normally'
assert_present "$H/state/replay.meta" 'clean replay reached the lab launch endpoint'
pass 'held replay rechecks row, exact brief and approved source; staleness never overwrites a brief'

printf 'shadow\n' > "$H/config/goal-push"
printf '%s\n' 'item [id=review] [owner=captain] [class=captain]: Review the demo' > "$T/review.items"
start review
"$P" tick
assert_equals 1 "$(grep -c 'captain item NOT on cockpit: review/review' "$H/state/.wake-queue")" 'shadow tick wakes on a missing captain step'
"$ROOT/tools/cockpit/cockpit-sync.sh" --goal-home "$H" --goal-id review >/dev/null
"$P" tick
assert_equals 1 "$(grep -c 'captain item NOT on cockpit: review/review' "$H/state/.wake-queue")" 'coverage ends the episode without a wake'
mv "$H/state/cockpit-truth.json" "$T/review-truth.json"
"$P" tick
"$P" tick
assert_equals 2 "$(grep -c 'captain item NOT on cockpit: review/review' "$H/state/.wake-queue")" 'coverage disappearing starts one new episode'
pass 'watcher reports each missing cockpit episode once, even in shadow mode'

# Both homes can use the same key without sharing a brief, ready row or task
# record. Hold the first local pass inside its broker to prove real overlap.
printf 'enforce\n' > "$H/config/goal-push"
"$G" pause draft >/dev/null
"$G" pause separate >/dev/null
brief mate-task
printf '%s\n' 'item [id=local] [owner=main]: independent work' > "$T/local-task.items"
start local-task
"$G" mark local-task local open --task mate-task -- 'link main task' >/dev/null
: > "$T/block-mate-task"
"$P" run &
first=$!
for ((j=0; j<200; j++)); do [ ! -f "$T/entered-mate-task" ] || break; sleep .05; done
assert_present "$T/entered-mate-task" 'first pass reached the launch broker'
"$P" run
: > "$T/allow-mate-task"
wait "$first"
assert_equals 1 "$(grep -Fc "new mate-task $H/projects/demo --wait" "$T/dispatch.log")" 'overlapping passes make one main start'
assert_equals 1 "$(grep -Fc "new mate-task $M/projects/demo --wait" "$T/dispatch.log")" 'the same task key had one independent mate start'
assert_present "$H/state/mate-task.meta" 'main has its own task record'
assert_present "$M/state/mate-task.meta" 'mate has its own task record'
pass 'concurrent owner-local passes start the same local key once, without cross-home collisions'

mkdir -p "$M/data/rebound"
printf 'Delivery contract: mode=direct-PR\nShip branch: fm/rebound\n' > "$M/data/rebound/brief.md"
printf 'rebound,queued,ship,demo,Mate work\n' >> "$M/data/ready.csv"
printf '%s\n' 'item [id=work] [owner=mate1] [task=rebound] [project=demo]: initially mate owned' > "$T/rebind.items"
start rebind
: > "$T/hold-rebound"
mate_run run
assert_present "$M/state/admission-queue/rebound.start" 'the owner queues its routed hold locally'
assert_absent "$H/state/admission-queue/rebound.start" 'the parent has no replay for a local mate hold'
printf '%s\n' 'item [id=work] [owner=main] [task=rebound] [project=demo]: now main owned' > "$T/rebind-rebound.items"
mate_run run
mate_run run
assert_present "$T/rebound-rebound" 'the item owner changed after queue preflight'
assert_absent "$M/state/rebound.meta" 'rebind after queue preflight stops the old owner at final admission'
assert_not_contains "$(<"$T/spawn.log")" 'rebound' 'owner rebind during replay makes zero launches'

mkdir -p "$M/data/moving" "$T/new-mate"
printf 'mate1\n' > "$T/new-mate/.fm-secondmate-home"
printf 'Delivery contract: mode=direct-PR\nShip branch: fm/moving\n' > "$M/data/moving/brief.md"
printf 'moving,queued,ship,demo,Moving owner home\n' >> "$M/data/ready.csv"
printf '%s\n' 'item [id=work] [owner=mate1] [task=moving] [project=demo]: moving owner home' > "$T/move.items"
start move
: > "$T/hold-moving"
mate_run run
assert_present "$M/state/admission-queue/moving.start" 'the old home has a valid queued start before rebind'
printf '%s\n' "- mate1 - Lab mate (home: $T/new-mate; scope: test; projects: demo; added 2026-11-27)" > "$T/move-moving.registry"
mate_run run
assert_present "$T/rebound-moving" 'the registered home moved after queue preflight'
assert_absent "$M/state/moving.meta" 'the old home identity cannot replay a start after a registry move'
result=$(mate_run run 2>&1) && fail 'the old home must lose access to owner dispatch on rebind'
assert_contains "$result" 'not checked' 'the stale home is reported as not checked, never main'
pass 'owner changes and OFF gates both stop owner-local replay before launch'

# A home with one registered project drafts and starts an item that names neither task nor project,
# and the running mark keeps a task bound by an owner mark instead of erasing it.
D=$T/mate2
mkdir -p "$D/config" "$D/state" "$D/data" "$D/projects"
git init -q "$D/projects/derived"
printf 'schema=fm-secondmate-parent.v1\nroute=local\nparent_home=%s\n' "$H" > "$D/.fm-secondmate-parent"
printf 'mate2\n' > "$D/.fm-secondmate-home"
printf 'enforce\n' > "$D/config/goal-push"
printf '%s\n' '- derived [direct-PR] - single project' > "$D/data/projects.md"
printf '%s\n' "- mate2 - Lab mate (home: $D; scope: test; projects: derived; added 2026-11-27)" >> "$H/data/secondmates.md"
printf '%s\n' 'derive-me,queued,ship,derived,Derived binding' 'bound-task,queued,ship,derived,Bound by an owner mark' >> "$D/data/ready.csv"
spec=$(jq -cn --arg scope "$scope" --arg evidence "$proof" '{section:"Plan 4",scope:$scope,evidence:$evidence,kind:"ship"}')
printf '%s\n' 'item [id=derive-me] [owner=mate2]: Derive the missing binding' "spec derive-me $spec" \
  'item [id=bound-me] [owner=mate2]: Task bound by an owner mark' "spec bound-me $spec" > "$T/derivegoal.items"
start derivegoal
printf 'goal [goal=derivegoal] [item=bound-me] [state=open] [task=bound-task] [at=%s]: bound\n' "$(date +%s)" >> "$H/state/mate2.status"
capacity 3
derive_run() {
  FM_HOME="$D" FM_STATE_OVERRIDE="$D/state" FM_CONFIG_OVERRIDE="$D/config" FM_DATA_OVERRIDE="$D/data" \
    FM_PROJECTS_OVERRIDE="$D/projects" "$P" "$@"
}
derive_run run
assert_grep 'Goal pusher project: derived' "$D/data/derive-me/brief.md" 'the single registered project is derived'
assert_grep 'Goal pusher project: derived' "$D/data/bound-task/brief.md" 'a task bound by a mark also drafts'
assert_grep "new derive-me $D/projects/derived --wait" "$T/dispatch.log" 'the derived binding starts through the normal broker'
assert_grep "new bound-task $D/projects/derived --wait" "$T/dispatch.log" 'the bound task starts through the normal broker'
assert_grep '[item=derive-me] [state=open] [task=derive-me]' "$H/state/mate2.status" 'the derived task is bound in the record before the start'
assert_grep '[item=derive-me] [state=running] [task=derive-me]' "$H/state/mate2.status" 'the running mark names the derived task'
assert_grep '[item=bound-me] [state=running] [task=bound-task]' "$H/state/mate2.status" 'the running mark keeps the bound task'
derive_run run
assert_no_grep 'orphaned' "$D/state/goal-push.log" 'a freshly started live task is not orphaned'
assert_equals 2 "$(grep -c "^new \(derive-me\|bound-task\) $D" "$T/dispatch.log")" 'no second start'
assert_equals 'running running' "$("$G" export derivegoal | jq -r '[.goals[0].items[].state] | join(" ")')" 'both items stay running'
pass 'a single-project home derives task and project, and a running mark keeps the task bound'

# Editing a driven goal links newly discovered roots without discarding its marks.
for id in ext-direct ext-source ext-live ext-captain ext-blocked; do brief "$id"; done
printf '%s\n' 'item [id=root] [owner=main]: Existing root' > "$T/external.items"
start external
"$G" mark external root waiting --on 'external:provider' -- 'owner checking provider' >/dev/null
printf '%s\n' \
  'item [id=direct] [owner=main] [task=ext-direct]: Check external delivery' \
  'item [id=source] [owner=main] [brief-source=ext-source]: Obtain external evidence' \
  'item [id=live] [owner=main] [task=ext-live]: Already being checked' \
  'item [id=human] [owner=main] [task=ext-captain] [class=captain]: Captain checks' \
  'item [id=blocked] [owner=main] [task=ext-blocked] [after=root]: Wait for prerequisite' >> "$T/external.items"
fm_test_add_goal_cards "$T/external.items"
"$G" edit external --items-file "$T/external.items" >/dev/null
# Exercise both an hour-old wait and fresh waits; the age threshold is not a dispatch gate.
printf 'goal [goal=external] [item=direct] [state=waiting] [on=external%%3Aprovider] [at=%s]: provider pending\n' \
  "$(( $(date +%s) - 4000 ))" >> "$H/state/goals/external.marks"
for id in source live human blocked; do
  "$G" mark external "$id" waiting --on 'external:provider' -- 'provider pending' >/dev/null
done
printf 'kind=ship\n' > "$H/state/ext-live.meta"
: > "$T/hold-ext-source"
printf 'enforce\n' > "$H/config/auto-dispatch"
"$ROOT/bin/fm-auto-dispatch.sh" run
assert_no_grep 'new ext-' "$T/dispatch.log" 'unscoped automatic dispatch cannot start external waits'
capacity 0
"$P" run
assert_no_grep 'new ext-' "$T/dispatch.log" 'external waits cannot start with no headroom'
capacity 3
"$P" run --dry-run
assert_no_grep 'new ext-' "$T/dispatch.log" 'external waits do not start in shadow'
"$P" run
assert_grep 'new ext-direct ' "$T/dispatch.log" 'external wait starts its linked task instead of only logging staleness'
assert_no_grep 'goal wait is stale: external/direct' "$H/state/goal-push.log" 'the dispatchable stale wait does not ask the owner to clear it'
assert_present "$H/state/admission-queue/ext-source.start" 'external wait queues the task from its brief-source'
assert_equals 'external:provider' "$("$G" export external | jq -r '.goals[0].items[] | select(.id == "source").wait_on')" 'held admission preserves the wait'
"$P" run
"$P" run
assert_equals 1 "$(grep -c '^new ext-direct ' "$T/dispatch.log")" 'next push does not double-dispatch the started task'
assert_equals 1 "$(grep -c '^new ext-source ' "$T/dispatch.log")" 'the next push replays admission rather than dispatching again'
assert_equals 1 "$(grep -c '^ext-source ' "$T/spawn.log")" 'the saved start replays once'
for id in live captain blocked; do
  assert_no_grep "new ext-$id " "$T/dispatch.log" 'live tasks, captain items and unmet after gates never dispatch'
done
assert_equals 'direct source' "$("$G" export external | jq -r '[.goals[0].items[] | select(.state == "running") | .id] | join(" ")')" 'both admitted external tasks are marked running'
show=$("$G" show external)
assert_contains "$show" 'worker: ext-live (running); wait: on external:provider' 'show pairs the live worker with the external reason'
assert_contains "$show" 'worker: ext-blocked (not running); waiting on: root; wait: on external:provider' 'show exposes an unstaffed waiting item'
pass 'external waits start or queue linked work within headroom without duplicate or captain launches'

# Only a working worker is someone on an item. Anything else is relaunched in the same pass.
for id in rl-block rl-failed rl-parked rl-named rl-work; do brief "$id"; done
printf '%s\n' \
  'item [id=blocked] [owner=main] [task=rl-block]: external check, worker blocked' \
  'item [id=failed] [owner=main] [task=rl-failed]: running, worker failed' \
  'item [id=parked] [owner=main] [task=rl-parked]: external check, worker parked on nothing' \
  'item [id=named] [owner=main] [task=rl-named]: external check, worker parked on a keyed question' \
  'item [id=working] [owner=main] [task=rl-work]: external check, worker working' > "$T/relaunch.items"
start relaunch
for id in blocked parked named working; do
  "$G" mark relaunch "$id" waiting --on external:provider -- 'provider pending' >/dev/null
done
"$G" mark relaunch failed running --task rl-failed -- 'started' >/dev/null
for id in rl-block rl-failed rl-parked rl-named rl-work; do printf 'kind=ship\n' > "$H/state/$id.meta"; done
printf 'working [at=1]: pipeline gate\n' > "$H/state/rl-parked.status"
printf 'needs-decision [key=which-provider] [at=1]: which provider account?\n' > "$H/state/rl-named.status"
printf 'blocked [at=1]: provider refused the request\n' > "$H/state/rl-block.status"
printf 'blocked\n' > "$T/state-rl-block"
printf 'failed\n' > "$T/state-rl-failed"
printf 'parked\n' > "$T/state-rl-parked"
printf 'parked\n' > "$T/state-rl-named"
: > "$T/dispatch.log"
capacity 3
"$P" run --dry-run
assert_no_grep 'relaunch ' "$T/dispatch.log" 'shadow never relaunches'
assert_grep 'shadow relaunch relaunch/blocked (rl-block): worker blocked' "$H/state/goal-push.log" 'shadow names the relaunch it would make'
"$P" run
for id in rl-block rl-failed rl-parked; do
  assert_equals 1 "$(grep -c "^relaunch $id --note " "$T/dispatch.log")" "$id: a worker nobody is working is relaunched in the same pass"
done
assert_grep 'Last status: blocked [at=1]: provider refused the request' "$T/dispatch.log" 'the relaunch note carries the blocker'
assert_no_grep 'relaunch rl-named ' "$T/dispatch.log" 'a parked worker with a keyed needs-decision has named its blocker'
assert_no_grep 'relaunch rl-work ' "$T/dispatch.log" 'a working worker is left alone'
assert_equals 'running' "$("$G" export relaunch | jq -r '.goals[0].items[] | select(.id == "blocked").state')" 'the relaunched wait is bound running'
assert_grep '[item=blocked] [state=running] [task=rl-block]' "$H/state/goals/relaunch.marks" 'the running mark names the relaunched task'
assert_equals 'waiting waiting' "$("$G" export relaunch | jq -r '[.goals[0].items[] | select(.id == "named" or .id == "working") | .state] | join(" ")')" 'items with a worker on them keep their wait'
assert_equals 1 "$(grep -c '\[item=failed\] \[state=running\]' "$H/state/goals/relaunch.marks")" 'a running item is not re-marked for a dead worker'
printf 'blocked\n' > "$T/state-rl-block"
"$P" run
assert_equals 1 "$(grep -c '^relaunch rl-block ' "$T/dispatch.log")" 'a worker that blocks again is not relaunched inside the retry window'
assert_equals 0 "$(grep -c 'goal wait is stale' "$H/state/.wake-queue" || true)" 'no stale wait wake'
pass 'blocked, failed and unnamed parked workers restart in one pass; working and named-blocker workers are left alone'

echo '# all fm-goal-push tests passed'
