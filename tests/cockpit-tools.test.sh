#!/usr/bin/env bash
# Behavior test for tools/cockpit/: build a synthetic cockpit page, a lane
# status directory, a local git origin and a fake `gh`, run each tool through its
# command line, and prove a second run changes nothing. The fixture holds only
# invented demo names; no real board content, no secrets.
set -u

# shellcheck source=tests/lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

command -v python3 >/dev/null 2>&1 || { echo "skip: python3 not found"; exit 0; }
command -v git >/dev/null 2>&1 || { echo "skip: git not found"; exit 0; }

TOOLS="$ROOT/tools/cockpit"
TMP_ROOT=$(fm_test_tmproot cockpit-tools)
FM_FIX="$TMP_ROOT/fmhome"
DATA="$FM_FIX/data/miko-all-in-one-lavish"
FAKEBIN="$TMP_ROOT/fakebin"
SCRATCH="$TMP_ROOT/tmp"
ORIGIN="$TMP_ROOT/origin.git"
WORK="$TMP_ROOT/work"
mkdir -p "$FM_FIX/state" "$DATA" "$FAKEBIN" "$SCRATCH" "$TMP_ROOT/home"

# ---- git origin: the register files the cockpit reads from origin/main ----
export GIT_AUTHOR_NAME=fixture GIT_AUTHOR_EMAIL=fixture@example.invalid
export GIT_COMMITTER_NAME=fixture GIT_COMMITTER_EMAIL=fixture@example.invalid
git init -q --bare -b main "$ORIGIN" || fail "git init --bare failed"
git clone -q "$ORIGIN" "$WORK" 2>/dev/null || fail "git clone failed"
mkdir -p "$WORK/apps/portal/registers" "$WORK/docs/project"
printf '%s\n' '{"components":{"comp-a":{"G1":true,"G2":true,"G3":false}}}' > "$WORK/apps/portal/registers/prod-gate.json"
printf '%s\n' '{"components":[{"id":"comp-a","state":"live"},{"id":"comp-b","state":"planned"}]}' > "$WORK/apps/portal/registers/portal-states.json"
printf '%s\n' '# demo architecture' > "$WORK/docs/project/architecture.md"
git -C "$WORK" add -A || fail "fixture add failed"
git -C "$WORK" commit -q -m fixture || fail "fixture commit failed"
git -C "$WORK" push -q origin HEAD:main || fail "fixture push failed"
SHA=$(git -C "$WORK" rev-parse HEAD)

# ---- fake gh: answers only the four calls the cockpit makes, from fixture files ----
cat > "$TMP_ROOT/graphql.json" <<'EOF'
{"data":{"repository":{
 "open":{"nodes":[{"number":502,"mergeable":"MERGEABLE","isInMergeQueue":false,"mergeQueueEntry":null,
   "commits":{"nodes":[{"commit":{"statusCheckRollup":{"state":"SUCCESS"}}}]}}]},
 "merged":{"nodes":[{"number":501,"mergedAt":"2026-11-10T10:00:00Z"}]}}}}
EOF
printf '%s\n' '{"workflow_runs":[{"id":101,"name":"vercel","status":"completed"}]}' > "$TMP_ROOT/runs.json"
printf '%s\n' '{"jobs":[{"id":201,"name":"portal-deploy"}]}' > "$TMP_ROOT/jobs.json"
printf 'deployed: %s serves production\n' "$SHA" > "$TMP_ROOT/log.txt"
cat > "$FAKEBIN/gh" <<EOF
#!/usr/bin/env bash
fx="$TMP_ROOT"
for a in "\$@"; do
  case "\$a" in
    graphql) cat "\$fx/graphql.json"; exit 0 ;;
    repos/*/actions/runs\?*) cat "\$fx/runs.json"; exit 0 ;;
    repos/*/actions/runs/*/jobs) cat "\$fx/jobs.json"; exit 0 ;;
    repos/*/actions/jobs/*/logs) cat "\$fx/log.txt"; exit 0 ;;
  esac
done
echo "fake gh: unexpected call: \$*" >&2
exit 1
EOF
chmod +x "$FAKEBIN/gh"

# ---- synthetic cockpit page ----
bars() { # bars <closed-count> : eight step cells
  local i out=''
  for i in 1 2 3 4 5 6 7 8; do
    if [ "$i" -le "$1" ]; then out="$out<i style=\"flex:1;height:4px;border-radius:1px;background:#3fa36b\"></i>"
    else out="$out<i style=\"flex:1;height:4px;border-radius:1px;background:#353b47\"></i>"; fi
  done
  printf '%s' "$out"
}
card() { # card <wbs-id> <title> <note> <closed-count> [extra-html]
  printf '<div class="kb-card" data-wbs="%s" style="border:1.6px solid #9aa4b2;border-radius:7px;padding:4px 6px;margin:0 0 5px;background:#181b22;font-size:12.5px;min-width:0;overflow-wrap:anywhere"><b>%s</b><br><span class="mute" style="font-size:11.5px">%s</span><br><span class="kb-next" style="display:inline-block;margin:2px 0 0;font-size:10.5px;font-weight:700;color:#9aa4b2;border:1px solid #9aa4b2;border-radius:9px;padding:0 5px">· nog in te delen</span>%s<span style="display:flex;gap:2px;margin:3px 0 0" title="acht stappen: %s van 8">%s</span></div>' \
    "$1" "$2" "$3" "${5:-}" "$(( $4 + 1 ))" "$(bars "$4")"
}
gstrip() {
  printf '<span style="display:flex;gap:2px;align-items:center;margin:2px 0 0" title="nodig nu: 8 controles (G8 en G9 later); met bewijs op main: 0 van 8"><i style="flex:1;height:9px;border-radius:1px;background:transparent;border:1.5px solid #c9ced6"></i><b style="font-size:10px;margin-left:3px">0/8</b></span>'
}
column() { # column <n> <title> <sub> [cards]
  printf '<div style="border:1px solid #2b3140;border-radius:8px;padding:5px;background:#141821;min-width:0"><p style="margin:0;font-size:12.5px"><b>%s %s</b> <span class="mute">(0)</span></p><p class="small mute" style="margin:0 0 5px;font-size:11px">%s</p>%s</div>' "$1" "$2" "$3" "${4:-}"
}
box() { # box <id> <title> <x> <y> <closed-count> [status]
  local id=$1 title=$2 x=$3 y=$4 n=$5 st=${6:-bezig} i fills=''
  for i in 1 2 3 4 5 6 7 8; do
    local c='#353b47'; [ "$i" -le "$n" ] && c='#3fa36b'
    fills="$fills<rect x=\"$(( x + 5 + (i - 1) * 15 )).0\" y=\"$(( y + 35 )).0\" width=\"13.5\" height=\"3.5\" rx=\"1\" fill=\"$c\"/>"
  done
  printf '<g data-id="%s" data-tip="%s&#10;Status: %s&#10;Acht stappen: 1 opdracht klaar"><title>%s</title><rect x="%s" y="%s" width="128" height="40" rx="6" fill="#0f1218" stroke="#9aa4b2" stroke-width="1.5"/><text x="%s" y="%s" font-size="10.5" font-weight="700" fill="#f1f3f6">%s</text>%s</g>' \
    "$id" "$title" "$st" "$title" "$x" "$y" "$(( x + 7 ))" "$(( y + 16 ))" "$title" "$fills"
}
build_page() {
  local cols='' n
  local c2 c3 c4
  c2=$(card 'I2:DEMO' 'Demo scherm' 'PR 501 en 502 in de weg' 1)
  c3=$(card 'I3:DEMO2' 'Demo koppeling' 'PR 502 open' 2)
  c4=$(card 'I3:DEMO3' 'Demo register' 'PR 501 open' 3 "$(gstrip)")
  for n in 1 2 3 4 5 6 7 8; do
    case $n in
      2) cols="$cols$(column 2 Code 'code open' "$c2")" ;;
      3) cols="$cols$(column 3 Review 'PR open' "$c3")" ;;
      4) cols="$cols$(column 4 Main 'op main' "$c4")" ;;
      *) cols="$cols$(column "$n" "Stap$n" "stap $n")" ;;
    esac
  done
  cat <<EOF
<html><body>
<h1>Demo cockpit</h1>
<p class="small">Hoofdtekening: stand ma 02-11-2026 (nagekeken ma 02-11)</p>
<p class="small">bijgewerkt ma 16-11-2026 08:00 CET</p>
<section id="captain-door"><p>Demo bovenaan</p></section>
<section id="kanban"><h2 style="margin:0 0 4px">2. Kanban <span class="small mute">(stand 08:00)</span></h2>
<div style="display:grid;grid-template-columns:repeat(auto-fit,minmax(min(100%,128px),1fr));gap:5px">$cols</div>
<p class="small mute" style="margin:6px 0 0">Alles uit de WBS staat hier (0 kaarten).</p></section>
<section id="wbs-blok"><h2>WBS</h2><div id="wbs-zoom"><svg width="2300" height="1500">
$(box 'I2:DEMO' 'Demo scherm' 100 270 1)
$(box 'I3:DEMO2' 'Demo koppeling' 250 490 2)
$(box 'I3:DEMO3' 'Demo register' 400 490 3)
$(box 'I5:EXTRA' 'Demo rapport' 100 790 0 'later')
$(box 'I6:EXTRA' 'Demo app PR 502' 100 870 1)
$(box 'DONE:I1:OLD' 'Demo oud' 100 50 8 klaar)
<path data-f="I2:DEMO" data-t="I3:DEMO2" d="M0 0"/>
</svg></div></section>
<script type="application/json" id="card-data">{}</script>
</body></html>
EOF
}
build_page > "$DATA/cockpit-2.html"
cat > "$DATA/card-data.json" <<'EOF'
{"_lane_names":{"miko-new-thing":"Demo nieuw"},
 "Demo scherm":{"lane":"miko-demo-lane","eta":"onbekend"},
 "Demo koppeling":{"eta":"onbekend"},
 "Demo register":{"register":["comp-a"],"eta":"onbekend"}}
EOF
# lane files: one lane already on the board and running, one new lane the tool must add once
printf 'working [at=1]: demo lane working\n' > "$FM_FIX/state/miko-demo-lane.status"
printf 'working [at=1]: demo new thing in progress\n' > "$FM_FIX/state/miko-new-thing.status"
printf 'kind=ship\n' > "$FM_FIX/state/miko-new-thing.meta"
printf 'kind=ship\n' > "$FM_FIX/state/miko-demo-lane.meta"

# Every run keeps its temp dirs, caches and home inside the fixture, and reaches
# the fake gh only. FM_HOME/COCKPIT_DATA_DIR/MIKO_WORKTREE are the documented knobs.
run_refresh() { # run_refresh [extra env assignments...] -> stdout of refresh-cockpit.sh
  env -i PATH="$FAKEBIN:$PATH" HOME="$TMP_ROOT/home" TMPDIR="$SCRATCH" \
    GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null \
    FM_HOME="$FM_FIX" COCKPIT_DATA_DIR="$DATA" MIKO_WORKTREE="$WORK" "$@" \
    bash "$TOOLS/refresh-cockpit.sh"
}
minute() { TZ=Europe/Amsterdam date +%H%M; }
snapshot() { cat "$DATA/cockpit-2.html" "$DATA/card-data.json" | md5sum | cut -d' ' -f1; }

# ---- refresh-cockpit.sh (wraps refresh-cockpit.py): in place, twice ----
PRISTINE_PAGE=$(md5sum < "$DATA/cockpit-2.html")
FIRST_OUT="$TMP_ROOT/run1.out"
SECOND_OUT="$TMP_ROOT/run2.out"
attempt=0
while :; do
  attempt=$((attempt + 1))
  m1=$(minute)
  run_refresh > "$FIRST_OUT" 2> "$TMP_ROOT/run1.err" || fail "first refresh failed: $(cat "$TMP_ROOT/run1.err")"
  snap1=$(snapshot)
  run_refresh > "$SECOND_OUT" 2> "$TMP_ROOT/run2.err" || fail "second refresh failed: $(cat "$TMP_ROOT/run2.err")"
  snap2=$(snapshot)
  m2=$(minute)
  # The page carries a wall-clock HH:MM stamp, so a pair straddling a minute change proves nothing.
  [ "$m1" = "$m2" ] && break
  [ "$attempt" -lt 3 ] || fail "could not get two refresh runs inside one minute"
  FIRST_OUT="$TMP_ROOT/run1.out.$attempt"
done

[ "$PRISTINE_PAGE" != "$(md5sum < "$DATA/cockpit-2.html")" ] || fail "refresh left the fixture page untouched (vacuous run)"
if [ "$attempt" -eq 1 ]; then
  grep -q 'LANES-ADDED: miko-new-thing' "$FIRST_OUT" || fail "first refresh did not add the new lane: $(cat "$FIRST_OUT")"
  grep -q 'Demo nieuw' "$DATA/cockpit-2.html" || fail "new lane card missing from the page"
fi
grep -q '^production serves ' "$SECOND_OUT" || fail "second refresh printed no production line: $(cat "$SECOND_OUT")"
grep -q 'LANES-ADDED' "$SECOND_OUT" && fail "second refresh added the lane again: $(cat "$SECOND_OUT")"
grep -q ' 0 cards updated, 0 moved, 0 boxes synced' "$SECOND_OUT" || fail "second refresh still changed cards: $(cat "$SECOND_OUT")"
[ "$snap1" = "$snap2" ] || fail "second refresh changed the page or card-data.json"
[ "$(grep -c 'data-wbs="I2:AUTO-NEW-THING"' "$DATA/cockpit-2.html")" -ge 1 ] || fail "auto-added card is missing"
[ "$(grep -o 'data-id="I2:AUTO-NEW-THING"' "$DATA/cockpit-2.html" | wc -l)" -eq 1 ] || fail "auto-added WBS box is missing or duplicated"
[ -e "$DATA/.refresh.lock" ] || fail "lock file not created under COCKPIT_DATA_DIR"
[ -z "$(find "$DATA" -name '*.tmp*' -print -quit)" ] || fail "a temp file was left next to the page"
pass "refresh-cockpit: second run changes nothing (page and card-data identical)"

# ---- COCKPIT_OUT: writes elsewhere, leaves the installed page alone, also idempotent ----
INSTALLED=$(snapshot)
cp "$DATA/card-data.json" "$TMP_ROOT/card-before.json"
attempt=0
while :; do
  attempt=$((attempt + 1))
  m1=$(minute)
  run_refresh COCKPIT_OUT="$TMP_ROOT/out-a.html" > /dev/null 2>&1 || fail "COCKPIT_OUT run A failed"
  run_refresh COCKPIT_OUT="$TMP_ROOT/out-b.html" > /dev/null 2>&1 || fail "COCKPIT_OUT run B failed"
  m2=$(minute)
  [ "$m1" = "$m2" ] && break
  [ "$attempt" -lt 3 ] || fail "could not get two COCKPIT_OUT runs inside one minute"
done
[ -s "$TMP_ROOT/out-a.html" ] || fail "COCKPIT_OUT wrote nothing"
cmp -s "$TMP_ROOT/out-a.html" "$TMP_ROOT/out-b.html" || fail "two COCKPIT_OUT runs differ"
[ "$INSTALLED" = "$(snapshot)" ] || fail "COCKPIT_OUT run touched the installed page or card-data.json"
cmp -s "$TMP_ROOT/card-before.json" "$DATA/card-data.json" || fail "COCKPIT_OUT run rewrote card-data.json"
pass "refresh-cockpit: COCKPIT_OUT leaves the installed page alone and is repeatable"

# ---- existing Doelen cards get one keyed switch each, and round-trip through the real answer reader ----
add_demo_card() { # <items-file> <item-id>
  printf 'captain-card %s %s\n' "$2" '{"action":true,"about":"The demo form is ready to check.","purpose":"We can finish after you confirm it.","steps":["Open https://demo.example.ts.net/forms signed in as the Demo admin and click \"Preview\". You should see the heading \"Form preview\"."],"expected":"The page shows the heading \"Form preview\"."}' >> "$1"
}
GOAL_HOME="$TMP_ROOT/goals-home"
mkdir -p "$GOAL_HOME/state" "$GOAL_HOME/data"
goal() { env -i PATH="$PATH" HOME="$TMP_ROOT/home" FM_HOME="$GOAL_HOME" bash "$ROOT/bin/fm-goal.sh" "$@"; }
printf '%s\n' \
  'item [id=check] [owner=main] [project=miko]: Ready' \
  'item [id=orphan] [owner=main]: No live task' \
  'item [id=live] [owner=main] [task=demo-goal-task]: Live task' \
  'item [id=dep] [owner=main] [after=live]: Unmet dependency' \
  'item [id=hold] [owner=main]: Blocked' \
  'item [id=wait] [owner=main]: Waiting' \
  'item [id=landed] [owner=main]: Landed' \
  'item [id=removed] [owner=main]: Dropped' \
  'item [id=decision] [owner=captain] [class=captain]: Decision' > "$TMP_ROOT/items-alpha"
add_demo_card "$TMP_ROOT/items-alpha" decision
printf 'item [id=check] [owner=main] [project=miko]: Paused goal step\n' > "$TMP_ROOT/items-beta"
for id in alpha beta; do
  goal start "$id" --title "Doel $id" --done-when 'demo complete' --named-by 'do this' \
    --plan plan.md --items-file "$TMP_ROOT/items-$id" >/dev/null || fail "could not start $id"
done
printf 'kind=ship\n' > "$GOAL_HOME/state/demo-goal-task.meta"
printf 'working [at=%s]: fixture live task\n' "$(date +%s)" > "$GOAL_HOME/state/demo-goal-task.status"
mark_alpha() { goal mark alpha "$@" >/dev/null || fail "could not mark alpha/$1 $2"; }
mark_alpha orphan running -- 'task missing'
mark_alpha live running -- 'task live'
mark_alpha hold blocked -- 'blocked'
mark_alpha wait waiting -- 'waiting'
mark_alpha landed 'done' -- 'landed via https://github.com/demo/repo/pull/1'
mark_alpha removed dropped -- 'dropped'
goal pause beta >/dev/null || fail 'could not pause beta'
python3 - "$DATA/cockpit-2.html" <<'PY'
from pathlib import Path
import sys
page = Path(sys.argv[1])
source = page.read_text()
source = source.replace('<p>Demo bovenaan</p>',
                        '<p data-cockpit-captain="alpha/decision">Decision</p>')
for wbs_id, item in [('I2:DEMO', 'check'), ('I5:EXTRA', 'orphan')]:
    end = source.index('</g>', source.index(f'<g data-id="{wbs_id}"'))
    slot = f'<text x="4" y="25" class="fm-goal-item-status" data-fm-goal-item="alpha/{item}"></text>'
    source = source[:end] + slot + source[end:]
page.write_text(source.replace('</body>', '''
<section><h2 id="doelen">Doelen</h2>
<div id="doel-alpha"><details><summary>Alpha</summary>Alpha steps</details></div>
<div id="doel-beta"><details><summary>Beta</summary>Beta steps</details></div>
</section></body>'''))
PY
preview="$TMP_ROOT/goals.html"
run_refresh COCKPIT_GOAL_HOME="$GOAL_HOME" COCKPIT_OUT="$preview" >/dev/null || fail 'goal-drive refresh failed'
python3 - "$preview" "$TMP_ROOT/toggles.result" <<'PY' || fail 'wrong goal-drive rendering'
import csv
from html.parser import HTMLParser
import json
from pathlib import Path
import sys
from xml.etree import ElementTree

page = Path(sys.argv[1]).read_text()
assert '1 van 2 doelen actief gedreven' in page
assert '[data-fm-goal-drive="off"], .fm-goal-kpi-off { filter: grayscale(1); }' in page
kpi_start = page.index('<ul id="fm-goal-kpis"')
kpis = ElementTree.fromstring(page[kpi_start:page.index('</ul>', kpi_start) + len('</ul>')])
assert len(kpis) == 2
alpha, beta = kpis
assert alpha[0].text == 'Doel alpha' and alpha[0].get('href') == '#doel-alpha'
assert [metric.text for metric in alpha.findall('.//span[@data-fm-goal-status]')] == ['1/9 Klaar', '2 Kan starten', '1 Bezig', '3 Wacht', '1 Aan jou']
assert not alpha.get('class')
assert beta[0].text == 'Doel beta' and beta.get('class') == 'fm-goal-kpi-off'
assert [metric.text for metric in beta.findall('.//span[@data-fm-goal-status]')] == ['0/1 Klaar', '0 Kan starten', '0 Bezig', '1 Wacht', '0 Aan jou']
assert 'wordt gedreven' in page and '>uit</span>' in page
assert 'Alpha steps' in page and 'Beta steps' in page

class Switches(HTMLParser):
    def __init__(self):
        super().__init__()
        self.states, self.answers = {}, {}
        self.labels, self.legend = [], {}
        self.status = self.key = None

    def handle_starttag(self, tag, attrs):
        a = dict(attrs)
        if 'data-fm-goal-status' in a and (tag == 'li' or a.get('class') == 'fm-goal-item-status'):
            self.status = (tag, a.get('data-fm-goal-item'), a['data-fm-goal-status'])
            self.text = []
        if tag == 'div' and a.get('id') in ('doel-alpha', 'doel-beta'):
            self.states[a['id']] = a['data-fm-goal-drive']
        if tag == 'form':
            self.key = a.get('data-lavish-question')
            if self.key and self.key.startswith('goal.drive.'):
                assert a['onsubmit'] == f"return mikoSend(event,'{self.key}')"
        if tag == 'input' and a.get('name') == 'a' and self.key and self.key.startswith('goal.drive.'):
            self.answers[self.key] = a['value']

    def handle_data(self, data):
        if self.status:
            self.text.append(data)

    def handle_endtag(self, tag):
        if self.status and self.status[0] == tag:
            _, item, state = self.status
            if tag == 'li':
                self.legend.setdefault(state, ''.join(self.text))
            else:
                self.labels.append((tag, item, state, ''.join(self.text)))
            self.status = None
        if tag == 'form':
            self.key = None

switches = Switches()
switches.feed(page)
assert switches.states == {'doel-alpha': 'on', 'doel-beta': 'off'}
assert set(switches.answers.values()) == {'pause alpha', 'resume beta'}
assert switches.legend == {
    'done': 'Klaar 1', 'running': 'Bezig 1', 'startable': 'Kan starten 2',
    'waiting': 'Wacht 4', 'open-captain': 'Aan jou 1', 'dropped': 'Vervallen 1',
}, switches.legend
for item in ('check', 'orphan'):
    assert ('text', f'alpha/{item}', 'startable', 'Kan starten') in switches.labels
    assert switches.labels.count(('span', f'alpha/{item}', 'startable', 'Kan starten')) == 2
assert '<strong>10</strong> taken' in page and 'conic-gradient(' in page
# Lavish TOON preserves quoted context JSON with backslash escapes, not doubled quotes.
with open(sys.argv[2], 'w') as result:
    result.write('session:\n  file: /cockpit.html\n  status: feedback\nprompts[2]{tag,text,prompt}:\n')
    writer = csv.writer(result, quoting=csv.QUOTE_ALL, escapechar='\\', doublequote=False, lineterminator='\n')
    for key, answer in switches.answers.items():
        result.write('  ')
        writer.writerow(['choice', answer, 'Context data: ' + json.dumps({'question': key, 'answer': answer})])
PY
cp "$preview" "$TMP_ROOT/goals-before.html"
python3 -I "$TOOLS/goal_drive.py" --truth "$preview.truth.json" --page "$preview" || fail 'truth rebuild failed'
cmp -s "$preview" "$TMP_ROOT/goals-before.html" || fail 'rebuild duplicated or changed goal controls'
# Include beta in the cache to check that the live OFF switch wins.
pace_file="$GOAL_HOME/state/goal-pace.json"
write_pace() {
  goal export | jq -e --argjson at "$(($(date +%s) - $1))" --argjson idle "$2" '
    {schema:"fm-goal-pace.v1", generated_epoch:$at, goals:[.goals[] |
      {id, started_epoch, drive_revision, running_by_home:{main:1, mate:1},
       startable_idle:[{id:"check"}], merge_after_ready:[{id:"orphan"}],
       waiting_by_kind:{fleet:{count:2}, pr:{count:1}}, idle_minutes:$idle}]}' > "$pace_file"
}
pace_preview="$TMP_ROOT/pace.html"
refresh_pace() { run_refresh COCKPIT_GOAL_HOME="$GOAL_HOME" COCKPIT_OUT="$pace_preview" >/dev/null; }
for minutes in 10 11; do
  write_pace 0 "$minutes" || fail 'could not write pace fixture'
  refresh_pace || fail 'fresh pace refresh failed'
  python3 - "$pace_preview" "$minutes" <<'PY' || fail 'incorrect pace marker or warning'
from pathlib import Path
import re
import sys
from xml.etree import ElementTree

page = Path(sys.argv[1]).read_text()
minutes = int(sys.argv[2])
rows = ElementTree.fromstring(re.search(r'<ul id="fm-goal-kpis".*?</ul>', page, re.S)[0])
markers = rows.findall('.//span[@class="fm-goal-pace"]')
assert len(markers) == 1 and rows[0].find('.//span[@class="fm-goal-pace"]') is markers[0]
assert rows[1].find('.//span[@class="fm-goal-pace"]') is None
card = re.search(r'<div id="doel-alpha"[^>]*>.*?<details', page, re.S)[0]
card_marker = ElementTree.fromstring(re.search(r'<p [^>]*class="fm-goal-pace".*?</p>', card)[0])
for marker in (markers[0], card_marker):
    assert ''.join(marker.itertext()) == f'Tempo: 2 actief · 2 stil ({minutes}m) · 3 wacht'
    assert marker[1].get('class') == ('fm-goal-pace-warning' if minutes > 10 else None)
assert page.count('class="fm-goal-pace"') == 2, 'extra marker, including possible OFF card leak'
PY
done
# A later sync only moves the pace sample; the published page stays verified until the world changes.
write_pace 0 25 || fail 'could not write newer pace fixture'
run_refresh COCKPIT_GOAL_HOME="$GOAL_HOME" COCKPIT_OUT="$TMP_ROOT/newer-pace.html" >/dev/null || fail 'newer pace refresh failed'
if cmp -s "$pace_preview.truth.json" "$TMP_ROOT/newer-pace.html.truth.json"; then fail 'newer pace sample did not reach the truth'; fi
bash "$TOOLS/cockpit-sync.sh" --verify-page "$pace_preview" --out "$TMP_ROOT/newer-pace.html.truth.json" > "$TMP_ROOT/newer-pace.out" \
  || fail "a newer pace sample alone made the published page stale: $(cat "$TMP_ROOT/newer-pace.out")"
pass 'cockpit goal pace: a newer pace sample alone does not fail the published page'
cp "$pace_preview" "$TMP_ROOT/previous-pace.html"
write_pace 3600 11 || fail 'could not write stale pace fixture'
refresh_pace || fail 'stale pace refresh failed'
cmp -s "$preview.truth.json" "$pace_preview.truth.json" || fail 'stale legacy pace changes truth versus absent pace'
bash "$TOOLS/cockpit-sync.sh" --verify-page "$pace_preview" --out "$pace_preview.truth.json" >/dev/null \
  || fail 'freshly built page with stale pace did not verify'
if bash "$TOOLS/cockpit-sync.sh" --verify-page "$TMP_ROOT/previous-pace.html" \
  --out "$pace_preview.truth.json" > "$TMP_ROOT/stale-pace.out"; then
  fail 'a stale card pace marker passed verification'
fi
grep -Fq 'unexpected pace marker: fm-goal-pace-alpha' "$TMP_ROOT/stale-pace.out" || fail 'stale card pace not reported'
python3 -I "$TOOLS/goal_drive.py" --truth "$pace_preview.truth.json" --page "$TMP_ROOT/previous-pace.html" \
  || fail 'could not rebuild a page with stale pace'
bash "$TOOLS/cockpit-sync.sh" --verify-page "$TMP_ROOT/previous-pace.html" --out "$pace_preview.truth.json" >/dev/null \
  || fail 'rebuild retained stale pace'
printf '%s\n' '{not JSON' > "$pace_file"
refresh_pace || fail 'bad pace refresh failed'
jq -e '[.goals[] | select(has("pace"))] == [] and
  (.goals[] | select(.id == "alpha") | .drive_ready == {total:8})' "$pace_preview.truth.json" >/dev/null \
  || fail 'broken pace must not show tempo or checked ON readiness'
pass 'cockpit goal pace: fresh sample on KPI and ON card, warning after 10m; OFF, absent, stale and bad samples stay quiet'

# Use the real sampler and sync on a mixed-home goal, with no dispatch or forge fixtures.
ready_home="$TMP_ROOT/ready-home"
ready_mate="$TMP_ROOT/ready-mate"
ready_env() { env -i PATH="$PATH" HOME="$TMP_ROOT/home" FM_HOME="$ready_home" "$@"; }
ready_goal() { ready_env bash "$ROOT/bin/fm-goal.sh" "$@"; }
ready_truth="$TMP_ROOT/readiness.json"
ready_page="$TMP_ROOT/readiness.html"
ready_sync() {
  ready_env bash "$TOOLS/cockpit-sync.sh" --goal-home "$ready_home" --out "$ready_truth" >/dev/null &&
    python3 -I "$TOOLS/goal_drive.py" --truth "$ready_truth" --page "$ready_page"
}
mkdir -p "$ready_home/state" "$ready_mate/state" "$ready_home/data" "$ready_mate/data"
printf 'mate\n' > "$ready_mate/.fm-secondmate-home"
printf '%s\n' "- mate - Lab mate (home: $ready_mate; scope: test; projects: ; added 2026-11-27)" > "$ready_home/data/secondmates.md"
for task in one two three same; do
  mkdir -p "$ready_home/data/$task"
  printf 'Local instructions\n' > "$ready_home/data/$task/brief.md"
done
mkdir -p "$ready_mate/data/four"
printf 'Mate instructions\n' > "$ready_mate/data/four/brief.md"
printf '%s\n' \
  'item [id=one] [owner=main] [task=one]: One' \
  'item [id=two] [owner=main] [task=two]: Two' \
  'item [id=three] [owner=main] [brief-source=three]: Three' \
  'item [id=four] [owner=mate] [task=four]: Four' \
  'item [id=five] [owner=mate] [task=same]: Five' \
  'item [id=sign] [owner=captain] [class=captain]: Approve' > "$TMP_ROOT/ready-mixed"
printf 'item [id=ghost] [owner=unknown] [task=same]: Unknown owner\n' > "$TMP_ROOT/ready-unknown"
printf 'item [id=sign] [owner=captain] [class=captain]: Review\n' > "$TMP_ROOT/ready-captain"
add_demo_card "$TMP_ROOT/ready-mixed" sign
add_demo_card "$TMP_ROOT/ready-captain" sign
for fixture in mixed unknown captain; do
  ready_goal start "$fixture" --title "Doel $fixture" --done-when 'demo complete' --named-by 'do this' \
    --plan plan.md --items-file "$TMP_ROOT/ready-$fixture" >/dev/null || fail "could not start readiness goal $fixture"
done
printf '<!doctype html><meta name="viewport" content="width=device-width, initial-scale=1"><h2 id="doelen">Doelen</h2>\n' > "$ready_page"
ready_unchanged() {
  find "$ready_home" "$ready_mate" -print | sort
  find "$ready_home" "$ready_mate" -type f -exec cksum {} + | sort
}
ready_assert() {
  jq -e --arg id "$1" --argjson expected "$2" '.goals[] | select(.id == $id) | .drive_ready == $expected' \
    "$ready_truth" >/dev/null || fail "wrong readiness truth for $1: expected $2"
}
ready_4of5='{"ready":4,"total":5,"unknown":0}'
before_ready=$(ready_unchanged)
ready_sync || fail 'missing-sample projection failed'
ready_assert mixed "$ready_4of5"
[ "$before_ready" = "$(ready_unchanged)" ] || fail 'missing-sample refresh changed owner state or data'
ready_env bash "$ROOT/bin/fm-goal-pace.sh" >/dev/null || fail 'real readiness sample failed'
ready_sample="$ready_home/state/goal-pace.json"
jq -e '.goals[] | select(.id == "mixed") | .drive_ready | .ready == 4 and .total == 5 and .unknown == 0' \
  "$ready_sample" >/dev/null || fail 'pace did not sample mixed-home 4/5'
before_ready=$(ready_unchanged)
ready_sync || fail 'fresh-sample refresh failed'
ready_assert mixed "$ready_4of5"
ready_assert unknown '{"ready":0,"total":1,"unknown":1}'
ready_assert captain '{"total":0}'
[ "$before_ready" = "$(ready_unchanged)" ] || fail 'ready refresh changed owner state or data'
python3 - "$ready_page" <<'PY' || fail 'wrong readiness KPI labels'
from pathlib import Path
from xml.etree import ElementTree
import re
import sys
page = Path(sys.argv[1]).read_text()
rows = ElementTree.fromstring(re.search(r'<ul id="fm-goal-kpis".*?</ul>', page, re.S)[0])
labels = {row[0].get('href'): row.find('.//span[@class="fm-goal-readiness"]').text for row in rows}
assert labels == {'#doel-mixed': 'Instructies klaar: 4/5',
                  '#doel-unknown': 'Instructies klaar: 0/1 · 1 niet gecontroleerd',
                  '#doel-captain': 'Geen crewtaken'}, labels
PY
# An owner data directory can disappear while the item definition stays the same.
mv "$ready_mate/data" "$ready_mate/data.unavailable"
ready_sync || fail 'unavailable owner-data refresh failed'
ready_assert mixed '{"total":5}'
mv "$ready_mate/data.unavailable" "$ready_mate/data"
# Counts do not change, so only the item revision can reject this sample.
printf 'spec four {"section":"Plan §2","scope":"Review a narrower scope","evidence":"Sample result"}\n' >> "$TMP_ROOT/ready-mixed"
ready_goal edit mixed --items-file "$TMP_ROOT/ready-mixed" >/dev/null || fail 'readiness edit failed'
ready_sync || fail 'post-edit refresh failed'
ready_assert mixed '{"total":5}'
grep -Fq '>Instructies: niet gecontroleerd</span>' "$ready_page" || fail 'stale edit still looks checked'
ready_env "FM_GOAL_PACE_NOW_EPOCH=$(($(date +%s) - 601))" bash "$ROOT/bin/fm-goal-pace.sh" >/dev/null \
  || fail 'old readiness sample failed'
ready_sync || fail 'old-sample refresh failed'
ready_assert mixed '{"total":5}'
ready_goal pause mixed >/dev/null || fail 'could not switch readiness goal OFF'
before_ready=$(ready_unchanged)
ready_sync || fail 'OFF readiness projection failed'
ready_assert mixed "$ready_4of5"
[ "$before_ready" = "$(ready_unchanged)" ] || fail 'OFF refresh changed owner state or data'
pass 'cockpit readiness: mixed-home 4/5, OFF and missing projection, stale edit and age, unknown owner and no crew items; refresh read-only'

goal apply-drive-answer "$TMP_ROOT/toggles.result" >/dev/null || fail 'apply rejected cockpit answer capture'
goal export | jq -e '([.goals[] | select(.driven) | .id] == ["beta"])' >/dev/null || fail 'both keyed answers were not applied'
python3 -I - "$preview" "$TMP_ROOT/swapped-link.html" <<'PY' || fail 'could not swap linked Kanban card'
from pathlib import Path
import sys
src, out = map(Path, sys.argv[1:])
page = original = src.read_text()
page = page.replace('class="kb-card" data-wbs="I2:DEMO"', 'class="kb-card" data-wbs="I5:EXTRA"', 1)
assert page != original
out.write_text(page)
PY
if bash "$TOOLS/cockpit-sync.sh" --verify-page "$TMP_ROOT/swapped-link.html" --out "$preview.truth.json" > "$TMP_ROOT/swapped.out"; then
  fail 'a Kanban card linked to the wrong WBS box passed'
fi
grep -q 'Kanban card does not match WBS box I5:EXTRA' "$TMP_ROOT/swapped.out" || fail "$(cat "$TMP_ROOT/swapped.out")"
pass 'cockpit goal status: six aggregate counts and shared WBS/rich/mini labels from verified truth, stable rebuild'
pass 'cockpit verify: a Kanban card cannot claim a different item from its linked WBS box'
pass 'cockpit goal switches: grey off card, 1-of-2 KPI and both keyed answers applied'
pass 'cockpit goal KPI lines: verified counts include dropped in the total; paused goal is grey'

# ---- a page can show just one goal from the shared home ----
printf '%s\n' '<h2 id="doelen">Doelen</h2><div id="doel-alpha">Alpha steps</div>' \
  '<span class="fm-goal-item-status" data-fm-goal-item="alpha/check"></span>' \
  '<span class="fm-goal-item-status" data-fm-goal-item="beta/check"></span>' > "$preview"
python3 -I "$TOOLS/goal_drive.py" --goal-home "$GOAL_HOME" --page "$preview" --goal-id alpha || fail 'filtered goal-drive refresh failed'
grep -Fq 'id="doel-alpha" data-fm-goal-drive="off"' "$preview" || fail 'allowed card was not patched'
grep -Fq 'value="resume alpha"' "$preview" || fail 'allowed goal switch was not rendered'
if grep -Eq 'value="(pause|resume) beta"' "$preview"; then
  fail 'excluded goal switch was rendered'
fi
grep -Fq '0 van 1 doelen actief gedreven' "$preview" || fail 'drive KPI included the excluded goal'
grep -Fq '<strong>9</strong> taken' "$preview" || fail 'item KPI included the excluded goal'
grep -Fq 'data-fm-goal-item="alpha/check" data-fm-goal-status="waiting"' "$preview" || fail 'paused item still startable'
grep -Fq 'data-fm-goal-item="beta/check"></span>' "$preview" || fail 'excluded item label was rendered'
pass 'cockpit goal allowlist: excluded goal affects neither KPI nor item labels'
python3 -I "$TOOLS/goal_drive.py" --goal-home "$GOAL_HOME" --page "$preview" --goal-id unknown || fail 'empty selection refresh failed'
grep -Fq '<strong>0</strong> taken' "$preview" || fail 'item KPI did not render zero'
grep -Fq 'data-fm-goal-item="alpha/check"></span>' "$preview" || fail 'stale item label survived new filter'
if grep -Fq 'conic-gradient(' "$preview"; then fail 'empty ring has a segment'; fi
pass 'cockpit empty goal selection: zero total, neutral ring, no stale labels'

# ---- paths come from the environment: no MIKO_WORKTREE is a clear failure, not a stray path ----
if env -i PATH="$FAKEBIN:$PATH" HOME="$TMP_ROOT/home" TMPDIR="$SCRATCH" FM_HOME="$FM_FIX" COCKPIT_DATA_DIR="$DATA" \
  bash "$TOOLS/refresh-cockpit.sh" > "$TMP_ROOT/nowt.out" 2>&1; then
  fail "refresh ran without MIKO_WORKTREE"
fi
grep -q 'MIKO_WORKTREE' "$TMP_ROOT/nowt.out" || fail "missing-worktree message does not name MIKO_WORKTREE: $(cat "$TMP_ROOT/nowt.out")"
pass "refresh-cockpit: refuses to run without MIKO_WORKTREE"

# ---- kanban-from-wbs.py: feeding its output back in changes nothing ----
git -C "$WORK" show origin/main:apps/portal/registers/prod-gate.json > "$TMP_ROOT/prod-gate.json"
git -C "$WORK" show origin/main:apps/portal/registers/portal-states.json > "$TMP_ROOT/portal-states.json"
build_page > "$TMP_ROOT/kb-src.html"
python3 -I "$TOOLS/kanban-from-wbs.py" "$TMP_ROOT/kb-src.html" "$TMP_ROOT/kb-1.html" 08:00 "$TMP_ROOT/prod-gate.json" "$TMP_ROOT/portal-states.json" \
  > "$TMP_ROOT/kb-1.out" 2>&1 || fail "kanban-from-wbs first run failed: $(cat "$TMP_ROOT/kb-1.out")"
python3 -I "$TOOLS/kanban-from-wbs.py" "$TMP_ROOT/kb-1.html" "$TMP_ROOT/kb-2.html" 08:00 "$TMP_ROOT/prod-gate.json" "$TMP_ROOT/portal-states.json" \
  > "$TMP_ROOT/kb-2.out" 2>&1 || fail "kanban-from-wbs second run failed: $(cat "$TMP_ROOT/kb-2.out")"
! cmp -s "$TMP_ROOT/kb-src.html" "$TMP_ROOT/kb-1.html" || fail "kanban-from-wbs left the page unchanged (vacuous run)"
grep -q 'kb-mini' "$TMP_ROOT/kb-1.html" || fail "kanban-from-wbs produced no WBS cards"
cmp -s "$TMP_ROOT/kb-1.html" "$TMP_ROOT/kb-2.html" || fail "kanban-from-wbs second run changed the page"
cmp -s "$TMP_ROOT/kb-1.out" "$TMP_ROOT/kb-2.out" || fail "kanban-from-wbs summary changed on the second run"
pass "kanban-from-wbs: second run changes nothing"

# The existing refresh timer also publishes the opt-in hourly scoreboard.
python3 - "$TMP_ROOT" <<'PY'
import json
from pathlib import Path
import sys
root = Path(sys.argv[1])
source = root/'score-source'
for name in ('inbox', 'pending'):
    (source/name).mkdir(parents=True)
transcript = source/'session.jsonl'
transcript.write_text('')
(root/'score-config.json').write_text(json.dumps({
    'read_only_home': str(source), 'transcripts': [str(transcript)],
    'inbox': str(source/'inbox'), 'pending_replies': str(source/'pending'),
    'task_id': 'demo', 'repo': 'demo/repo', 'goal_status': []}))
PY
printf '#!/usr/bin/env bash\nprintf "count\\t0\\n"\n' > "$FAKEBIN/gh-axi"
chmod +x "$FAKEBIN/gh-axi"
run_refresh COCKPIT_GOAL_HOME="$GOAL_HOME" COCKPIT_SCOREBOARD_CONFIG="$TMP_ROOT/score-config.json" > "$TMP_ROOT/score-refresh.out" 2>&1 \
  || fail "scoreboard refresh failed: $(cat "$TMP_ROOT/score-refresh.out")"
[ -s "$DATA/secondmate-scoreboard.json" ] || fail "scoreboard snapshot missing"
grep -q 'id="secondmate-scoreboard"' "$DATA/cockpit-2.html" || fail "scoreboard table not rendered"
pass "refresh-cockpit: publishes configured hourly scoreboard"

# ---- goal_drive.py: the fixed-card rebuild keeps the host's answer handler ----
# A host answer handler inside the old decision section must survive the rebuild; without it every kept form
# falls through to a plain GET submit that drops Lavish's artifact_load_token ("artifact load is no longer current").
python3 -I - "$ROOT/tools/cockpit" > "$TMP_ROOT/host-script.out" 2>&1 <<'PY' || fail "host answer script dropped: $(<"$TMP_ROOT/host-script.out")"
import sys
sys.path.insert(0, sys.argv[1])
import goal_drive
page = ('<html><head></head><body><section id="beslissingen"><h2>old</h2>'
        '<form data-lavish-question="q-one" onsubmit="return hostSend(event,\'q-one\')"><button>Send</button></form>'
        '<form id="ververs-knop" data-lavish-question="miko-board-refresh" onsubmit="return hostSend(event,\'miko-board-refresh\')"></form>'
        '<script>function hostSend(e,q){e.preventDefault();return false}</script></section><main>rest</main></body></html>')
row = {'key': 'q-one', 'aliases': [], 'type': 'vraag', 'missing': [], 'about': 'Why', 'goal_links': {},
       'title': 'Question one', 'question': 'Question one', 'options': [{'value': 'a', 'label': 'A', 'detail': 'Do A'}],
       'recommendation': 'a', 'group': ''}
truth = {'goals': [], 'section1': {'must': [row]}}
out = goal_drive.render_captain_steps(page, truth)
assert out.count('function hostSend') == 1, 'host script missing or duplicated'
assert out.count('data-lavish-question="q-one"') == 1 and 'id="ververs-knop"' in out, 'forms not kept'
assert out.index('class="fm-captain"') < out.index('function hostSend') < out.index('<main>'), 'script out of place'
assert '<h2>old</h2>' not in out, 'old section kept'
assert goal_drive.render_captain_steps(out, truth).count('function hostSend') == 1, 'second rebuild lost or duplicated it'
PY
pass 'goal_drive: host answer script in the old decision section is kept once across rebuilds'

# ---- cockpit-sync.py: reality beats marks, the captain's list is exact, and a built page is checked ----
if ! command -v tasks-axi >/dev/null 2>&1; then
  echo "skip: cockpit-sync needs tasks-axi"
  echo "all cockpit-tools tests passed"
  exit 0
fi
SYNC_HOME="$TMP_ROOT/sync-home"
SYNC_BIN="$TMP_ROOT/syncbin"
TRUTH="$TMP_ROOT/truth.json"
mkdir -p "$SYNC_HOME/state" "$SYNC_HOME/data" "$SYNC_BIN"
printf '## In flight\n\n## Queued\n\n## Done\n' > "$SYNC_HOME/data/backlog.md"
in_sync_home() { env -u FM_TASK_ID -u FM_STATE_OVERRIDE -u FM_DATA_OVERRIDE -u FM_ROOT_OVERRIDE -u FM_CONFIG_OVERRIDE FM_HOME="$SYNC_HOME" "$@"; }
cat > "$SYNC_BIN/gh" <<'EOF'
#!/usr/bin/env bash
[ -z "${FAKE_GH_DOWN:-}" ] || { echo "fake gh: offline" >&2; exit 1; }
printf '%s\n' '{"data":{"p0":{"pullRequest":{"state":"MERGED","isDraft":false,"mergeable":"UNKNOWN","commits":{"nodes":[]}}}}}'
EOF
# the fake crew state answers from state/<task>.fake
cat > "$SYNC_BIN/crew-state" <<'EOF'
#!/usr/bin/env bash
printf 'state: %s · source: none · fixture\n' "$(cat "$FM_HOME/state/$1.fake")"
EOF
chmod +x "$SYNC_BIN/gh" "$SYNC_BIN/crew-state"
printf '%s\n' \
  'item [id=build] [owner=main] [task=demo-build]: Build it - Record context stays in the WBS and Kanban' \
  'item [id=ship] [owner=main] [task=demo-ship]: Ship it - Full delivery notes' \
  'item [id=follow] [owner=main] [after=ship]: Follow up' \
  'item [id=parked] [owner=main] [task=demo-parked]: Parked worker' \
  'item [id=blocked] [owner=main] [task=demo-blocked] [after=ship]: Blocked worker after ship' \
  'item [id=deciding] [owner=main] [task=demo-asker]: Needs a decision' \
  'item [id=resolved] [owner=main] [task=demo-resolved]: Decision resolved' \
  'item [id=sign] [owner=captain] [class=captain]: Sign the demo form' \
  'item [id=signed] [owner=main] [after=sign]: After signing' \
  'item [id=asked] [owner=captain] [class=captain] [task=demo-answered]: Answered already' \
  'item [id=drop] [owner=main]: Dropped step' > "$TMP_ROOT/items-sync"
add_demo_card "$TMP_ROOT/items-sync" sign
add_demo_card "$TMP_ROOT/items-sync" asked
in_sync_home bash "$ROOT/bin/fm-goal.sh" start gamma --title 'Doel gamma' --done-when 'demo complete' \
  --named-by 'do this' --plan plan.md --items-file "$TMP_ROOT/items-sync" >/dev/null || fail 'could not start gamma'
in_sync_home bash "$ROOT/bin/fm-goal.sh" mark gamma build running -- 'worker started' >/dev/null || fail 'mark build'
in_sync_home bash "$ROOT/bin/fm-goal.sh" mark gamma ship waiting -- 'waiting for merge' >/dev/null || fail 'mark ship'
in_sync_home bash "$ROOT/bin/fm-goal.sh" mark gamma drop dropped -- 'not needed' >/dev/null || fail 'mark dropped'
printf '%s\n' 'kind=ship' 'pr=https://github.com/demo/repo/pull/7' 'goal_item_title=Release <demo> & verify' \
  > "$SYNC_HOME/state/demo-ship.meta"
printf 'done [at=1]: PR https://github.com/demo/repo/pull/7\n' > "$SYNC_HOME/state/demo-ship.status"
printf 'done\n' > "$SYNC_HOME/state/demo-ship.fake"
for task in parked blocked resolved; do
  printf 'kind=ship\n' > "$SYNC_HOME/state/demo-$task.meta"
done
printf 'parked\n' > "$SYNC_HOME/state/demo-parked.fake"
printf 'blocked\n' > "$SYNC_HOME/state/demo-blocked.fake"
printf 'unknown\n' > "$SYNC_HOME/state/demo-asker.fake"
printf 'unknown\n' > "$SYNC_HOME/state/demo-resolved.fake"
printf '%s\n' 'needs-decision [key=demo-closed] [at=1]: question' \
  'resolved [key=demo-closed] [at=2]: answered' > "$SYNC_HOME/state/demo-resolved.status"
printf '%s\n' '{"schema":"fm-captain-question.v1","close":"done","about":"The demo needs one colour.","purpose":"The page can then be finished.","question":"Which colour?\nCheck the result on the demo.","options":[{"value":"blue","label":"Blue","detail":"The page turns blue."},{"value":"green","label":"Green","detail":"The page turns green."}],"recommendation":"blue"}' > "$TMP_ROOT/ctx.json"
hold_clock=$(python3 -I -c 'import datetime as d; print((d.datetime.now(d.timezone.utc) - d.timedelta(days=5)).strftime("%Y-%m-%dT%H:%M:%SZ"))')
in_sync_home env FM_CAPTAIN_HOLD_NOW="$hold_clock" bash "$ROOT/bin/fm-captain-hold.sh" hold demo-colour \
  --title 'Pick a colour' --category captain-only-fact --reason 'Pick a colour.' \
  --context-file "$TMP_ROOT/ctx.json" >/dev/null || fail 'could not hold demo-colour'
in_sync_home bash "$ROOT/bin/fm-captain-hold.sh" hold demo-answered --title 'Answered call' --category captain-only-fact \
  --reason 'Already decided.' --context-file "$TMP_ROOT/ctx.json" >/dev/null || fail 'could not hold demo-answered'
printf 'yes\n' > "$TMP_ROOT/decision.txt"
in_sync_home bash "$ROOT/bin/fm-captain-hold.sh" answer demo-answered --decision-file "$TMP_ROOT/decision.txt" >/dev/null \
  || fail 'could not answer demo-answered'
# one open key relayed for the answered call, one resolved key, one internal ask, one echo of the open hold
printf 'kind=ship\n' > "$SYNC_HOME/state/demo-asker.meta"
printf '%s\n' 'needs-decision [key=captain-hold-demo-answered-1] [at=1]: still logged as open' \
  'needs-decision [key=demo-old] [at=2]: old question' 'resolved [key=demo-old] [at=3]: answered' \
  'needs-decision [key=plan-review-ready] [at=4]: internal ask' \
  'needs-decision [key=captain-hold-demo-colour-1] [at=5]: relayed colour question' \
  'working [at=6]: continuing unrelated work without resolving the question' \
  > "$SYNC_HOME/state/demo-asker.status"

sync() { # sync [extra args]
  in_sync_home env PATH="$SYNC_BIN:$PATH" COCKPIT_CREW_STATE_BIN="$SYNC_BIN/crew-state" \
    bash "$TOOLS/cockpit-sync.sh" --goal-home "$SYNC_HOME" --out "$TRUTH" "$@"
}
sync --captain-waiting > "$TMP_ROOT/waiting.out" || fail 'audit before sync failed'
grep -Fxq $'MISSING\thold\tdemo-colour' "$TMP_ROOT/waiting.out" || fail 'missing hold was not detected'
grep -Fxq $'MISSING\tdecision\tdemo-asker/captain-hold-demo-colour-1' "$TMP_ROOT/waiting.out" \
  || fail 'missing relayed decision was not detected'
sync > "$TMP_ROOT/sync1.out" 2>&1 || fail "sync failed: $(cat "$TMP_ROOT/sync1.out")"
sync --captain-waiting > "$TMP_ROOT/waiting.out" || fail 'audit after sync failed'
grep -Fxq $'on-cockpit\thold\tdemo-colour' "$TMP_ROOT/waiting.out" || fail 'present hold was not detected'
grep -Fxq $'on-cockpit\tdecision\tdemo-asker/captain-hold-demo-colour-1' "$TMP_ROOT/waiting.out" \
  || fail 'present relayed decision was not detected'
if grep -Fq 'demo-old' "$TMP_ROOT/waiting.out"; then fail 'resolved decision was audited'; fi
python3 -I - "$TRUTH" <<'PY' || fail "truth is wrong: $(cat "$TRUTH")"
import json, sys
t = json.load(open(sys.argv[1]))
items = {i['id']: i for i in t['goals'][0]['items']}
assert items['build']['status'] == 'startable' and items['build']['mark'] == 'running'
assert items['ship']['status'] == 'done' and items['ship']['pr']['state'] == 'merged'
assert items['follow']['status'] == 'startable', items['follow']
for item, state in [('parked', 'parked'), ('blocked', 'blocked'), ('deciding', 'unknown')]:
    assert items[item]['task_state'] == state and items[item]['status'] == 'waiting', items[item]
assert items['resolved']['status'] == 'startable', items['resolved']
kinds = {(m['key'], m['kind']) for m in t['mismatches']}
assert ('gamma/build', 'running-no-live-task') in kinds, kinds
assert ('gamma/ship', 'pr-merged-not-marked') in kinds, kinds
assert ('captain-hold-demo-answered-1', 'stale-decision-key') in kinds, kinds
must = {e['key']: e for e in t['section1']['must']}
can = {e['key']: e for e in t['section1']['can']}
assert set(must) == {'gamma/sign'}, must
assert set(can) == {'demo-colour'}, can
assert can['demo-colour']['recommendation'] == 'blue' and len(can['demo-colour']['options']) == 2
assert can['demo-colour']['question'] == 'Which colour? Check the result on the demo.'
assert 'closes as not needed on ' in can['demo-colour']['about'], can['demo-colour']
assert t['section1']['later'] == []
assert ('gamma/asked', 'answered-not-marked') in kinds, kinds
assert ('plan-review-ready', 'unrouted-decision-key') in kinds, kinds
assert 'captain-hold-demo-colour-1' in can['demo-colour']['aliases']
assert not any(key.startswith('demo-old') for key, _ in kinds), kinds
PY
pass 'cockpit sync: stale running mark, merged PR still waiting, answered question and open captain items are all found'
pass 'cockpit sync: parked, blocked and undecided tasks wait; resolved and eligible items can start'
cp "$TRUTH" "$TMP_ROOT/truth.first"
sync > "$TMP_ROOT/sync2.out" 2>&1 || fail "second sync failed: $(cat "$TMP_ROOT/sync2.out")"
cmp -s "$TMP_ROOT/truth.first" "$TRUTH" || fail 'second sync changed the truth file'
grep -q 'truth unchanged' "$TMP_ROOT/sync2.out" || fail "second sync did not report unchanged: $(cat "$TMP_ROOT/sync2.out")"
pass 'cockpit sync: a second run changes nothing'

# The verify step fails loudly on record defects, with a short ordered fix list, and an answered or resolved key never renders.
DEFECT_PAGE="$TMP_ROOT/defect-page.html"
printf '%s\n' '<section id="captain-door"></section><h2 id="doelen">Doelen</h2>' > "$DEFECT_PAGE"
python3 -I "$TOOLS/goal_drive.py" --truth "$TRUTH" --page "$DEFECT_PAGE" || fail 'defect fixture did not render'
if sync --verify-page "$DEFECT_PAGE" > "$TMP_ROOT/defects.out" 2>&1; then fail 'verify passed a world with record defects'; fi
python3 -I - "$TMP_ROOT/defects.out" <<'PY' || fail "defect list is wrong: $(cat "$TMP_ROOT/defects.out")"
import re, sys
lines = [l for l in open(sys.argv[1]).read().splitlines() if l.startswith('DEFECT ')]
kinds = [re.match(r'DEFECT \d+\. (\S+) x\d+:', l)[1] for l in lines]
assert kinds == ['answered-not-marked', 'unrouted-decision-key', 'stale-decision-key'], kinds
assert 'owner: captain (goal gamma)' in lines[0] and 'fix: bin/fm-goal.sh mark' in lines[0], lines[0]
assert 'owner: home main' in lines[1] and 'plan-review-ready' in lines[1], lines[1]
assert 'owner: task demo-asker' in lines[2] and 'resolved [key=KEY]' in lines[2], lines[2]
PY
jq -e '[.section1[][] | .key, .aliases[]] | any(. == "demo-old" or . == "captain-hold-demo-answered-1" or . == "demo-answered") | not' "$TRUTH" >/dev/null \
  || fail 'an answered or resolved key was rendered'
sync --captain-waiting > "$TMP_ROOT/waiting.out" || fail 'audit failed'
if grep -Fq 'captain-hold-demo-answered-1' "$TMP_ROOT/waiting.out"; then fail 'a stale key was listed as missing from the cockpit'; fi
grep -Fxq $'MISSING\tdecision\tdemo-asker/plan-review-ready' "$TMP_ROOT/waiting.out" || fail 'an unrouted key was not listed as missing'
pass 'cockpit verify: record defects fail it with one ordered fix line per kind; answered and stale keys never render'
# Clear the three defects through their owners' real commands; the rest of this file verifies a clean world.
in_sync_home bash "$ROOT/bin/fm-goal.sh" mark gamma asked 'done' -- 'Owner recorded the captain answer' >/dev/null || fail 'could not mark asked'
printf '%s\n' 'resolved [key=plan-review-ready] [at=7]: handled' 'resolved [key=captain-hold-demo-answered-1] [at=8]: answered' \
  >> "$SYNC_HOME/state/demo-asker.status"
sync > "$TMP_ROOT/sync3.out" 2>&1 || fail "sync after fixes failed: $(cat "$TMP_ROOT/sync3.out")"
if jq -e '[.mismatches[] | select(.kind | IN("answered-not-marked","unrouted-decision-key","stale-decision-key"))] | length > 0' "$TRUTH" >/dev/null; then
  fail "defects stayed after their fixes: $(jq -c .mismatches "$TRUTH")"
fi
cp "$TRUTH" "$TMP_ROOT/truth.first"

# A shared home can contain project-tagged and owner-scoped goals, including one not yet on the page.
printf '%s\n' 'item [id=check] [owner=miko]: New check' > "$TMP_ROOT/items-extra"
in_sync_home bash "$ROOT/bin/fm-goal.sh" start extra --title 'Doel extra' --done-when 'demo complete' \
  --named-by 'do this' --plan plan.md --items-file "$TMP_ROOT/items-extra" >/dev/null || fail 'could not start extra'
printf '%s\n' 'item [id=check] [owner=miko] [project=geris]: Controleer de uitkomst' > "$TMP_ROOT/items-other"
in_sync_home bash "$ROOT/bin/fm-goal.sh" start other --title 'Controle & afronding' --done-when 'De uitkomst is gecontroleerd' \
  --named-by 'do this' --plan plan.md --items-file "$TMP_ROOT/items-other" >/dev/null || fail 'could not start other'
sync --scope miko-systems/miko --out "$TMP_ROOT/miko-truth.json" > "$TMP_ROOT/scope.out" 2>&1 || fail 'project sync failed'
jq -e '[.goals[].id] == ["extra"]' "$TMP_ROOT/miko-truth.json" >/dev/null || fail 'Miko truth contains foreign goals'
sync --scope miko-systems/miko --also-goal-id gamma --also-goal-id other --also-goal-id extra \
  --out "$TMP_ROOT/added-truth.json" > "$TMP_ROOT/scope.out" 2>&1 || fail "additive goal sync failed: $(cat "$TMP_ROOT/scope.out")"
jq -e '([.goals[].id] | sort) == ["extra", "gamma", "other"]' "$TMP_ROOT/added-truth.json" >/dev/null \
  || fail 'explicit additions did not union with project scope without duplicates'
sync --scope miko-systems/miko --also-goal-id gamma --exclude-goal '^gamma$' \
  --out "$TMP_ROOT/excluded-truth.json" > "$TMP_ROOT/scope.out" 2>&1 || fail 'additive goal sync with exclusion failed'
jq -e '[.goals[].id] == ["extra"]' "$TMP_ROOT/excluded-truth.json" >/dev/null || fail 'addition bypassed exclusion'
sync --scope geris --out "$TMP_ROOT/geris-truth.json" > "$TMP_ROOT/scope.out" 2>&1 || fail 'project sync failed'
jq -e '[.goals[].id] == ["other"]' "$TMP_ROOT/geris-truth.json" >/dev/null || fail 'Geris truth contains foreign goals'
for project in miko geris; do
  scoped="$TMP_ROOT/$project.html"
  printf '%s\n' '<section id="captain-door"></section><h2 id="doelen">Doelen</h2>' > "$scoped"
  python3 -I "$TOOLS/goal_drive.py" --truth "$TMP_ROOT/$project-truth.json" --page "$scoped" || fail 'scoped render failed'
  sync --verify-page "$scoped" --out "$TMP_ROOT/$project-truth.json" > "$TMP_ROOT/scope.out" || fail "$(cat "$TMP_ROOT/scope.out")"
  grep -Fq '1 van 1 doelen actief gedreven' "$scoped" || fail 'scoped page drive denominator is wrong'
  grep -Fq '<strong>1</strong> taken' "$scoped" || fail 'scoped page ring total is wrong'
done
pass 'cockpit scope: project scope and repeatable additions form a union; exclusions still apply'
pass 'cockpit scope: per-project rendered pages exclude foreign goals and add missing goal cards'

added="$TMP_ROOT/added.html"
printf '%s\n' '<section id="captain-door"></section><section id="doelen-nu"><h2 id="doelen">Doelen</h2></section>' > "$added"
python3 -I "$TOOLS/goal_drive.py" --truth "$TMP_ROOT/added-truth.json" --page "$added" || fail 'added goal render failed'
grep -Fq 'id="doel-gamma"' "$added" || fail 'outside-scope goal did not get a generated card'
grep -Fq '<h3>Controle &amp; afronding</h3>' "$added" || fail 'record title missing from fallback card'
grep -Fq '>De uitkomst is gecontroleerd</p>' "$added" || fail 'record completion text missing from fallback card'
grep -Fq '<li>Controleer de uitkomst ' "$added" || fail 'record step title missing from fallback card'
python3 -I - "$added" <<'PY' || fail 'each goal needs one circle KPI and a readable linked title'
from pathlib import Path
import re
import sys
from xml.etree import ElementTree

page = Path(sys.argv[1]).read_text()
rows = ElementTree.fromstring(re.search(r'<ul id="fm-goal-kpis".*?</ul>', page, re.S)[0])
assert len(rows) == 3
for row in rows:
    title = row.find('a')
    assert title.get('href').startswith('#doel-') and title.text == title.get('title')
    circles = row.findall('div[@class="fm-goal-kpi-circle"]')
    assert len(circles) == 1, title.text
    assert len(circles[0].findall('.//span[@data-fm-goal-status]')) == 5, title.text
    assert circles[0].find('span[@class="fm-goal-readiness"]') is not None, title.text
PY
pass 'cockpit goal KPIs: each goal has one circle with its metrics and readiness, and a linked title'

SYNC_PAGE="$TMP_ROOT/sync-page.html"
sync_page() { # sync_page <section-inner>
  printf '<!doctype html><html><head><meta name="viewport" content="width=device-width, initial-scale=1"><meta name="color-scheme" content="dark"></head><body><section id="captain-door">%s</section><section id="doelen-nu"><h2 id="doelen">Doelen</h2></section></body></html>\n' \
    "$1" > "$SYNC_PAGE"
  python3 -I "$TOOLS/goal_drive.py" --truth "$TRUTH" --page "$SYNC_PAGE" || fail 'render from truth failed'
}
verify() { sync --verify-page "$SYNC_PAGE" > "$TMP_ROOT/verify.out" 2>&1; }
good='<form data-lavish-question="demo-colour"><textarea name="a"></textarea></form>'
sync_page "$good"
python3 -I - "$SYNC_PAGE" <<'PY' || fail 'goal list is not compact and closed by default'
import html
from pathlib import Path
import re
import sys

page = Path(sys.argv[1]).read_text()
assert re.search(r'<section id="doelen-nu"><h2 id="doelen">Doelen</h2>[^\n]*<style>.*?</style>'
                 r'<ul id="fm-goal-kpis"', page, re.S), 'KPI lines are not first under Doelen'
steps = re.search(r'<details\b([^>]*\bid="fm-goal-steps-gamma"[^>]*)>(.*?)</details>', page, re.S)
assert steps, 'no goal step disclosure'
attrs, body = steps.groups()
assert not re.search(r'\sopen\b', attrs), attrs
assert re.search(r'<summary\b[^>]*>Alle stappen \(11\)</summary>', body)
assert 'id="doel-ring-gamma"' in body
rows = {key: html.unescape(title).strip() for title, key in
        re.findall(r'<li>([^<]+)<span [^>]*data-fm-goal-item="([^"]+)"', body)}
assert len(rows) == 11 and rows['gamma/drop'] == 'Dropped step', rows
assert rows['gamma/build'] == 'Build it' and rows['gamma/ship'] == 'Release <demo> & verify', rows
assert page.count('Build it - Record context stays in the WBS and Kanban') == 2
assert page.count('Ship it - Full delivery notes') == 2
PY
verify || fail "a correct page was rejected: $(cat "$TMP_ROOT/verify.out")"
pass 'cockpit goal list: closed disclosure, complete counts and short/overridden titles; WBS and Kanban unchanged'
cp "$SYNC_PAGE" "$TMP_ROOT/complete.html"
flat_red=0
for fragment in '<article><p>A nested card</p></article>' '<p>The demo needs one colour.</p>'; do
  FRAGMENT="$fragment" python3 -I - "$TMP_ROOT/complete.html" "$SYNC_PAGE" <<'PY' || fail 'flat card fixture mutation failed'
import os, sys
from pathlib import Path
page = Path(sys.argv[1]).read_text()
needle = '<textarea name="a"></textarea>'
assert needle in page
Path(sys.argv[2]).write_text(page.replace(needle, os.environ['FRAGMENT'] + needle, 1))
PY
  if verify; then
    printf 'verifier accepted unwanted form content: %s\n' "$fragment" >&2
    flat_red=1
  fi
done
[ "$flat_red" = 0 ] || fail 'flat card gates failed'
pass 'cockpit verify: rejects nested cards and duplicate text inside an otherwise valid answer form'
sync_page '<form id="answer-colour" data-lavish-question="demo-colour" onsubmit="return mikoSend(event, &quot;demo-colour&quot;)"><h3>Choose a colour</h3><p>The demo needs one colour.</p><label><input type="radio" name="a" value="blue">Old Blue copy</label><label><input type="radio" name="a" value="green">Old Green copy</label><input name="x"><button type="submit">Verstuur</button><span class="st" role="status"></span></form>'
verify || fail "flat form failed verification: $(<"$TMP_ROOT/verify.out")"
python3 -I - "$SYNC_PAGE" <<'PY' || fail 'host routing or one-copy answer rendering regressed'
from pathlib import Path
import sys
page = Path(sys.argv[1]).read_text()
assert page.count('The demo needs one colour.') == 1
assert page.count('The page turns blue.') == page.count('The page turns green.') == 1
assert page.count('Which colour? Check the result on the demo.') == 1
assert '<b>ID</b>' not in page and 'Old Blue copy' not in page
assert 'id="answer-colour" data-lavish-question="demo-colour" onsubmit="return mikoSend(event, &quot;demo-colour&quot;)"' in page
assert '<label><input type="radio" name="a" value="blue"> <b>Blue</b>' in page
assert '<label><input type="radio" name="a" value="green"> <b>Green</b>' in page
assert '<input name="x"><button type="submit">Verstuur</button><span class="st" role="status"></span>' in page
PY
cp "$SYNC_PAGE" "$TMP_ROOT/flat.html"
python3 -I "$TOOLS/goal_drive.py" --truth "$TRUTH" --page "$SYNC_PAGE" || fail 'second flat render failed'
cmp -s "$SYNC_PAGE" "$TMP_ROOT/flat.html" || fail 'a second flat render changed the page'
python3 -I - "$SYNC_PAGE" <<'PY'
from pathlib import Path
import sys
p = Path(sys.argv[1])
p.write_text(p.read_text().replace('</section>', '</section><div id="s1-doelen">Repeated goal overview</div>', 1))
PY
verify && fail 'repeated goal overview passed verification'
grep -Fq 'section 1 must not repeat the goal overview' "$TMP_ROOT/verify.out" || fail 'no repeated goal overview finding'
cp "$TMP_ROOT/complete.html" "$SYNC_PAGE"
pass 'flat answers: one set of selectable options, original routing, repeatable render, no goal overview'
# Card labels are English; a page still carrying the old Dutch labels is read as valid, never written.
python3 -I - "$SYNC_PAGE" "$TMP_ROOT/legacy-dutch.html" <<'PY' || fail 'English card labels are not written or the Dutch fixture could not be built'
from pathlib import Path
import re
import sys
page = Path(sys.argv[1]).read_text()
door = re.search(r'<section id="captain-door".*?</section>', page, re.S).group(0)
for label in ('Question', 'Purpose', 'Goal', 'Options', 'Recommended', 'Must (', 'Can ('):
    assert label in door, label
assert '1. Your decisions' in door and 'data-captain-field="type">Question<' in door, door[:400]
dutch = ('Vraag', 'Taak', 'Waarvoor', '<b>Doel</b>', 'Geen doel', 'Jouw beslissingen', 'Stappen', 'Opties', 'Aanbevolen',
         'Vragen en taken voor jou')
assert not [w for w in dutch if re.search(rf'(?<![\w-]){w}(?![\w-])', re.sub(r'<style.*?</style>', '', door, flags=re.S))], 'a Dutch label is still written'
legacy = door
for new, old in (('>Question<', '>Vraag<'), ('>Task<', '>Taak<'), ('<b>Purpose</b>', '<b>Waarvoor</b>'),
                 ('<b>Goal</b>', '<b>Doel</b>'), ('</b> No goal<', '</b> Geen doel<'), ('<b>Steps</b>', '<b>Stappen</b>'), ('<b>Options</b>', '<b>Opties</b>'),
                 ('<b>Expected result</b>', '<b>Verwacht resultaat</b>'), ('>Recommended<', '>Aanbevolen<'),
                 ('1. Your decisions', '1. Vragen en taken voor jou'), ('>Must (', '>Moet ('), ('>Can (', '>Kan ('),
                 ('No open questions or tasks', 'Geen open vragen of taken.')):
    legacy = legacy.replace(new, old)
assert legacy != door
Path(sys.argv[2]).write_text(page.replace(door, legacy))
PY
cp "$SYNC_PAGE" "$TMP_ROOT/english.html"
cp "$TMP_ROOT/legacy-dutch.html" "$SYNC_PAGE"
verify || fail "a not yet rebuilt page with the old Dutch labels was rejected: $(cat "$TMP_ROOT/verify.out")"
grep -Fq 'data-captain-field="type">Vraag<' "$SYNC_PAGE" || fail 'Dutch fixture lost its Dutch labels'
cp "$TMP_ROOT/english.html" "$SYNC_PAGE"
pass 'cockpit card labels: written in English; a page with the old Dutch labels still passes --verify-page until rebuilt'
if [ -n "${COCKPIT_TEST_SCREENSHOT_PAGE:-}" ]; then
  [ ! -L "$COCKPIT_TEST_SCREENSHOT_PAGE" ] || fail 'screenshot destination is a symlink'
  cp "$SYNC_PAGE" "$COCKPIT_TEST_SCREENSHOT_PAGE"
fi
for defect in 'goal item' 'WBS box' 'Kanban card' 'aggregate ring' 'goal ring' 'visible label' 'foreign item' \
  'open steps' 'stale step count' 'raw step title' 'stale worker' 'goal KPI'; do
  python3 -I - "$TMP_ROOT/complete.html" "$SYNC_PAGE" "$defect" <<'PY' || fail 'fixture mutation failed'
from pathlib import Path
import re
import sys
src, out, defect = sys.argv[1:]
page = original = Path(src).read_text()
if defect in ('goal item', 'WBS box', 'Kanban card'):
    tag = 'li' if defect == 'goal item' else 'div'
    cls = {'goal item': '', 'WBS box': ' class="fm-goal-box"', 'Kanban card': ' class="kb-card fm-goal-box"'}[defect]
    worker = r'(?: <span class="small mute">[^<]*</span>)?' if defect == 'goal item' else ''
    pattern = fr'<{tag}{cls}>Dropped step <span [^>]*data-fm-goal-item="gamma/drop"[^>]*>Vervallen</span>{worker}</{tag}>'
    page, n = re.subn(pattern, '', page)
    assert n == 1, defect
elif defect in ('aggregate ring', 'goal ring'):
    ident = 'doel-item-kpi' if defect == 'aggregate ring' else 'doel-ring-gamma'
    start = page.index(f'id="{ident}"')
    at = page.index('<strong>11</strong>', start)
    page = page[:at] + page[at:].replace('<strong>11</strong>', '<strong>10</strong>', 1)
elif defect == 'goal KPI':
    page = page.replace('2/11 Klaar', '1/11 Klaar', 1)
elif defect == 'open steps':
    page = page.replace('id="fm-goal-steps-gamma">', 'id="fm-goal-steps-gamma" open>', 1)
elif defect == 'stale step count':
    page = page.replace('Alle stappen (11)', 'Alle stappen (10)', 1)
elif defect == 'raw step title':
    page = page.replace('<li>Build it <span', '<li>Build it - Record context stays in the WBS and Kanban <span', 1)
elif defect == 'stale worker':
    page = page.replace('Worker: demo-build (not running)', 'Worker: demo-build (running)', 1)
elif defect == 'visible label':
    page = page.replace('data-fm-goal-item="gamma/ship" data-fm-goal-status="done">Klaar',
                        'data-fm-goal-item="gamma/ship" data-fm-goal-status="done">Wacht', 1)
else:
    page = page.replace('data-fm-goal-item="gamma/drop"', 'data-fm-goal-item="other/check"', 1)
assert page != original, defect
Path(out).write_text(page)
PY
  verify && fail "verify passed with $defect defect"
  case "$defect" in
    'aggregate ring') expected='missing or stale goal rendering: doel-item-kpi' ;;
    'goal ring') expected='missing or stale goal rendering: doel-ring-gamma' ;;
    'goal KPI') expected='missing or stale goal rendering: fm-goal-kpis' ;;
    'open steps'|'stale step count'|'raw step title'|'stale worker') expected='missing or stale goal rendering: fm-goal-steps-gamma' ;;
    'visible label') expected='stale status of gamma/ship' ;;
    'foreign item') expected='out-of-scope or unknown goal item: other/check' ;;
    *) expected="missing $defect: gamma/drop" ;;
  esac
  grep -Fq "$expected" "$TMP_ROOT/verify.out" || fail "$(cat "$TMP_ROOT/verify.out")"
done
pass 'cockpit verify: requires dropped items in all views, complete rings and closed steps; rejects stale labels, titles, counts and scope'
sync_page "$good"
insert_before_section_end() { python3 -I - "$SYNC_PAGE" "$1" <<'PY'
from pathlib import Path
import sys
page = Path(sys.argv[1])
page.write_text(page.read_text().replace('</section>', sys.argv[2] + '</section>', 1))
PY
}
insert_before_section_end '<form data-lavish-question="demo-answered"></form>'
verify && fail 'an answered question still listed passed'
grep -q 'still listed: demo-answered' "$TMP_ROOT/verify.out" || fail "$(cat "$TMP_ROOT/verify.out")"
sync_page '<form data-lavish-question="demo-colour"></form>'
grep -Fq 'data-cockpit-captain="gamma/sign"' "$SYNC_PAGE" || fail 'a goal step did not automatically get a card'
python3 -I - "$SYNC_PAGE" <<'PY' || fail 'captain step mutation failed'
from pathlib import Path
import sys
p = Path(sys.argv[1])
p.write_text(p.read_text().replace(' data-cockpit-captain="gamma/sign"', ''))
PY
verify && fail 'a missing captain item passed'
grep -q 'missing captain item (must): gamma/sign' "$TMP_ROOT/verify.out" || fail "$(cat "$TMP_ROOT/verify.out")"
sync_page "$good"
insert_before_section_end '<form data-lavish-question="demo-colour"></form>'
verify && fail 'a question listed twice passed'
pass 'cockpit verify: answered question, missing captain item and duplicate are all rejected'

sync_page "$good"
cp "$SYNC_PAGE" "$TMP_ROOT/sync-page.clean"
if FAKE_GH_DOWN=1 sync --goal-id gamma --page "$SYNC_PAGE" > "$TMP_ROOT/sync-fail.out" 2>&1; then fail 'sync succeeded without the forge'; fi
grep -q 'id="cockpit-sync-banner"' "$SYNC_PAGE" || fail 'failed sync left no banner'
cmp -s "$TMP_ROOT/truth.first" "$TRUTH" || fail 'failed sync touched the truth file'
verify && fail 'a page with a failure banner passed'
sync --goal-id gamma --page "$SYNC_PAGE" > /dev/null 2>&1 || fail 'recovery sync failed'
cmp -s "$TMP_ROOT/sync-page.clean" "$SYNC_PAGE" || fail 'recovery did not remove exactly the banner'
pass 'cockpit sync failure: non-zero exit, visible banner, truth kept, banner removed on recovery'

printf '%s\n' 'item [id=check] [owner=captain] [class=captain] [project=demo]: next: Open the demo & verify the result.' \
  > "$TMP_ROOT/items-overige"
add_demo_card "$TMP_ROOT/items-overige" check
in_sync_home bash "$ROOT/bin/fm-goal.sh" start demo --title Demo --done-when 'demo complete' \
  --named-by 'do this' --plan plan.md --items-file "$TMP_ROOT/items-overige" >/dev/null || fail 'could not start other project'
sync --scope miko --out "$TMP_ROOT/own-only.json" > /dev/null || fail 'own-only sync failed'
jq -e '[.section1[][] | select(.key == "demo/check" or .key == "demo-colour")] == []' "$TMP_ROOT/own-only.json" >/dev/null \
  || fail 'a cockpit that does not host other projects listed them'
sync --scope miko --scope main --out "$TMP_ROOT/overige.json" > /dev/null || fail 'other project sync failed'
scoped="$TMP_ROOT/overige.html"
printf '%s\n' '<section id="captain-door"></section><section id="overige-projecten"><h2>Overige projecten</h2></section><h2 id="doelen">Doelen</h2>' > "$scoped"
python3 -I "$TOOLS/goal_drive.py" --truth "$TMP_ROOT/overige.json" --page "$scoped" || fail 'other project render failed'
sync --verify-page "$scoped" --out "$TMP_ROOT/overige.json" || fail 'other project card is not in the correct section'
grep -Fq '<ol><li>Open <a href="https://demo.example.ts.net/forms">https://demo.example.ts.net/forms</a> signed in as the Demo admin and click &quot;Preview&quot;. You should see the heading &quot;Form preview&quot;.</li></ol>' "$scoped" \
  || fail 'other project did not use the exact ordered steps'
grep -Fq '<a href="#doel-demo">Demo</a>' "$scoped" || fail 'other project goal did not get a same-page link'
jq '(.section1.can[] | select(.key == "demo/check")) as $entry
    | .section1.can |= map(select(.key != "demo/check")) | .other_projects = {can:[$entry]}' \
  "$TMP_ROOT/overige.json" > "$TMP_ROOT/lower-only.json"
sync --captain-waiting --out "$TMP_ROOT/lower-only.json" > "$TMP_ROOT/waiting.out" || fail 'lower-only audit failed'
grep -Fxq $'MISSING\tgoal\tdemo/check' "$TMP_ROOT/waiting.out" || fail 'a lower-only item counted as covered'
python3 -I - "$scoped" "$TMP_ROOT/lower-only.html" <<'PY' || fail 'lower-only page fixture failed'
from pathlib import Path
import re, sys
page = Path(sys.argv[1]).read_text()
match = re.search(r'<article data-cockpit-captain="demo/check".*?</article>', page, re.S)
assert match is not None
Path(sys.argv[2]).write_text(page[:match.start()] + page[match.end():] + match[0])
PY
if sync --verify-page "$TMP_ROOT/lower-only.html" --out "$TMP_ROOT/overige.json" > "$TMP_ROOT/scope.out"; then
  fail 'verified a manual step outside section 1'
fi
grep -Fq 'captain content outside section 1: demo/check' "$TMP_ROOT/scope.out" || fail 'wrong lower-only finding'
if grep -Fq 'id="doel-ring-demo"' "$scoped"; then fail 'unscoped project got a second goal ring'; fi
pass 'cockpit routes other projects to Overige projecten with exact record steps'

# ---- every captain entry belongs to exactly one cockpit ----
MAIN_HOME="$TMP_ROOT/scope-main"; MIKO_HOME="$TMP_ROOT/scope-terp"; GERIS_HOME="$TMP_ROOT/scope-geris"
for home in "$MAIN_HOME" "$MIKO_HOME" "$GERIS_HOME"; do
  mkdir -p "$home/state" "$home/data"
  printf '## In flight\n\n## Queued\n\n## Done\n' > "$home/data/backlog.md"
done
printf 'terp\n' > "$MIKO_HOME/.fm-secondmate-home"
printf 'geris\n' > "$GERIS_HOME/.fm-secondmate-home"
printf '%s\n' "- terp - Miko mate (home: $MIKO_HOME; scope: test; projects: ; added 2026-11-27)" \
  "- geris - Geris mate (home: $GERIS_HOME; scope: test; projects: fabric_monorepo, claims; added 2026-11-27)" \
  > "$MAIN_HOME/data/secondmates.md"
in_home() { # in_home <home> <command...>
  local home=$1; shift
  env -u FM_TASK_ID -u FM_STATE_OVERRIDE -u FM_DATA_OVERRIDE -u FM_ROOT_OVERRIDE -u FM_CONFIG_OVERRIDE FM_HOME="$home" "$@"
}
hold() { # hold <home> <task> [hold flags...]
  local home=$1 task=$2; shift 2
  in_home "$home" bash "$ROOT/bin/fm-captain-hold.sh" hold "$task" --title "Call $task" --category captain-only-fact \
    --reason "Decide $task." --context-file "$TMP_ROOT/ctx.json" "$@" >/dev/null 2>&1 || fail "could not hold $task"
}
start_goal() { # start_goal <id> <item line...>
  local id=$1; shift
  printf '%s\n' "$@" > "$TMP_ROOT/items-scope"
  fm_test_add_goal_cards "$TMP_ROOT/items-scope" || fail 'could not author scoped captain cards'
  in_home "$MAIN_HOME" bash "$ROOT/bin/fm-goal.sh" start "$id" --title "Doel $id" --done-when 'complete' \
    --named-by 'do this' --plan plan.md --items-file "$TMP_ROOT/items-scope" >/dev/null 2>&1 || fail "could not start $id"
}
start_goal miko-page 'item [id=build] [owner=terp]: Build the page' 'item [id=sign] [owner=captain] [class=captain]: Sign the page'
start_goal geris-budget 'item [id=roll] [owner=geris]: Roll the budget' 'item [id=word] [owner=captain] [class=captain]: Give the PROD word'
start_goal fleet-care 'item [id=measure] [owner=main]: Measure the limit' \
  'item [id=tighten] [owner=captain] [class=captain]: Approve the tighter limit'
hold "$MAIN_HOME" pool-cleanup --repo firstmate
hold "$MAIN_HOME" vendor-rerun --repo fabric_monorepo
hold "$MAIN_HOME" miko-audit --repo .firstmate
hold "$MAIN_HOME" pinned-call --repo firstmate
in_home "$MAIN_HOME" bash "$ROOT/bin/fm-tasks-axi.sh" show pinned-call --full | sed -n 's/^  body: //p' | jq -r . > "$TMP_ROOT/pinned.body" \
  || fail 'could not read the held body'
printf 'cockpit=geris\n' >> "$TMP_ROOT/pinned.body"
in_home "$MAIN_HOME" bash "$ROOT/bin/fm-tasks-axi.sh" update pinned-call --body-file "$TMP_ROOT/pinned.body" >/dev/null \
  || fail 'could not pin a hold to a cockpit'
hold "$MIKO_HOME" read-token
hold "$GERIS_HOME" budget-roll
scope_sync() { # scope_sync <out> <sync args...>
  local out=$1; shift
  in_home "$MAIN_HOME" env PATH="$SYNC_BIN:$PATH" COCKPIT_CREW_STATE_BIN="$SYNC_BIN/crew-state" \
    bash "$TOOLS/cockpit-sync.sh" --goal-home "$MAIN_HOME" --out "$out" "$@"
}
scope_sync "$GERIS_HOME/state/cockpit-truth.geris.json" --scope geris --scope fabric_monorepo > "$TMP_ROOT/scope.out" 2>&1 \
  || fail "Geris sync failed: $(cat "$TMP_ROOT/scope.out")"
scope_sync "$MIKO_HOME/state/cockpit-truth.miko.json" --scope miko --scope terp --scope main > "$TMP_ROOT/scope.out" 2>&1 \
  || fail "Miko sync failed: $(cat "$TMP_ROOT/scope.out")"
python3 -I - "$GERIS_HOME/state/cockpit-truth.geris.json" "$MIKO_HOME/state/cockpit-truth.miko.json" <<'PY' || fail 'captain entries leaked between cockpits'
import json, sys
def entries(path):
    section = json.load(open(path))['section1']
    return {e['key']: e.get('group') for bucket in section.values() for e in bucket}
geris, miko = entries(sys.argv[1]), entries(sys.argv[2])
assert geris == {'geris-budget/word': None, 'vendor-rerun': None, 'pinned-call': None, 'budget-roll': None}, geris
assert miko == {'miko-page/sign': None, 'miko-audit': None, 'read-token': None,
                'pool-cleanup': 'other_projects', 'fleet-care/tighten': 'other_projects'}, miko
PY
pass 'cockpit scope: each captain entry is on exactly one cockpit; work of no cockpit is only on the one that names main'
scoped="$TMP_ROOT/scope-geris.html"
printf '%s\n' '<section id="captain-door"><h2>Wacht op jou</h2><form data-lavish-question="budget-roll"></form></section><h2 id="doelen">Doelen</h2>' > "$scoped"
python3 -I "$TOOLS/goal_drive.py" --truth "$GERIS_HOME/state/cockpit-truth.geris.json" --page "$scoped" || fail 'Geris render failed'
scope_sync "$GERIS_HOME/state/cockpit-truth.geris.json" --verify-page "$scoped" > "$TMP_ROOT/scope.out" || fail "$(cat "$TMP_ROOT/scope.out")"
python3 -I - "$scoped" <<'PY' || fail 'scoped captain cards do not open section 1'
import re, sys
page = open(sys.argv[1]).read()
door = re.match(r'<section id="captain-door"[^>]*>(.*?)</section>', page, re.S)[1]
assert door.index('</h2>') < door.index('<article data-cockpit-captain=') < door.index('<form'), door
assert 'Overige projecten' not in door and 'read-token' not in door and 'pool-cleanup' not in door, door
PY
pass 'cockpit scope: a scoped page opens section 1 with only its own captain cards'

# ---- budget line per home: each number from its owning script, each cockpit its own homes ----
mkdir -p "$GERIS_HOME/config" "$MAIN_HOME/config"
printf '7500\n' > "$GERIS_HOME/config/startup-memory-budget"
head -c 300 /dev/zero | tr '\0' 'x' > "$GERIS_HOME/data/captain.md"
printf 'at=1795800000 mode=shadow would-close lapse=2 mirror=1 reply=0 rows=3 suggestions=4 archive=5 boards=1 queued-over=0 calls-over=0 woke=no\n' \
  > "$GERIS_HOME/state/.record-sweep-summary"
printf 'at=1795800060 mode=shadow would-close lapse=0 mirror=0 reply=0 rows=0 suggestions=0 queued-over=0 calls-over=0 woke=no skipped=jq\n' \
  > "$MAIN_HOME/state/.record-sweep-summary"
scope_sync "$GERIS_HOME/state/cockpit-truth.geris.json" --scope geris --scope fabric_monorepo > "$TMP_ROOT/scope.out" 2>&1 \
  || fail "Geris budget sync failed: $(cat "$TMP_ROOT/scope.out")"
scope_sync "$MIKO_HOME/state/cockpit-truth.miko.json" --scope miko --scope terp --scope main > "$TMP_ROOT/scope.out" 2>&1 \
  || fail "Miko budget sync failed: $(cat "$TMP_ROOT/scope.out")"
jq -e '[.budget_lines[].home] == ["geris"]' "$GERIS_HOME/state/cockpit-truth.geris.json" >/dev/null \
  || fail 'the Geris cockpit did not carry exactly its own home budget line'
jq -e '[.budget_lines[].home] == ["main","terp"]' "$MIKO_HOME/state/cockpit-truth.miko.json" >/dev/null \
  || fail 'the Miko cockpit did not carry exactly the main and terp budget lines'
jq -e '.budget_lines[0] | .queued == {count:1, limit:30} and .calls.count == 1 and .calls.limit == 10
       and (.calls.oldest_days | . >= 0 and . <= 1) and .memory == {tokens:100, budget:7500} and (.data_bytes > 0)
       and .sweep == {at:1795800000, mode:"shadow", counts:{lapse:2, mirror:1, reply:0, rows:3, suggestions:4, archive:5, boards:1}, failed:[]}' \
  "$GERIS_HOME/state/cockpit-truth.geris.json" >/dev/null || fail "Geris budget line: $(jq -c '.budget_lines' "$GERIS_HOME/state/cockpit-truth.geris.json")"
main_queued=$(in_home "$MAIN_HOME" bash "$ROOT/bin/fm-tasks-axi.sh" list --state queued | grep -c ',queued,')
jq -e --argjson queued "$main_queued" '.budget_lines[0] | .home == "main" and .queued.count == $queued and .calls.count == 4
       and .memory == null and .sweep.counts == {lapse:0, mirror:0, reply:0, rows:0, suggestions:null}' \
  "$MIKO_HOME/state/cockpit-truth.miko.json" >/dev/null || fail "main budget line: $(jq -c '.budget_lines[0]' "$MIKO_HOME/state/cockpit-truth.miko.json")"
jq -e '.budget_lines[1] | .home == "terp" and .sweep == null' "$MIKO_HOME/state/cockpit-truth.miko.json" >/dev/null \
  || fail 'a home with no sweep summary did not stay null'
pass 'cockpit budget lines: counts come from the owner scripts, per scoped home; unmeasured and missing stay null'

page_for() { # page_for <truth> <out>
  printf '%s\n' '<!doctype html><html><head><meta name="color-scheme" content="dark"></head><body><section id="captain-door"></section><h2 id="doelen">Doelen</h2></body></html>' > "$2"
  python3 -I "$TOOLS/goal_drive.py" --truth "$1" --page "$2" || fail "budget render failed for $1"
}
page_for "$MIKO_HOME/state/cockpit-truth.miko.json" "$TMP_ROOT/budget-miko.html"
grep -Fq 'data-fm-budget-home="main"' "$TMP_ROOT/budget-miko.html" || fail 'the Miko page has no main budget line'
grep -Fq 'data-fm-budget-home="geris"' "$TMP_ROOT/budget-miko.html" && fail 'Geris budget line reached the Miko page'
grep -Fq '<span data-fm-budget="sweep">no sweep yet</span>' "$TMP_ROOT/budget-miko.html" || fail 'a missing sweep did not read no sweep yet'
grep -Fq 'would close: lapse 0 · mirror 0 · reply 0 · rows 0 · suggestions ?' "$TMP_ROOT/budget-miko.html" \
  || fail 'a skipped step was shown as a count'
grep -Fq 'startup memory ?' "$TMP_ROOT/budget-miko.html" || fail 'an unreadable memory budget did not show a question mark'
page_for "$GERIS_HOME/state/cockpit-truth.geris.json" "$TMP_ROOT/budget-geris.html"
grep -Fq 'data-fm-budget-home="main"' "$TMP_ROOT/budget-geris.html" && fail 'main budget line reached the Geris page'
for text in 'queued rows 1/30' 'open captain calls 1/10 · oldest ' 'startup memory 100/7,500' 'last sweep 2026-11-27 17:20 UTC' \
  'would close: lapse 2 · mirror 1 · reply 0 · rows 3 · suggestions 4 · archive 5 · boards 1'; do
  grep -Fq "$text" "$TMP_ROOT/budget-geris.html" || fail "Geris budget line lacks: $text"
done
cp "$TMP_ROOT/budget-geris.html" "$TMP_ROOT/budget-geris.again"
python3 -I "$TOOLS/goal_drive.py" --truth "$GERIS_HOME/state/cockpit-truth.geris.json" --page "$TMP_ROOT/budget-geris.again" \
  || fail 'second budget render failed'
cmp -s "$TMP_ROOT/budget-geris.html" "$TMP_ROOT/budget-geris.again" || fail 'a second budget render changed the page'
scope_sync "$GERIS_HOME/state/cockpit-truth.geris.json" --verify-page "$TMP_ROOT/budget-geris.html" > "$TMP_ROOT/scope.out" \
  || fail "a rendered budget line failed verification: $(cat "$TMP_ROOT/scope.out")"
sed 's/queued rows 1\/30/queued rows 9\/30/' "$TMP_ROOT/budget-geris.html" > "$TMP_ROOT/budget-stale.html"
scope_sync "$GERIS_HOME/state/cockpit-truth.geris.json" --verify-page "$TMP_ROOT/budget-stale.html" > "$TMP_ROOT/scope.out" \
  && fail 'a stale budget count passed verification'
grep -Fq 'missing or stale goal rendering: fm-budget-lines' "$TMP_ROOT/scope.out" || fail "wrong stale finding: $(cat "$TMP_ROOT/scope.out")"
sed 's/<\/ul><div class="fm-goal-items"/<li data-fm-budget-home="main"><\/li><\/ul><div class="fm-goal-items"/;s/\(id="fm-budget-lines"[^>]*>\)/\1<li data-fm-budget-home="main"><span class="fm-budget-home">main<\/span><\/li>/' \
  "$TMP_ROOT/budget-geris.html" > "$TMP_ROOT/budget-leak.html"
scope_sync "$GERIS_HOME/state/cockpit-truth.geris.json" --verify-page "$TMP_ROOT/budget-leak.html" > "$TMP_ROOT/scope.out" \
  && fail 'another home budget line passed on the Geris page'
pass 'cockpit budget lines: rendered per scoped page, repeatable, no sweep yet / ? never zero, stale and foreign lines rejected'
in_home "$MAIN_HOME" env PATH="$SYNC_BIN:$PATH" bash "$TOOLS/cockpit-sync.sh" --goal-home "$MAIN_HOME" --captain-waiting \
  > "$TMP_ROOT/waiting.out" || fail 'cross-home audit failed'
if grep -q '^MISSING' "$TMP_ROOT/waiting.out"; then fail "audit missed a secondmate cockpit: $(cat "$TMP_ROOT/waiting.out")"; fi
[ "$(grep -c '^on-cockpit' "$TMP_ROOT/waiting.out")" = 7 ] || fail "audit did not count every main item: $(cat "$TMP_ROOT/waiting.out")"
pass 'cockpit audit: items on a registered secondmate cockpit count as covered'

# A personal action uses one existing held-task key; it gates only the steps
# that depend on its result, at the edge (start or merge) that needs it.
SYNC_HOME="$TMP_ROOT/action-home"
mkdir -p "$SYNC_HOME/state" "$SYNC_HOME/data"
printf '## In flight\n\n## Queued\n\n## Done\n' > "$SYNC_HOME/data/backlog.md"
printf '%s\n' \
  'item [id=check] [owner=main] [class=captain] [captain-reason=captain-test] [task=demo-personal]: Check the four tabs' \
  'item [id=triage] [owner=main] [after=check]: Triage the reported failure' \
  'item [id=package] [owner=main] [task=demo-package] [merge-after=check]: Package the release' \
  'item [id=notes] [owner=main]: Draft release notes' > "$TMP_ROOT/action-items"
add_demo_card "$TMP_ROOT/action-items" check
in_sync_home bash "$ROOT/bin/fm-goal.sh" start demo-action --title 'Demo check' --done-when 'Demo verified' \
  --named-by 'verify Demo' --plan plan.md --items-file "$TMP_ROOT/action-items" >/dev/null
cat > "$TMP_ROOT/action-context.json" <<'JSON'
{"schema":"fm-captain-question.v1","close":"done","action":true,"about":"Go to Organisation in the Demo site.","question":"1. Sign in with your own login.\n2. Open Organisation.\n3. Check each of the four tabs.\nReport the failing tab or say all four work.","steps":["Open https://demo.example.ts.net/ signed in as the Demo admin (your own login) and click \"Sign in\". You should see the heading \"Welcome\".","Open https://demo.example.ts.net/organisation signed in as the Demo admin and click the tabs \"General\", \"People\", \"Billing\" and \"Audit\". You should see the heading \"Organisation\" on every tab."],"expected":"Every tab shows the heading \"Organisation\"; report any tab that fails.","purpose":"Triage waits for your result and the release cannot land yet. Packaging and release notes continue."}
JSON
hold_action() {
  in_sync_home bash "$ROOT/bin/fm-captain-hold.sh" hold demo-personal --title 'Check the four Demo tabs' \
    --category captain-only-fact --reason 'Only your login can verify the four tabs.' --context-file "$1"
}
jq '. + {default_eligible:"small-reversible",default_date:"2000-01-01",scope:["copy"]}' \
  "$TMP_ROOT/action-context.json" > "$TMP_ROOT/action-with-default.json"
if hold_action "$TMP_ROOT/action-with-default.json" > "$TMP_ROOT/action-default.out" 2>&1; then fail 'personal action accepted a default'; fi
grep -q 'a personal action can never carry a deadline default' "$TMP_ROOT/action-default.out" || fail 'no personal action refusal'
hold_action "$TMP_ROOT/action-context.json" >/dev/null
printf '%s\n' 'kind=ship' 'pr=https://github.com/demo/repo/pull/7' > "$SYNC_HOME/state/demo-personal.meta"
printf 'done\n' > "$SYNC_HOME/state/demo-personal.fake"
in_sync_home bash "$ROOT/bin/fm-goal.sh" mark demo-action check 'done' -- 'assume the captain approved' \
  > "$TMP_ROOT/action-mark.out" 2>&1 && fail 'goal accepted a personal result without an owner answer'
grep -q 'record the captain.s own result' "$TMP_ROOT/action-mark.out" || fail 'no missing result refusal'
in_sync_home bash "$ROOT/bin/fm-goal.sh" can-merge demo-package >/dev/null 2>&1 && fail 'landing passed before personal action'
sync > "$TMP_ROOT/action-sync.out" 2>&1 || fail "action sync failed: $(<"$TMP_ROOT/action-sync.out")"
python3 -I - "$TRUTH" <<'PY' || fail 'personal action truth is wrong'
import json, sys
truth = json.load(open(sys.argv[1]))
rows = [e for bucket in truth['section1'].values() for e in bucket]
assert len(rows) == 1 and rows[0]['key'] == 'demo-personal', rows
card = rows[0]
assert 'demo-action/check' in card['aliases'], card
assert card['title'] == 'Check the four Demo tabs', card
assert 'Organisation in the Demo site' in card['about'], card
assert 'Packaging and release notes continue' in card['about'], card
assert card['question'].index('1. Sign in') < card['question'].index('2. Open Organisation') < card['question'].index('3. Check'), card
assert 'Report the failing tab or say all four work.' in card['question'], card
assert not card['recommendation'], card
assert list(card['steps']) == ['demo-personal'], card['steps']
items = {i['id']: i['status'] for i in truth['goals'][0]['items']}
assert items['check'] == 'open-captain' and items['triage'] == 'waiting', items
assert items['package'] == items['notes'] == 'startable', items
PY
ACTION_PAGE="$TMP_ROOT/action.html"
printf '%s\n' '<section id="captain-door"><form data-lavish-question="demo-personal"><textarea></textarea></form></section><h2 id="doelen">Doelen</h2>' > "$ACTION_PAGE"
python3 -I "$TOOLS/goal_drive.py" --truth "$TRUTH" --page "$ACTION_PAGE" || fail 'personal action card did not render'
grep -Fq 'Triage waits for your result and the release cannot land yet. Packaging and release notes continue.' "$ACTION_PAGE" \
  || fail 'personal action card did not say what waits and what continues'
grep -Fq 'report any tab that fails.' "$ACTION_PAGE" \
  || fail 'personal action card did not show what to report'
[ "$(grep -o 'data-cockpit-captain="demo-personal"' "$ACTION_PAGE" | wc -l)" -eq 1 ] || fail 'personal action duplicated the keyed form'
printf 'demo-action/check\tall four work\tDemo tab check\n' \
  | in_sync_home bash "$ROOT/bin/fm-captain-hold.sh" answers --any-origin --source 'fixture' >/dev/null
lifecycle=$(in_sync_home bash "$ROOT/bin/fm-captain-hold.sh" open demo-personal --identity) \
  || fail 'the alias incorrectly resolved the held task'
printf 'demo-personal\tall four work\tDemo tab check\tdone\t%s\n' "$lifecycle" \
  | in_sync_home bash "$ROOT/bin/fm-captain-hold.sh" answers --any-origin --source 'fixture' >/dev/null
in_sync_home bash "$ROOT/bin/fm-goal.sh" mark demo-action check 'done' -- 'Owner checked the recorded result' >/dev/null
in_sync_home bash "$ROOT/bin/fm-goal.sh" can-merge demo-package >/dev/null
sync > "$TMP_ROOT/action-sync.out" 2>&1 || fail "post-answer sync failed: $(<"$TMP_ROOT/action-sync.out")"
jq -e '([.section1[][]] | length == 0) and any(.goals[].items[]; .id == "triage" and .status == "startable")' \
  "$TRUTH" >/dev/null || fail 'the single answer did not retire the card and unblock triage'
pass 'personal action: one owner card and answer, no default, independent work starts, explicit result clears only its gates'

# Section 1 must not send the captain to work an agent has not yet made ready.
SYNC_HOME="$TMP_ROOT/agent-gates-home"
mkdir -p "$SYNC_HOME/state" "$SYNC_HOME/data"
printf '%s\n' \
  'item [id=build] [owner=main] [brief-source=preview-build]: Build the preview' \
  'item [id=ready] [owner=captain] [class=captain]: Read the brief' \
  'item [id=by-item] [owner=captain] [class=captain]: Rate the preview' \
  'item [id=by-external] [owner=captain] [class=captain]: Promote the preview' \
  'item [id=by-after] [owner=captain] [class=captain] [after=ready,build]: Test the preview' \
  'item [id=by-captain-item] [owner=captain] [class=captain] [after=ready]: Review after reading' \
  'item [id=by-captain-key] [owner=captain] [class=captain]: Give feedback' > "$TMP_ROOT/agent-gates-items"
for id in ready by-item by-external by-after by-captain-item; do
  add_demo_card "$TMP_ROOT/agent-gates-items" "$id"
done
printf 'captain-card by-captain-key %s\n' '{"about":"The demo form is ready to sign.","purpose":"We can finish after you confirm it.","question":"Approve <demo> & sign?","options":[{"value":"yes","label":"Approve","detail":"Sign the demo form now."},{"value":"no","label":"Decline","detail":"Leave the form unsigned."}],"recommendation":"yes"}' >> "$TMP_ROOT/agent-gates-items"
agent_gate() { in_sync_home bash "$ROOT/bin/fm-goal.sh" "$@"; }
agent_gate start demo-gates --title 'Preview review' --done-when 'Preview verified' \
  --named-by 'verify preview' --plan plan.md --items-file "$TMP_ROOT/agent-gates-items" >/dev/null || fail 'could not start demo-gates'
agent_gate mark demo-gates build waiting --on 'external:demo <provider>' -- 'awaiting preview' >/dev/null
for pair in by-item:item:build by-external:external:build by-captain-item:item:ready by-captain-key:captain:feedback; do
  agent_gate mark demo-gates "${pair%%:*}" waiting --on "${pair#*:}" -- 'fixture dependency' >/dev/null || fail "could not set $pair"
done
sync > "$TMP_ROOT/gates-sync.out" 2>&1 || fail "agent gates sync failed: $(<"$TMP_ROOT/gates-sync.out")"
GATES_PAGE="$TMP_ROOT/agent-gates.html"
printf '%s\n' '<section id="captain-door"></section><h2 id="doelen">Doelen</h2>' > "$GATES_PAGE"
python3 -I "$TOOLS/goal_drive.py" --truth "$TRUTH" --page "$GATES_PAGE" || fail 'agent gates page did not render'
grep -Fq 'Worker: preview-build (not running); Wait: external:demo &lt;provider&gt;' "$GATES_PAGE" \
  || fail 'goal list hid the missing worker or its external wait'
jq -e 'any(.mismatches[]; .key == "demo-gates/build" and .kind == "external-wait-no-live-task")' "$TRUTH" >/dev/null \
  || fail 'unowned external wait was not flagged'
for id in by-item by-external by-after; do
  if grep -Fq "data-cockpit-captain=\"demo-gates/$id\"" "$GATES_PAGE"; then fail "agent-gated card shown: $id"; fi
  grep -Fq "data-fm-goal-item=\"demo-gates/$id\"" "$GATES_PAGE" || fail "agent-gated item missing from goal view: $id"
done
for id in ready by-captain-item by-captain-key; do
  grep -Fq "data-cockpit-captain=\"demo-gates/$id\"" "$GATES_PAGE" || fail "captain-ready card missing: $id"
done
python3 -I - "$GATES_PAGE" <<'PY' || fail 'goal captain card did not show its escaped question with options and recommendation'
from pathlib import Path
import re
import sys
page = Path(sys.argv[1]).read_text()
card = re.search(r'<article data-cockpit-captain="demo-gates/by-captain-key"[^>]*>(.*?)</article>', page, re.S)
assert card, 'missing goal captain card'
assert card[1].count('Approve &lt;demo&gt; &amp; sign?') == 1, card[1]
assert 'Sign the demo form now.' in card[1] and 'Leave the form unsigned.' in card[1], card[1]
assert 'Recommended' in card[1], card[1]
PY
pass 'cockpit goal captain card: escaped question, options and recommendation are visible'
check_later_labels() {
  python3 -I - "$GATES_PAGE" "$1" <<'PY'
from pathlib import Path
import re
import sys

page = Path(sys.argv[1]).read_text()
labels = {}
for key, label in re.findall(r'data-fm-goal-item="demo-gates/([^"]+)"[^>]*>([^<]+)</span>', page):
    labels.setdefault(key, []).append(label)
later = set(sys.argv[2].split(','))
for key, texts in labels.items():
    assert len(texts) == 3 and len(set(texts)) == 1, (key, texts)
    assert (texts[0] == 'Later for you') == (key in later), (key, texts)
assert later <= labels.keys(), labels
PY
}
check_later_labels 'by-item,by-external,by-after,by-captain-item' || fail 'waiting captain labels are not shared across views'
sync --verify-page "$GATES_PAGE" > "$TMP_ROOT/gates-verify.out" || fail 'page with later captain labels did not verify'
for state in 'done' dropped; do
  note='agent prerequisite dropped'
  if [ "$state" = 'done' ]; then note='landed via https://github.com/demo/repo/pull/7'; fi
  agent_gate mark demo-gates build "$state" -- "$note" >/dev/null || fail "could not mark build $state"
  sync > "$TMP_ROOT/gates-sync.out" 2>&1 || fail "agent gates sync failed: $(<"$TMP_ROOT/gates-sync.out")"
  jq -e '[.section1[][].key] | length == 6' "$TRUTH" >/dev/null || fail "$state agent prerequisite still hides a captain card"
  python3 -I "$TOOLS/goal_drive.py" --truth "$TRUTH" --page "$GATES_PAGE" || fail 'could not rebuild after prerequisite cleared'
  check_later_labels 'by-after,by-captain-item' || fail "$state prerequisite still shows Later for you"
done
pass 'cockpit section 1: agent-gated cards hide until done or dropped; captain-ready cards and goal views remain'
pass 'cockpit goal item labels: Later for you is shared across views and clears when the prerequisite closes'

# A captain item deferred to a future date is not doable now: out of section 1 until that date, never out of the goal view.
SYNC_HOME="$TMP_ROOT/deferred-home"
mkdir -p "$SYNC_HOME/state" "$SYNC_HOME/data"
printf '%s\n' \
  'item [id=later] [owner=captain] [class=captain]: Sign later' \
  'item [id=lapsed] [owner=captain] [class=captain]: Sign after the date' \
  'item [id=now] [owner=captain] [class=captain]: Sign now' > "$TMP_ROOT/deferred-items"
for id in later lapsed now; do
  add_demo_card "$TMP_ROOT/deferred-items" "$id"
done
deferred() { in_sync_home bash "$ROOT/bin/fm-goal.sh" "$@"; }
deferred start demo-deferred --title 'Deferred signing' --done-when 'Signed' \
  --named-by 'sign later' --plan plan.md --items-file "$TMP_ROOT/deferred-items" >/dev/null || fail 'could not start demo-deferred'
NOW_EPOCH=$(date +%s)
deferred mark demo-deferred later waiting --on "until:$((NOW_EPOCH + 86400 * 90))" -- 'deferred by the captain' >/dev/null || fail 'could not defer later'
deferred mark demo-deferred lapsed waiting --on "until:$((NOW_EPOCH - 60))" -- 'deferral date passed' >/dev/null || fail 'could not lapse lapsed'
sync > "$TMP_ROOT/deferred-sync.out" 2>&1 || fail "deferred sync failed: $(<"$TMP_ROOT/deferred-sync.out")"
DEFERRED_PAGE="$TMP_ROOT/deferred.html"
printf '%s\n' '<section id="captain-door"></section><h2 id="doelen">Doelen</h2>' > "$DEFERRED_PAGE"
python3 -I "$TOOLS/goal_drive.py" --truth "$TRUTH" --page "$DEFERRED_PAGE" || fail 'deferred page did not render'
if grep -Fq 'data-cockpit-captain="demo-deferred/later"' "$DEFERRED_PAGE"; then fail 'future until card shown in section 1'; fi
grep -Eq 'data-fm-goal-item="demo-deferred/later"[^>]*>Later for you</span>' "$DEFERRED_PAGE" \
  || fail 'future until item missing its Later for you label'
for id in lapsed now; do
  grep -Fq "data-cockpit-captain=\"demo-deferred/$id\"" "$DEFERRED_PAGE" || fail "doable captain card missing: $id"
done
pass 'cockpit section 1: a captain item deferred to a future date hides until it passes; past date and plain items show; goal view keeps it'

# Fixed layout: exercise the public writer, renderer and verifier, not their source.
layout_red=0
layout_fail() { printf 'fixed layout regression: %s\n' "$*" >&2; layout_red=1; }
for defect in first outside type title visible-id context question goal broken-goal options recommendation steps result duplicate answered priority noncaptain missing-later; do
  python3 -I - "$TMP_ROOT/complete.html" "$TMP_ROOT/fixed-$defect.html" "$defect" <<'PY' || fail "could not build fixed-layout defect: $defect"
from pathlib import Path
import re
import sys
src, out, defect = sys.argv[1:]
page = original = Path(src).read_text()
if defect == 'first':
    page = page.replace('<body>', '<body><h2>Earlier content</h2>', 1)
elif defect == 'outside':
    page += '<p data-cockpit-captain="demo-colour">Outside</p>'
elif defect in ('duplicate', 'answered'):
    key = 'demo-colour' if defect == 'duplicate' else 'demo-answered'
    page = page.replace('</section>', f'<p data-cockpit-captain="{key}">Unexpected</p></section>', 1)
elif defect == 'visible-id':
    page = page.replace('<p data-captain-field="goal">', '<p>ID demo-colour</p><p data-captain-field="goal">', 1)
elif defect == 'broken-goal':
    page = page.replace('href="#doel-gamma"', 'href="#not-a-goal"', 1)
elif defect == 'priority':
    page = page.replace('data-captain-priority="must"', 'data-captain-priority="later"', 1)
elif defect == 'noncaptain':
    page = page.replace('</section>', '<p>Unrelated project news</p></section>', 1)
elif defect == 'missing-later':
    page = re.sub(r'<details data-captain-priority="later">.*?</details>', '', page, count=1, flags=re.S)
else:
    page = re.sub(rf'<(\w+) data-captain-field="{defect}"[^>]*>.*?</\1>', '', page, count=1, flags=re.S)
assert page != original, defect
Path(out).write_text(page)
PY
  if sync --verify-page "$TMP_ROOT/fixed-$defect.html" --out "$TMP_ROOT/truth.first" > "$TMP_ROOT/fixed-$defect.out"; then
    layout_fail "verifier accepted $defect"
  fi
done
if in_sync_home bash "$ROOT/bin/fm-captain-hold.sh" hold incomplete-hold --title 'Incomplete hold' \
  --category captain-only-fact --reason 'No context' > "$TMP_ROOT/incomplete-hold.out" 2>&1; then
  layout_fail 'hold writer accepted missing context'
fi
printf '%s\n' 'item [id=check] [owner=captain] [class=captain]: Incomplete task' > "$TMP_ROOT/incomplete-items"
if in_sync_home bash "$ROOT/bin/fm-goal.sh" start incomplete-goal --title 'Incomplete goal' --done-when 'checked' \
  --named-by 'fixture' --plan plan.md --items-file "$TMP_ROOT/incomplete-items" > "$TMP_ROOT/incomplete-goal.out" 2>&1; then
  layout_fail 'goal writer accepted missing context'
fi
[ "$layout_red" = 0 ] || fail 'fixed layout gates failed'
grep -Fq 'missing --context-file (about and purpose, shown as Purpose)' "$TMP_ROOT/incomplete-hold.out" || fail 'hold did not name context'
grep -Fq 'missing captain-card (about and purpose, shown as Purpose)' "$TMP_ROOT/incomplete-goal.out" || fail 'goal did not name context'
[ ! -e "$SYNC_HOME/state/goals/incomplete-goal.goal" ] || fail 'rejected goal exists'
for field in about purpose options recommendation steps expected; do
  if [ "$field" = steps ] || [ "$field" = expected ]; then context="$TMP_ROOT/action-context.json"; else context="$TMP_ROOT/ctx.json"; fi
  jq "del(.$field)" "$context" > "$TMP_ROOT/invalid-card.json"
  if in_sync_home bash "$ROOT/bin/fm-captain-hold.sh" hold "missing-$field" --title 'Incomplete hold' \
    --category captain-only-fact --reason 'Try to write an incomplete card' --context-file "$TMP_ROOT/invalid-card.json" \
    > "$TMP_ROOT/invalid-card.out" 2>&1; then fail "hold accepted missing $field"; fi
  grep -Fq "$field" "$TMP_ROOT/invalid-card.out" || fail "hold did not name $field"
  if in_sync_home bash "$ROOT/bin/fm-tasks-axi.sh" show "missing-$field" >/dev/null 2>&1; then fail 'rejected hold created a row'; fi
  {
    printf '%s\n' 'item [id=check] [owner=captain] [class=captain]: Incomplete captain card'
    printf 'captain-card check %s\n' "$(jq -c 'del(.schema,.close)' "$TMP_ROOT/invalid-card.json")"
  } > "$TMP_ROOT/incomplete-items"
  if in_sync_home bash "$ROOT/bin/fm-goal.sh" start incomplete-goal --title 'Incomplete goal' --done-when checked \
    --named-by fixture --plan plan.md --items-file "$TMP_ROOT/incomplete-items" > "$TMP_ROOT/incomplete-goal.out" 2>&1; then
    fail "goal writer accepted missing $field"
  fi
  grep -Fq "$field" "$TMP_ROOT/incomplete-goal.out" || fail "goal writer did not name $field"
done
# Regression (2): an incomplete card is reported with its owner, never rendered as a vague card.
# Seed a legacy record directly in the synthetic backlog, without a production-write bypass.
in_sync_home bash "$ROOT/bin/fm-tasks-axi.sh" add pre-layout 'Original title' --repo demo >/dev/null
in_sync_home bash "$ROOT/bin/fm-tasks-axi.sh" hold pre-layout --kind captain --reason 'Original reason' >/dev/null
in_sync_home bash "$ROOT/bin/fm-tasks-axi.sh" update pre-layout --body 'Captain hold set: 2026-11-01T00:00:00Z' >/dev/null
sync > "$TMP_ROOT/legacy-card.out" || fail 'legacy sync failed'
grep -Fq 'MISMATCH incomplete-captain-card pre-layout: not shown, missing: Purpose, Options' "$TMP_ROOT/legacy-card.out" \
  || fail "legacy mismatch went unreported: $(<"$TMP_ROOT/legacy-card.out")"
jq -e '[.section1[][].key] | index("pre-layout") == null' "$TRUTH" >/dev/null || fail 'an incomplete card reached section 1'
sync_page ''
if grep -Fq 'pre-layout' "$SYNC_PAGE" || grep -Fq 'MISSING' "$SYNC_PAGE"; then fail 'an incomplete card was rendered'; fi
if verify; then fail 'verify passed an incomplete captain card'; fi
grep -Eq '^DEFECT 1\. incomplete-captain-card x1: .*owner: home main\. fix: complete it with bin/fm-captain-hold.sh correct-card TASK' "$TMP_ROOT/verify.out" \
  || fail "incomplete card was not reported as an owned defect: $(<"$TMP_ROOT/verify.out")"
pass 'incomplete card: reported by verify as a defect with its owner and fix, never rendered'

# Regression (3): one command corrects a card at the hold record; the next refresh renders the corrected card.
if in_sync_home bash "$ROOT/bin/fm-captain-hold.sh" correct-card demo-nothing --context-file "$TMP_ROOT/ctx.json" >/dev/null 2>&1; then
  fail 'correct-card accepted a task that is not held'
fi
printf '%s\n' '{"schema":"fm-captain-question.v1","close":"done","about":"No purpose here."}' > "$TMP_ROOT/bad-ctx.json"
before_body=$(in_sync_home bash "$ROOT/bin/fm-tasks-axi.sh" show pre-layout --full)
if in_sync_home bash "$ROOT/bin/fm-captain-hold.sh" correct-card pre-layout --context-file "$TMP_ROOT/bad-ctx.json" >/dev/null 2>&1; then
  fail 'correct-card accepted an incomplete context'
fi
[ "$before_body" = "$(in_sync_home bash "$ROOT/bin/fm-tasks-axi.sh" show pre-layout --full)" ] || fail 'a refused correction changed the record'
in_sync_home bash "$ROOT/bin/fm-captain-hold.sh" correct-card pre-layout --context-file "$TMP_ROOT/ctx.json" > "$TMP_ROOT/correct.out" 2>&1 \
  || fail "correct-card failed: $(<"$TMP_ROOT/correct.out")"
sync > "$TMP_ROOT/legacy-card.out" || fail 'sync after the correction failed'
jq -e '[.section1[][] | select(.key == "pre-layout")] | length == 1' "$TRUTH" >/dev/null || fail 'corrected card did not reach section 1'
if grep -Fq 'incomplete-captain-card' "$TMP_ROOT/legacy-card.out"; then fail 'corrected card is still reported incomplete'; fi
pass 'correct-card: a legacy card without context is completed in one command and appears at the next refresh'

# Regression (5): a vague Task step is a defect that names the step and the missing part, never a vague card;
# the writers refuse it; one correct-card with an exact step shows the card at the next refresh; a second refresh is a no-op.
good_step='Open https://demo.example.ts.net/forms signed in as the Demo admin, click "Instellingen", then "Betalingen"; in the field "Merchant ID" enter "test-123" and click "Opslaan". You should see the heading "Betaling opgeslagen".'
step_ctx() { # step_ctx <step> <file>: the personal-action context with this one step
  jq --arg step "$1" '.steps = [$step] | .expected = "The page shows the heading \"Betaling opgeslagen\"."' "$TMP_ROOT/action-context.json" > "$2"
}
step_ctx 'Go to settings and check that it works.' "$TMP_ROOT/vague-step.json"
step_ctx "$good_step" "$TMP_ROOT/exact-step.json"
# The writers refuse the vague step before any row exists, and say which parts are missing.
if in_sync_home bash "$ROOT/bin/fm-captain-hold.sh" hold vague-step --title 'Vague step card' --category captain-only-fact \
  --reason 'Needs your settings check.' --context-file "$TMP_ROOT/vague-step.json" > "$TMP_ROOT/vague-hold.out" 2>&1; then
  fail 'hold accepted a vague step'
fi
for part in 'Step 1 lacks (a) full https:// URL' '(b) account to sign in as' '(c) quoted label' '(e) quoted result to see'; do
  grep -Fq "$part" "$TMP_ROOT/vague-hold.out" || fail "hold refusal did not name '$part': $(<"$TMP_ROOT/vague-hold.out")"
done
if in_sync_home bash "$ROOT/bin/fm-tasks-axi.sh" show vague-step >/dev/null 2>&1; then fail 'refused vague hold created a row'; fi
# A card stored before the rule (seeded straight into the synthetic backlog) reaches the cockpit as a defect.
in_sync_home bash "$ROOT/bin/fm-tasks-axi.sh" add vague-step 'Vague step card' --repo demo >/dev/null
in_sync_home bash "$ROOT/bin/fm-tasks-axi.sh" hold vague-step --kind captain --reason 'Needs your settings check.' >/dev/null
printf 'Captain hold set: 2026-11-01T00:00:00Z\nCaptain question context: %s\n' \
  "$(jq -cS '. + {lifecycle:"2026-11-01T00:00:00Z#0"}' "$TMP_ROOT/vague-step.json")" > "$TMP_ROOT/vague-body"
in_sync_home bash "$ROOT/bin/fm-tasks-axi.sh" update vague-step --body-file "$TMP_ROOT/vague-body" >/dev/null || fail 'could not seed the vague card'
sync > "$TMP_ROOT/vague-sync.out" || fail 'sync with a vague step failed'
grep -Eq '^MISMATCH incomplete-captain-card vague-step: not shown, missing: Step 1 lacks \(a\) .*\(b\) .*\(c\) .*\(e\) ' "$TMP_ROOT/vague-sync.out" \
  || fail "the vague step did not name its missing parts: $(<"$TMP_ROOT/vague-sync.out")"
jq -e '[.section1[][].key] | index("vague-step") == null' "$TRUTH" >/dev/null || fail 'a vague step reached section 1'
sync_page ''
if grep -Fq 'vague-step' "$SYNC_PAGE" || grep -Fq 'check that it works' "$SYNC_PAGE"; then fail 'a vague step was rendered'; fi
if verify; then fail 'verify passed a vague step'; fi
grep -Eq '^DEFECT [0-9]+\. incomplete-captain-card x[0-9]+: .*keys: .*vague-step \(not shown, missing: Step 1 lacks \(a\)' "$TMP_ROOT/verify.out" \
  || fail "the defect line did not name the card and the step: $(<"$TMP_ROOT/verify.out")"
# correct-card refuses a step that is still vague and names the one part still missing.
step_ctx 'Open https://demo.example.ts.net/forms and click "Instellingen". You should see the heading "Betalingen".' "$TMP_ROOT/part-step.json"
if in_sync_home bash "$ROOT/bin/fm-captain-hold.sh" correct-card vague-step --context-file "$TMP_ROOT/part-step.json" > "$TMP_ROOT/part.out" 2>&1; then
  fail 'correct-card accepted a step without an account'
fi
grep -Fq 'Step 1 lacks (b) account to sign in as' "$TMP_ROOT/part.out" || fail "the half-fixed step named the wrong part: $(<"$TMP_ROOT/part.out")"
if grep -Fq '(a)' "$TMP_ROOT/part.out"; then fail 'the half-fixed step named a part it already has'; fi
# A step that writes the account as an e-mail address is refused naming the step (the page would mask it as
# "[e-mail]"); the same step naming the account by role is accepted.
step_ctx "${good_step/signed in as the Demo admin/signed in as demo-admin@example.com}" "$TMP_ROOT/email-step.json"
if in_sync_home bash "$ROOT/bin/fm-captain-hold.sh" correct-card vague-step --context-file "$TMP_ROOT/email-step.json" > "$TMP_ROOT/email.out" 2>&1; then
  fail 'correct-card accepted a step with an e-mail address'
fi
grep -Fq 'Step 1 contains an e-mail address' "$TMP_ROOT/email.out" || fail "the e-mail step was not refused by step: $(<"$TMP_ROOT/email.out")"
grep -Fq 'by role or login name (for example "your Geris admin login")' "$TMP_ROOT/email.out" || fail "the refusal did not say how to write the account: $(<"$TMP_ROOT/email.out")"
if python3 -I "$ROOT/tools/cockpit/cockpit-sync.py" --check-card < "$TMP_ROOT/exact-step.json" > "$TMP_ROOT/email-ok.out" 2>&1; then :; else
  fail "a step naming the account by role was refused: $(<"$TMP_ROOT/email-ok.out")"
fi
jq '.expected = "Signed in as demo-admin@example.com the page shows \"Betaling opgeslagen\"."' "$TMP_ROOT/exact-step.json" > "$TMP_ROOT/email-expected.json"
if python3 -I "$ROOT/tools/cockpit/cockpit-sync.py" --check-card < "$TMP_ROOT/email-expected.json" > "$TMP_ROOT/email-exp.out" 2>&1; then
  fail 'an expected result with an e-mail address was accepted'
fi
grep -Fq 'Expected result contains an e-mail address' "$TMP_ROOT/email-exp.out" || fail "the e-mail expected result was not named: $(<"$TMP_ROOT/email-exp.out")"
pass 'exact steps: a step or expected result with an e-mail address is refused by name; the account by role is accepted'
# One correct-card with an exact step; the card renders at the next refresh, which verifies clean.
in_sync_home bash "$ROOT/bin/fm-captain-hold.sh" correct-card vague-step --context-file "$TMP_ROOT/exact-step.json" > "$TMP_ROOT/exact.out" 2>&1 \
  || fail "correct-card refused an exact step: $(<"$TMP_ROOT/exact.out")"
sync > "$TMP_ROOT/vague-sync.out" || fail 'sync after the exact step failed'
if grep -Fq 'incomplete-captain-card vague-step' "$TMP_ROOT/vague-sync.out"; then fail 'the exact step is still reported incomplete'; fi
jq -e '[.section1[][].key] | index("vague-step") != null' "$TRUTH" >/dev/null || fail 'the exact step did not reach section 1'
sync_page ''
grep -Fq '&quot;Merchant ID&quot; enter &quot;test-123&quot;' "$SYNC_PAGE" || fail 'the exact step was not rendered in full'
verify > /dev/null || true
if grep -Fq 'vague-step' "$TMP_ROOT/verify.out"; then fail "the corrected card is still a problem: $(<"$TMP_ROOT/verify.out")"; fi
# Two refreshes in a row make zero differences.
cp "$TRUTH" "$TMP_ROOT/vague-truth.1"; cp "$SYNC_PAGE" "$TMP_ROOT/vague-page.1"
sync > "$TMP_ROOT/vague-sync.out" || fail 'the second sync failed'
sync_page ''
cmp -s "$TMP_ROOT/vague-truth.1" "$TRUTH" || fail 'the second refresh changed the truth'
cmp -s "$TMP_ROOT/vague-page.1" "$SYNC_PAGE" || fail 'the second refresh changed the page'
pass 'exact steps: a vague step is refused at write, a defect naming step and part at refresh, and shown after one correct-card; two refreshes make zero diff'

# Regression (6): the first live refresh that meets a rejected card keeps the old page, and its banner and log
# name the card, the step, the missing part and the fix.
FAIL_HOME="$TMP_ROOT/fail-home"; FAIL_DATA="$TMP_ROOT/fail-data"
mkdir -p "$FAIL_HOME/state" "$FAIL_HOME/data"
printf '## In flight\n\n## Queued\n\n## Done\n' > "$FAIL_HOME/data/backlog.md"
cp -r "$DATA" "$FAIL_DATA"
env FM_HOME="$FAIL_HOME" bash "$ROOT/bin/fm-tasks-axi.sh" add vague-live 'Vague live card' --repo miko >/dev/null
env FM_HOME="$FAIL_HOME" bash "$ROOT/bin/fm-tasks-axi.sh" hold vague-live --kind captain --reason 'Needs your settings check.' >/dev/null
printf 'Captain hold set: 2026-11-01T00:00:00Z\nCaptain question context: %s\n' \
  "$(jq -cS '. + {lifecycle:"2026-11-01T00:00:00Z#0"}' "$TMP_ROOT/vague-step.json")" > "$TMP_ROOT/vague-live-body"
env FM_HOME="$FAIL_HOME" bash "$ROOT/bin/fm-tasks-axi.sh" update vague-live --body-file "$TMP_ROOT/vague-live-body" >/dev/null || fail 'could not seed the live vague card'
if run_refresh COCKPIT_GOAL_HOME="$FAIL_HOME" COCKPIT_DATA_DIR="$FAIL_DATA" COCKPIT_CREW_STATE_BIN="$SYNC_BIN/crew-state" \
  > "$TMP_ROOT/live-fail.out" 2>&1; then fail 'a refresh published a page with a rejected card'; fi
grep -Fq 'built cockpit did not pass verification, the old page is kept: incomplete-captain-card x1: keys: vague-live (not shown, missing: Step 1 lacks (a)' "$TMP_ROOT/live-fail.out" \
  || fail "the refresh failure did not name the card and the step: $(tail -5 "$TMP_ROOT/live-fail.out")"
grep -Fq 'fix: complete it with bin/fm-captain-hold.sh correct-card TASK --context-file FILE' "$TMP_ROOT/live-fail.out" || fail 'the refresh failure did not name the fix'
grep -Fq 'fm-cockpit-sync' "$FAIL_DATA/cockpit-2.html" || fail 'the live page has no failure banner'
grep -Fq 'vague-live' "$FAIL_DATA/cockpit-2.html" || fail 'the live page banner did not name the card'
grep -Fq '<h1>Demo cockpit</h1>' "$FAIL_DATA/cockpit-2.html" || fail 'the old page was not kept'
pass 'live refresh: a rejected card keeps the old page and the failure banner and log name the card, the step and the fix'

# Regression (1): agent work before a captain item keeps it off section 1, for goal items and for held calls alike.
SYNC_HOME="$TMP_ROOT/actionable-home"
mkdir -p "$SYNC_HOME/state" "$SYNC_HOME/data"
printf '## In flight\n\n## Queued\n\n## Done\n' > "$SYNC_HOME/data/backlog.md"
printf '%s\n' \
  'item [id=build] [owner=main] [brief-source=demo-build]: Build the preview' \
  'item [id=approve] [owner=captain] [class=captain] [after=build] [task=demo-approve]: Approve the preview' \
  'item [id=plain] [owner=captain] [class=captain]: Sign the plain form' > "$TMP_ROOT/actionable-items"
add_demo_card "$TMP_ROOT/actionable-items" approve
add_demo_card "$TMP_ROOT/actionable-items" plain
in_sync_home bash "$ROOT/bin/fm-goal.sh" start demo-actionable --title 'Actionable demo' --done-when 'Preview approved' \
  --named-by 'demo' --plan plan.md --items-file "$TMP_ROOT/actionable-items" >/dev/null || fail 'could not start demo-actionable'
captain_hold() { # captain_hold <task> <context-file>
  in_sync_home bash "$ROOT/bin/fm-captain-hold.sh" hold "$1" --title "Call $1" --category captain-only-fact \
    --reason "Decide $1." --context-file "$2" >/dev/null || fail "could not hold $1"
}
captain_hold demo-approve "$TMP_ROOT/ctx.json"
captain_hold demo-ready "$TMP_ROOT/ctx.json"
captain_hold demo-queued "$TMP_ROOT/ctx.json"
in_sync_home bash "$ROOT/bin/fm-tasks-axi.sh" add demo-prereq 'Agent prerequisite' --repo demo >/dev/null || fail 'could not add the prerequisite'
in_sync_home bash "$ROOT/bin/fm-tasks-axi.sh" block demo-queued --by demo-prereq >/dev/null || fail 'could not block the call by agent work'
captain_cards() { jq -r '[.section1[][].key] | sort | join(",")' "$TRUTH"; }
actionable_page="$TMP_ROOT/actionable.html"
refresh_actionable() { # one refresh: sync, build the page from the truth, verify the built page
  sync > "$TMP_ROOT/actionable-sync.out" 2>&1 || fail "actionable sync failed: $(<"$TMP_ROOT/actionable-sync.out")"
  printf '%s\n' '<section id="captain-door"></section><h2 id="doelen">Doelen</h2>' > "$actionable_page"
  python3 -I "$TOOLS/goal_drive.py" --truth "$TRUTH" --page "$actionable_page" || fail 'actionable page did not render'
}
refresh_actionable
want_now='demo-actionable/plain,demo-ready'
[ "$(captain_cards)" = "$want_now" ] || fail "agent-first items reached section 1: $(captain_cards)"
for hidden in demo-approve demo-actionable/approve demo-queued; do
  if grep -Fq "data-cockpit-captain=\"$hidden\"" "$actionable_page"; then fail "agent-first item rendered: $hidden"; fi
done
sync --verify-page "$actionable_page" > "$TMP_ROOT/actionable-verify.out" 2>&1 || fail "actionable page did not verify: $(<"$TMP_ROOT/actionable-verify.out")"
sync --captain-waiting > "$TMP_ROOT/actionable-waiting.out" || fail 'actionable audit failed'
if grep -Eq 'demo-approve|demo-queued|demo-actionable/approve' "$TMP_ROOT/actionable-waiting.out"; then
  fail "the audit asks for an agent-first item on the cockpit: $(<"$TMP_ROOT/actionable-waiting.out")"
fi
pass 'section 1: a captain item or held call with agent work before it is not rendered, audited as missing, or counted as a defect'

# Regression (4): two refreshes in a row make zero differences.
cp "$TRUTH" "$TMP_ROOT/actionable-truth.1"; cp "$actionable_page" "$TMP_ROOT/actionable-page.1"
refresh_actionable
cmp -s "$TMP_ROOT/actionable-truth.1" "$TRUTH" || fail 'the second refresh changed the truth'
cmp -s "$TMP_ROOT/actionable-page.1" "$actionable_page" || fail 'the second refresh changed the built page'
grep -q 'truth unchanged' "$TMP_ROOT/actionable-sync.out" || fail 'the second sync did not report an unchanged truth'
pass 'two refreshes in a row make zero differences in the truth file and the built page'

# The agent work finishes: the same cards appear at the next refresh, with no hand step.
in_sync_home bash "$ROOT/bin/fm-goal.sh" mark demo-actionable build 'done' -- 'landed via https://github.com/demo/repo/pull/7' >/dev/null || fail 'could not close build'
in_sync_home bash "$ROOT/bin/fm-tasks-axi.sh" 'done' demo-prereq >/dev/null || fail 'could not finish the prerequisite'
refresh_actionable
[ "$(captain_cards)" = 'demo-actionable/plain,demo-approve,demo-queued,demo-ready' ] \
  || fail "cards did not appear after the agent work finished: $(captain_cards)"
pass 'section 1: the cards of finished agent work appear at the next refresh'

# Regression (3): a corrected hold context changes the rendered card at the next refresh.
python3 -I - "$TMP_ROOT/ctx.json" "$TMP_ROOT/ctx-fixed.json" <<'PY'
import json, sys
card = json.load(open(sys.argv[1]))
card['question'] = 'Which shade of green?'
card['options'] = [{'value': 'mint', 'label': 'Mint', 'detail': 'The page turns mint green.'},
                   {'value': 'pine', 'label': 'Pine', 'detail': 'The page turns pine green.'}]
card['recommendation'] = 'mint'
json.dump(card, open(sys.argv[2], 'w'))
PY
jq -e '[.section1[][] | select(.key == "demo-ready") | .question] == ["Which colour? Check the result on the demo."]' "$TRUTH" >/dev/null || fail 'the wrong card text is not on the page yet'
ready_card() { # the rendered text of the demo-ready card
  python3 -I - "$actionable_page" <<'PY'
import re, sys
print(re.search(r'<article data-cockpit-captain="demo-ready".*?</article>', open(sys.argv[1]).read(), re.S)[0])
PY
}
ready_card | grep -Fq 'Which colour?' || fail 'the wrong card text is not on the page'
started=$(date +%s%N)
in_sync_home bash "$ROOT/bin/fm-captain-hold.sh" correct-card demo-ready --context-file "$TMP_ROOT/ctx-fixed.json" > "$TMP_ROOT/correct2.out" 2>&1 \
  || fail "correct-card failed: $(<"$TMP_ROOT/correct2.out")"
refresh_actionable
elapsed_ms=$(( ($(date +%s%N) - started) / 1000000 ))
ready_card | grep -Fq 'Which shade of green?' || fail 'the corrected text did not reach the page'
if ready_card | grep -Fq 'Which colour?'; then fail 'the old text is still on the card'; fi
ready_card | grep -Fq 'The page turns pine green.' || fail 'the corrected options did not reach the page'
sync --verify-page "$actionable_page" > "$TMP_ROOT/actionable-verify.out" 2>&1 || fail "corrected page did not verify: $(<"$TMP_ROOT/actionable-verify.out")"
printf 'corrected hold context to corrected card (one command and one refresh, synthetic fixture): %s ms\n' "$elapsed_ms"
in_sync_home bash "$ROOT/bin/fm-captain-hold.sh" correct-card demo-ready --context-file "$TMP_ROOT/ctx-fixed.json" 2>&1 | grep -Fq 'unchanged' \
  || fail 'repeating the same correction was not a no-op'
cp "$TRUTH" "$TMP_ROOT/actionable-truth.2"; cp "$actionable_page" "$TMP_ROOT/actionable-page.2"
refresh_actionable
cmp -s "$TMP_ROOT/actionable-truth.2" "$TRUTH" || fail 'a refresh after the correction changed the truth'
cmp -s "$TMP_ROOT/actionable-page.2" "$actionable_page" || fail 'a refresh after the correction changed the page'
pass 'correct-card: a corrected hold context changes the rendered card at the next refresh, with no hop through another worker'

echo "all cockpit-tools tests passed"
