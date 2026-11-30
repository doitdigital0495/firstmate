#!/usr/bin/env python3
"""Re-verify every goal item against reality and build the captain's list, with no AI call.

Rules and step order: .agents/skills/cockpit-refresh/SKILL.md. This help owns the mechanics.

Modes (read-only on the firstmate homes and on the forge):
  sync (default)      cockpit-sync.py --goal-home HOME --out truth.json [--page LIVE.html]
  audit waiting       cockpit-sync.py --captain-waiting --goal-home HOME [--out truth.json]
  verify a built page cockpit-sync.py --verify-page BUILT.html --out truth.json
  mark a page failed  cockpit-sync.py --banner-only "reason" --page LIVE.html
  check a Task card   cockpit-sync.py --check-card < context.json   (prints one problem per line, exit 1 if any;
                      what bin/fm-captain-hold.sh and bin/fm-goal.sh run before they write a Task card)

Scope (environment fallbacks are shown where available; environment lists are comma separated):
  --goal-home DIR      COCKPIT_GOAL_HOME  home that owns the goal records (required for sync)
  --goal-id ID         COCKPIT_GOAL_IDS   replace the goal selection with these ids (repeatable)
  --also-goal-id ID                       add a goal to the existing selection (repeatable)
  --exclude-goal RE    COCKPIT_GOAL_EXCLUDE  drop goals whose id matches this regular expression
  --home DIR           COCKPIT_HOMES      extra home read for tasks, holds and decisions (repeatable);
                                          the goal home and its registered local secondmate homes are always read
  --scope NAME         COCKPIT_SCOPE      select goals and captain entries for these projects or secondmates
                                          (repeatable; default everything). A goal matches if any item names
                                          a scoped project, or has no project and is owned by a scoped
                                          secondmate (or one registered for the project). Verify all items
                                          of matched goals. --goal-id explicitly selects goals instead;
                                          --exclude-goal always applies. Linked decisions stay in scope.
                                          Each captain entry belongs to one cockpit, named by the first of:
                                          a cockpit=NAME line in the hold body; its linked goal; the secondmate
                                          home that holds it; the hold's repo; its origin task's home and project;
                                          the hold or goal id prefix (goal items: the item project, else the goal's
                                          owners and projects, else the goal id prefix). A scoped sync lists only
                                          its own entries. Entries of no registered cockpit are listed, grouped as
                                          other_projects, only by the sync whose scope also names main.
  --out FILE           COCKPIT_TRUTH      the truth JSON; live default is HOME/state/cockpit-truth.json
                       (scoped refreshes use cockpit-truth.<scope>.json). Audit reads these files
                       from --state, HOME/state and each registered local secondmate's state
                       unless --out is supplied. Output: STATUS<TAB>KIND<TAB>KEY (STATUS is
                       MISSING or on-cockpit; agent-first holds and stale keys, which are defects for their
                       owners, are not listed). --goal-items-stdin audits only a goals[] array
                       supplied by the caller and appends a wake episode id for reached items.
  --state DIR          audit: override the local state directory (e.g. for the goal driver)
Page options:
  --page FILE          sync: remove the failure banner on success, add it on failure
  --section ID         id of the page's decisions section (repeatable; default captain-door, beslissingen)
  --ignore-question RE data-lavish-question values that are page controls, not captain questions

Exit codes: 0 ok, 1 verify found a stale page or a defect, 2 a source could not be read (truth file untouched).
Mismatches between goal marks and reality are findings: sync still exits 0 and lists them. Five kinds are defects
(incomplete-captain-card, captain-wait-not-captain-class, answered-not-marked, unrouted-decision-key,
stale-decision-key): --verify-page prints one DEFECT line per kind, in fix order, with count, owner, first keys and
the one fix, and exits 1. A wrong card text is corrected at its source with
`bin/fm-captain-hold.sh correct-card TASK --context-file FILE`; the next sync renders the corrected card.

truth JSON (schema fm-cockpit-truth.v1; no timestamps, so an unchanged world writes nothing):
  goals[]      {id, title, done_when, driven, items[]}
    drive_ready {ready, total, unknown} or {total} when not checked (fm-goal.sh owns readiness semantics).
               ON uses the owning home's age-, goal-, and item-revision-checked pace sample.
               OFF or missing readiness uses the read-only goal export projection; stale samples do not.
    pace       optional {running, idle, idle_minutes, waiting} from the owning home's state/goal-pace.json
               (ON only, same start and drive revision, snapshot no more than 10 minutes old)
    items[]    {id, title, owner, class, task, mark, status, task_state, last_line, flags[],
                pr: null | {url, state: merged|open|closed|unknown, draft, checks: passing|failing|pending|conflict|none}}
               status: done|running|startable|waiting|open-captain|dropped
               optional goal_item_title: goal-list label override from the item or its linked task metadata
  mismatches[] {key, kind, text, owner?}
               a needs-decision status key reaches section1 only through a captain hold or an open captain
               goal item; any other open key is listed here for firstmate to hold or resolve.
               owner names who fixes a defect kind (see exit codes)
  section1     {must[], can[], later[]}
               built from one test, can the captain act now: a hold or captain goal item is a card only when
               no agent work stands before it (an open blocker that is not itself a captain call, or a goal
               item waiting on or after an unfinished agent item) and its card is complete: title, Purpose,
               and either steps that each pass step_problems plus a quoted expected result (Task; the step
               standard is in bin/fm-captain-hold.sh --help) or at least two options each with its effect plus
               a recommendation (Question). Anything else is agent work for the goal pusher, or an
               incomplete-captain-card defect that names the step and the missing part (a) to (e); it is
               never rendered.
    entry      {key, aliases[], title, type: vraag|taak, about, question, goal_links:{id:title},
                options[{value,label,detail}], recommendation, blocks[], sources[]}
    Taak adds  steps:{record key:[authored steps in order]}, expected
    group      optional other_projects label, within its normal priority bucket
  out_of_scope number of holds and decisions left out by --scope or goal selection
  budget_lines[] one lean-memory line per home this cockpit shows, placed by the same --scope rule as captain
               entries (the goal home only when the scope names main; a secondmate when the scope names it or
               a project registered for it). Each measure is the owning script's answer for that home, or null
               when that script could not answer, never a zero:
               {home, queued {count, limit}, calls {count, limit, oldest_days}, memory {tokens, budget},
                data_bytes, sweep: null | {at, mode, counts {lapse, mirror, reply, rows, suggestions, archive, boards}, failed[]}}
               queued: bin/fm-tasks-axi.sh queued-count; calls: bin/fm-captain-hold.sh call-budget --count
               (oldest_days counts from its oldest created date); memory: bin/fm-startup-memory-budget.sh report;
               data_bytes: du -sk of the home's data/; sweep: bin/fm-reap.sh sweep-records-summary, null before
               the first sweep (the page says "no sweep yet") and a count the sweep could not measure is null
               (shown as ?). A truth without budget_lines predates the strip and asks nothing of its page.

Page contract checked by --verify-page:
  - section 1 is first and contains only the open captain cards, ordered must, can, later;
    captain goal items are omitted while an item: or external: wait or an after dependency
    names an unfinished non-captain item in the same goal;
    each stable key has one flat card, with the key kept out of the visible text
  - Question/Task cards show type, title, one Purpose paragraph, the question when set,
    and Goal, then choices
    with consequences and a marked recommendation, or numbered steps and expected result
  - a host answer form belongs directly inside its matching card and contributes controls,
    not a second copy of the question, options or context
  - a goal link resolves exactly once to a visible same-page goal card; unscoped goal
    references for Other Projects do not change the scoped goal views or counts
  - missing, out-of-order or stale fields, keyed content outside section 1 and answered or
    duplicate cards block publish;
    a page still carrying the old Dutch labels (Vraag, Taak, Waarvoor, Doel) is read as valid until it is
    rebuilt, and every rebuild writes English
  - the goal cards, drive KPI, per-goal KPI lines and all ring counts match the scoped truth.
    The lines show drive readiness separately from done/total, startable, running, waiting and waits on you.
    A pace marker is checked for presence only: its numbers are a clock sample that every sync renews.
    The line and card show sampled pace when available, with a warning for actionable idle over 10m.
    Each card has a closed "Alle stappen (N)" disclosure with its compact per-goal ring and every
    item, using goal_item_title if set or the text before the first " - " in title.
    The closed contents count as rendered.
  - the budget strip #fm-budget-lines (after the goal KPI lines) matches budget_lines exactly, so a page
    never shows another cockpit's home; the oldest-call age is the one clock value, fixed in the truth
  - every item, including dropped, has a status in its goal list, WBS box and Kanban card
  - span or SVG text slots with class fm-goal-item-status and data-fm-goal-item="GOAL/ITEM"
    show the verified status and label. WBS slots belong in a g[data-id] or .fm-goal-box
    under #wbs-blok or #wbs; Kanban slots belong in a .kb-card under #kanban. A Kanban card
    linked to a keyed WBS box by data-wbs uses that box's goal item key.
  - no failure banner is left on the page

Test seams: gh and az come from PATH; COCKPIT_CREW_STATE_BIN replaces bin/fm-crew-state.sh.
"""

import argparse
from concurrent.futures import ThreadPoolExecutor
import csv
import datetime
import html
import json
import os
from pathlib import Path
import re
import shutil
import stat
import subprocess
import sys
import tempfile
import time


# The shell entry point uses Python isolated mode, which omits the script directory.
sys.path.append(str(Path(__file__).resolve().parent))
from goal_drive import (CAPTAIN_BUCKETS, DECISION_SECTIONS, LABELS_NL, PAGE_CONTROL, TRUTH_SCHEMA, GoalPage, Node,
                        captain_entries, captain_goal_refs, captain_section, truth_path, verify_goal_views)


ROOT = Path(__file__).resolve().parents[2]
SCHEMA = TRUTH_SCHEMA
LIVE = {'working', 'parked', 'paused', 'blocked', 'unknown'}
CLOSED = {'done', 'dropped'}
BANNER = re.compile(r'<!-- fm-cockpit-sync -->.*?<!-- /fm-cockpit-sync -->', re.S)
PR_URL = (r'https://(?:github\.com/[A-Za-z0-9._-]+/[A-Za-z0-9._-]+/pull/\d+'
          r'|dev\.azure\.com/[^/\s]+/[^/\s]+/_git/[^/\s]+/pullrequest/\d+)')
GITHUB_PR = re.compile(r'https://github\.com/([A-Za-z0-9._-]+)/([A-Za-z0-9._-]+)/pull/(\d+)$')
ADO_PR = re.compile(r'https://dev\.azure\.com/([A-Za-z0-9._%-]+)/[^/\s]+/_git/[^/\s]+/pullrequest/(\d+)$')


class SyncError(Exception):
    """A source could not be read; nothing may be published from this pass."""


def home_env(home):
    env = {k: v for k, v in os.environ.items()
           if k not in ('FM_TASK_ID', 'FM_ROOT_OVERRIDE', 'FM_CONFIG_OVERRIDE', 'FM_PROJECTS_OVERRIDE')}
    env.update(FM_HOME=str(home), FM_STATE_OVERRIDE=str(home / 'state'),
               FM_DATA_OVERRIDE=str(home / 'data'), FM_CREW_STATE_NO_FORGE='1')
    return env


def run(cmd, what, env=None, timeout=120):
    try:
        result = subprocess.run(cmd, capture_output=True, text=True, env=env, timeout=timeout)
    except (OSError, subprocess.TimeoutExpired) as exc:
        raise SyncError(f'{what}: {exc}') from exc
    if result.returncode != 0:
        raise SyncError(f'{what} failed ({result.returncode}): {(result.stderr or result.stdout).strip()[:300]}')
    return result.stdout


def plain(text, limit=300):
    text = re.sub(r'[\w.+-]+@[\w-]+\.[\w.]+', '[e-mail]', text or '')
    text = re.sub(r'/home/\S+/([^/\s]+)', r'\1', text)
    text = ' '.join(text.split())
    return text if len(text) <= limit else text[:limit - 4].rsplit(' ', 1)[0] + ' ...'


# ---------- homes ----------
def secondmates(goal_home):
    """[(id, home, [projects])] from the goal home's registry, parsed by its owning library."""
    registry = goal_home / 'data' / 'secondmates.md'
    if not registry.is_file():
        return []
    script = ('. "$1"; while IFS= read -r l || [ -n "$l" ]; do case "$l" in "- "*) ;; *) continue ;; esac; '
              'secondmate_registry_parse_line "$l" || continue; [ "$SECONDMATE_REGISTRY_REMOTE" = 0 ] || continue; '
              'printf "%s\\t%s\\t%s\\n" "$SECONDMATE_REGISTRY_ID" "$SECONDMATE_REGISTRY_HOME" '
              '"$SECONDMATE_REGISTRY_PROJECTS"; done < "$2"')
    out = run(['bash', '-c', script, '_', str(ROOT / 'bin' / 'fm-secondmate-registry-lib.sh'), str(registry)],
              'secondmate registry')
    rows = []
    for line in out.splitlines():
        sm, home, projects = line.split('\t')
        rows.append((sm, Path(home.strip()), [p.strip() for p in projects.split(',') if p.strip()]))
    return rows


def read_meta(path):
    meta = {}
    for line in path.read_text(encoding='utf-8', errors='replace').splitlines():
        key, sep, value = line.partition('=')
        if sep:
            meta[key] = value
    return meta


def status_lines(home, task):
    try:
        text = (home / 'state' / f'{task}.status').read_text(encoding='utf-8', errors='replace')
    except FileNotFoundError:
        return []
    return [line for line in text.splitlines() if line.strip()]


def find_task(homes, task, owner):
    """The home that holds the task: the item owner's home first, then any home with meta, then any log."""
    ordered = sorted(homes, key=lambda h: h[0] != owner)
    for name, home in ordered:
        if (home / 'state' / f'{task}.meta').is_file():
            return name, home, read_meta(home / 'state' / f'{task}.meta')
    for name, home in ordered:
        if (home / 'state' / f'{task}.status').is_file():
            return name, home, None
    return None, None, None


def crew_state(home, task):
    binary = os.environ.get('COCKPIT_CREW_STATE_BIN') or str(ROOT / 'bin' / 'fm-crew-state.sh')
    out = run(['bash', binary, task], f'crew state of {task}', env=home_env(home))
    match = re.match(r'state: (\w+) ', out.strip())
    if not match:
        raise SyncError(f'crew state of {task}: unreadable answer {out.strip()[:120]!r}')
    return match.group(1)


# ---------- forge ----------
def rollup(state):
    return {'SUCCESS': 'passing', 'FAILURE': 'failing', 'ERROR': 'failing',
            'PENDING': 'pending', 'EXPECTED': 'pending'}.get(state, 'none')


def unknown_pr(url):
    return {'url': url, 'state': 'unknown', 'draft': False, 'checks': 'none'}


def github_prs(urls):
    result = {}
    for start in range(0, len(urls), 40):
        chunk = urls[start:start + 40]
        parts = []
        for n, url in enumerate(chunk):
            owner, repo, number = GITHUB_PR.match(url).groups()
            parts.append(f'p{n}: repository(owner:"{owner}",name:"{repo}"){{pullRequest(number:{number})'
                         '{state isDraft mergeable commits(last:1){nodes{commit{statusCheckRollup{state}}}}}}')
        try:
            done = subprocess.run(['gh', 'api', 'graphql', '-f', 'query=query{' + ' '.join(parts) + '}'],
                                  capture_output=True, text=True, timeout=90)
            answer = json.loads(done.stdout)
            data = answer['data']
            assert isinstance(data, dict)
        except (OSError, subprocess.TimeoutExpired, ValueError, KeyError, AssertionError) as exc:
            raise SyncError(f'GitHub pull request read failed: {exc!r}'[:300]) from exc
        hard = [e for e in answer.get('errors', []) if e.get('type') != 'NOT_FOUND']
        if hard:
            raise SyncError('GitHub pull request read failed: ' + str(hard[0].get('message'))[:200])
        for n, url in enumerate(chunk):
            pr = (data.get(f'p{n}') or {}).get('pullRequest')
            if not pr:
                result[url] = unknown_pr(url)
                continue
            commit = ((pr.get('commits') or {}).get('nodes') or [{}])[0].get('commit') or {}
            checks = rollup((commit.get('statusCheckRollup') or {}).get('state'))
            if pr['state'] == 'OPEN' and pr.get('mergeable') == 'CONFLICTING':
                checks = 'conflict'
            result[url] = {'url': url, 'state': pr['state'].lower(), 'draft': bool(pr.get('isDraft')),
                           'checks': checks}
    return result


def ado_pr(url):
    org, number = ADO_PR.match(url).groups()
    az = shutil.which('az') or str(Path.home() / '.local' / 'bin' / 'az')
    base = ['--id', number, '--organization', f'https://dev.azure.com/{org}', '-o', 'json']
    try:
        pr = json.loads(run([az, 'repos', 'pr', 'show', *base], f'Azure DevOps pull request {number}'))
    except SyncError as exc:
        if 'does not exist' in str(exc) or 'TF401180' in str(exc):
            return unknown_pr(url)
        raise
    except ValueError as exc:
        raise SyncError(f'Azure DevOps pull request {number}: unreadable answer') from exc
    state = {'completed': 'merged', 'active': 'open', 'abandoned': 'closed'}.get(pr.get('status'), 'unknown')
    checks = 'none'
    if state == 'open':
        policies = json.loads(run([az, 'repos', 'pr', 'policy', 'list', *base],
                                  f'Azure DevOps policies of pull request {number}'))
        found = {p.get('status') for p in policies if (p.get('configuration') or {}).get('isBlocking')}
        if pr.get('mergeStatus') == 'conflicts':
            checks = 'conflict'
        elif found & {'rejected', 'broken'}:
            checks = 'failing'
        elif found & {'running', 'queued'}:
            checks = 'pending'
        elif found:
            checks = 'passing'
    return {'url': url, 'state': state, 'draft': bool(pr.get('isDraft')), 'checks': checks}


def read_prs(urls):
    urls = sorted(set(urls))
    result = github_prs([u for u in urls if GITHUB_PR.match(u)])
    ado = [u for u in urls if ADO_PR.match(u)]
    with ThreadPoolExecutor(max_workers=4) as pool:
        result.update(zip(ado, pool.map(ado_pr, ado)))
    for url in urls:
        result.setdefault(url, unknown_pr(url))
    return result


# ---------- goals ----------
def project_names(names):
    return {name.rstrip('/').rsplit('/', 1)[-1].casefold() for name in names if name}


def scope_members(scope, mates):
    """(projects, owners) a scope selects: its projects, its secondmates and those registered for them."""
    projects = project_names(scope)
    selectors = {name.casefold() for name in scope}
    for sm, _, names in mates:
        if sm.casefold() in selectors:
            projects |= project_names(names)
    owners = {sm.casefold() for sm, _, names in mates if project_names(names) & projects}
    return projects, (owners | selectors | projects) - {'main', 'captain'}


class Scope:
    """Which cockpit a captain item belongs to; the --scope help owns the rule."""

    def __init__(self, scope, mates):
        self.scoped = bool(scope)
        projects, owners = scope_members(scope, mates)
        self.members = (projects | owners) - {'main', 'captain'}
        self.hosts_other = 'main' in {name.casefold() for name in scope}
        self.cockpits = {n for sm, _, names in mates for n in {sm.casefold()} | project_names(names)}

    def kind(self, *sources):
        """native, foreign (another cockpit's) or other (no cockpit's): the first source naming a cockpit decides."""
        if not self.scoped:
            return 'native'
        for names in sources:
            names = project_names(names)
            if names & self.members:
                return 'native'
            if names & self.cockpits:
                return 'foreign'
        return 'other'

    def shows(self, kind):
        return kind == 'native' or (kind == 'other' and self.hosts_other)


def id_prefix(name):
    return name.split('-', 1)[0]


def goal_item_sources(goal, item):
    if item.get('project'):
        return [[item['project']]]
    return [[item['owner']], [n for i in goal['items'] for n in (i.get('project'), i['owner'])], [id_prefix(goal['id'])]]


def export_goals(goal_home, ids, also_ids, exclude, scope, mates, state=None, *, with_drive_ready=False):
    env = home_env(goal_home)
    if state is not None:
        env['FM_STATE_OVERRIDE'] = str(state)
    cmd = ['bash', str(ROOT / 'bin' / 'fm-goal.sh'), 'export']
    if with_drive_ready:
        cmd.append('--with-drive-ready')
    out = run(cmd, 'goal export', env=env)
    try:
        snapshot = json.loads(out)
        assert snapshot['schema'] == 'fm-goal-export.v1'
    except (ValueError, KeyError, AssertionError) as exc:
        raise SyncError('goal export: unsupported answer') from exc
    projects, owners = scope_members(scope, mates)

    def in_scope(item):
        if item.get('project'):
            return bool(project_names([item['project']]) & projects)
        return item['owner'].casefold() in owners

    goals, dropped = [], []
    for goal in snapshot['goals']:
        selected = goal['id'] in ids if ids else not scope or any(map(in_scope, goal['items']))
        wanted = (selected or goal['id'] in also_ids) and not (exclude and re.search(exclude, goal['id']))
        (goals if wanted else dropped).append(goal)
    return goals, dropped


def deferred_until(kind, target, now):
    """True when a wait is `until:<epoch>` and that date has not passed yet."""
    return kind == 'until' and target.isdigit() and now < int(target)


def agent_open_ids(goal):
    return {item['id'] for item in goal['items']
            if item['class'] != 'captain' and item.get('status', item['state']) not in CLOSED}


def agent_first(item, agent_open):
    """True when agent work still stands before a captain item: it is agent work, never the captain's page."""
    kind, _, target = (item.get('wait_on') or '').partition(':')
    return (kind in ('item', 'external') and target in agent_open) or not agent_open.isdisjoint(item.get('after') or [])


def goal_links(goals):
    """task or item id -> [(goal, item)] it belongs to."""
    links = {}
    for goal in goals:
        for item in goal['items']:
            for name in {item['id'], item['task']} - {None}:
                links.setdefault(name, []).append((goal, item))
    return links


def hold_agent_first(row, held, links):
    """A held captain call has agent work before it: an open blocker that is not itself a captain call,
    or a linked captain goal item that waits on agent work."""
    blockers = [b for b in re.split(r'[,\s]+', row.get('blocked_by') or '') if b not in ('', '-', 'none')]
    return (any(b not in held for b in blockers)
            or any(i['class'] == 'captain' and agent_first(i, agent_open_ids(g)) for g, i in links.get(row['id'], [])))


def waiting_goal_items(goals):
    now = int(time.time())
    for goal in goals:
        agent_open = agent_open_ids(goal)
        for item in goal['items']:
            if item['state'] in CLOSED:
                continue
            wait = item.get('wait_on') or ''
            kind, _, target = wait.partition(':')
            explicit = item['state'] == 'waiting' and wait.startswith('captain:')
            if item['class'] == 'captain':
                if (agent_first(item, agent_open)
                        or (item['state'] == 'waiting' and deferred_until(kind, target, now))):
                    continue
            elif not explicit:
                continue
            yield f'{goal["id"]}/{item["id"]}', goal, item, target if explicit else None


def coverage_paths(home, state):
    """Truth files of the audited home, its goal view and its registered local secondmates."""
    states = [state, home / 'state', *(mate / 'state' for _, mate, _ in secondmates(home))]
    return list(dict.fromkeys(path for s in states
                              for path in [s / 'cockpit-truth.json', *sorted(s.glob('cockpit-truth.*.json'))]))


def audit_captain_waiting(args):
    home = Path(args.goal_home).resolve()
    state = args.state or home / 'state'
    sources, stale = set(), set()  # a stale key is its writer's defect to resolve, not a card the cockpit lacks
    for path in [Path(args.out)] if args.out else coverage_paths(home, state):
        if path.is_symlink() or not path.is_file():
            continue
        truth = json.loads(path.read_text(encoding='utf-8'))
        if truth.get('schema') != SCHEMA:
            raise SyncError(f'{path} is not a {SCHEMA} file')
        stale |= {m['key'] for m in truth['mismatches'] if m['kind'] == 'stale-decision-key'}
        for bucket in CAPTAIN_BUCKETS:
            for e in truth['section1'][bucket]:
                if e.get('type') in ('vraag', 'taak'):
                    sources.update(e['sources'])
                    continue
                steps = e.get('steps') or {}
                for source in e['sources']:
                    if ((source.startswith('goal item ') and steps.get(source.removeprefix('goal item ')))
                            or (source.startswith('captain hold ') and steps.get(source.split()[2]))
                            or (source.startswith('needs-decision ') and steps)):
                        sources.add(source)

    if args.goal_items_stdin:
        goals = json.load(sys.stdin)
    else:
        goals, _ = export_goals(home, set(), set(), None, [], [], state)
    rows = []

    def emit(present, kind, key, episode=''):
        rows.append(('on-cockpit' if present else 'MISSING', kind, key, episode))

    now = int(time.time())
    for key, goal, item, wait in waiting_goal_items(goals):
        reached = goal['driven'] and (wait or (not item['waiting_on'] and (item['until'] or now) >= now))
        episode = (f'{goal["started_epoch"]}:{goal["drive_revision"]}:{item["since"]}:{wait or "captain"}'
                   if reached else '')
        emit(f'goal item {key}' in sources, 'goal', key, episode)
        if wait and item['class'] != 'captain':
            emit(False, 'goal-class', key, episode)
    if not args.goal_items_stdin:
        holds = captain_hold_rows(home)
        links, held = goal_links(goals), {row['id'] for row in holds}
        for row in holds:
            task = row['id']
            if not hold_agent_first(row, held, links):
                emit(f'captain hold {task} (main)' in sources, 'hold', task)
        reserved, decisions = open_decisions(home, state)
        for task, key, _ in decisions:
            if key != 'default' and not key.startswith(reserved) and key not in stale:
                emit(f'needs-decision {key} ({task})' in sources, 'decision', f'{task}/{key}')
    for row in rows:
        print('\t'.join(row if args.goal_items_stdin else row[:3]))


def item_pr_url(item, meta, lines):
    if item.get('pr'):
        return item['pr']
    if meta and re.fullmatch(PR_URL, meta.get('pr', '')):
        return meta['pr']
    for line in reversed(lines):
        match = line.startswith('done') and re.search(PR_URL, line)
        if match:
            return match.group(0)
    return None


def verify_item(item, task_state, pr, must_wait):
    """(verified status, [(kind, text)]) for one item from its mark, its live task and its pull request."""
    mark, captain = item['state'], item['class'] == 'captain'
    number = pr and pr['url'].rsplit('/', 1)[-1]
    merged, state = bool(pr) and pr['state'] == 'merged', pr and pr['state']
    flags = []
    if state == 'unknown':
        flags.append(('pr-unreadable', f'PR {number} could not be read'))
    if mark == 'dropped':
        if state == 'open':
            flags.append(('dropped-pr-open', f'marked dropped, PR {number} still open'))
        return 'dropped', flags
    if mark == 'done':
        if task_state == 'working':
            flags.append(('done-worker-running', 'marked done, its worker is still working'))
        if state in ('open', 'closed'):
            flags.append(('done-pr-not-merged', f'marked done, PR {number} is {state} and not merged'))
            return 'waiting', flags
        return 'done', flags
    live = task_state in LIVE
    if must_wait:
        status = 'waiting'
    elif item['startable']:
        status = 'startable'
    elif captain and mark == 'open':
        status = 'open-captain'
    elif mark == 'running' and live:
        status = 'running'
    else:
        status = 'waiting'
    if merged and task_state in ('done', 'none'):
        flags.append(('pr-merged-not-marked', f'marked {mark}, PR {number} already merged'))
        return 'done', flags
    if merged and live:
        flags.append(('pr-merged-task-live', f'PR {number} merged, task still {task_state}'))
        return 'waiting' if must_wait else 'running', flags
    if task_state == 'working':
        if mark != 'running':
            flags.append(('worker-running-not-marked', f'marked {mark}, a worker is running'))
        return 'waiting' if must_wait else 'running', flags
    if task_state == 'failed':
        flags.append(('task-failed', f'marked {mark}, its task failed'))
    elif mark == 'running' and not live:
        flags.append(('running-no-live-task', 'marked running, no live task'))
    elif task_state == 'done':
        tail = f'PR {number} is {state}' if pr else 'no PR'
        flags.append(('task-done-not-marked', f'marked {mark}, its task is done ({tail})'))
    if (mark == 'waiting' and not captain and (item.get('wait_on') or '').startswith('external:')
            and not live):
        flags.append(('external-wait-no-live-task', 'external wait has no live worker'))
    return status, flags


def build_goals(goals, homes, deciding_tasks, samples, fresh):
    found, wanted = {}, []
    for goal in goals:
        for item in goal['items']:
            name, home, meta = find_task(homes, item['task'], item['owner']) if item.get('task') else (None, None, None)
            lines = status_lines(home, item['task']) if home else []
            # A linked work PR is not evidence that the captain took his own step.
            url = item_pr_url(item, meta, lines) if item['class'] != 'captain' else None
            found[goal['id'], item['id']] = (name, home, meta, lines, url)
            if meta is not None:
                wanted.append((home, item['task']))
    wanted = sorted(set(wanted), key=str)
    with ThreadPoolExecutor(max_workers=6) as pool:
        states = dict(zip(wanted, pool.map(lambda pair: crew_state(*pair), wanted)))
    prs = read_prs([v[4] for v in found.values() if v[4]])
    out, mismatches = [], []
    for goal in goals:
        items, held_items = [], set()
        for item in goal['items']:
            name, home, meta, lines, url = found[goal['id'], item['id']]
            task_state = states.get((home, item.get('task')), 'none')
            pr = prs.get(url) if url else None
            must_wait = task_state in {'parked', 'blocked'} or (home, item.get('task')) in deciding_tasks
            if must_wait:
                held_items.add(item['id'])
            status, flags = verify_item(item, task_state, pr, must_wait)
            items.append({'id': item['id'], 'title': item['title'], 'owner': item['owner'], 'class': item['class'],
                          'task': item.get('task'), 'after': item.get('after') or [], 'mark': item['state'],
                          'status': status, 'task_state': task_state, 'state': item['state'],
                          'project': item.get('project'), 'wait_on': item.get('wait_on'),
                          'last_line': plain(lines[-1]) if lines else '', 'pr': pr, 'flags': [f[0] for f in flags]})
            if item.get('captain_card'):
                items[-1]['captain_card'] = item['captain_card']
            override = item.get('goal_item_title') or (meta or {}).get('goal_item_title')
            if override:
                items[-1]['goal_item_title'] = override
            mismatches += [{'key': f'{goal["id"]}/{item["id"]}', 'kind': kind, 'text': text} for kind, text in flags]
        # reality may have closed a dependency the record still shows open
        closed = {i['id'] for i in items if i['status'] in CLOSED}
        for item in items:
            if (goal.get('driven') and item['id'] not in held_items
                    and item['status'] == 'waiting' and item['mark'] == 'open'
                    and item['class'] == 'drive' and item['after'] and set(item['after']) <= closed):
                item['status'] = 'startable'
        row = (samples or {}).get(goal['id'], {})
        result = {'id': goal['id'], 'title': goal['title'], 'done_when': goal['done_when'],
                  'driven': goal.get('driven'), 'items': items,
                  'drive_ready': goal_readiness(goal, row, fresh, samples is not None)}
        pace = goal_pace(goal, row) if fresh else None
        if pace is not None:
            result['pace'] = pace
        out.append(result)
    return out, mismatches


# ---------- captain's list ----------
def tasks_axi(home, args):
    return run(['bash', str(ROOT / 'bin' / 'fm-tasks-axi.sh'), *args], f'backlog of {home}', env=home_env(home))


def held_rows(home):
    out = tasks_axi(home, ['list', '--state', 'held', '--limit', '1000', '--fields', 'hold_kind,hold_until,blocked_by'])
    lines = out.splitlines()
    for n, line in enumerate(lines):
        header = re.match(r'tasks\[(\d+)\]\{([^}]*)\}:$', line)
        if header:
            count, fields = int(header.group(1)), header.group(2).split(',')
            body = [row.strip() for row in lines[n + 1:n + 1 + count]]
            rows = [dict(zip(fields, values)) for values in csv.reader(body, escapechar='\\', doublequote=False)]
            if len(rows) != count or any(len(r) != len(fields) for r in rows):
                raise SyncError(f'backlog of {home}: held list is unreadable')
            return rows
    if re.search(r'^count: 0\b', out, re.M) or re.search(r'^tasks(\[0\])?:', out, re.M):
        return []
    raise SyncError(f'backlog of {home}: unexpected held list')


def show_task(home, task):
    record = {}
    for line in tasks_axi(home, ['show', task, '--full']).splitlines():
        match = re.match(r'  ([a-z_]+): (.*)$', line)
        if match:
            value = match.group(2)
            if value.startswith('"'):
                try:
                    value = json.loads(value)
                except ValueError:
                    value = value.strip('"')
            record[match.group(1)] = value
    if not record:
        raise SyncError(f'backlog of {home}: task {task} is unreadable')
    return record


def backlog_records(home):
    """{task id: its record text} from the backlog and the done archive."""
    records = {}
    for name in ('done-archive.md', 'backlog.md'):
        path = home / 'data' / name
        if path.is_file():
            for block in re.split(r'^(?=- |## )', path.read_text(encoding='utf-8'), flags=re.M):
                match = re.match(r'- (?:\[.\] )?([A-Za-z0-9._-]+) - ', block)
                if match:
                    records[match.group(1)] = block
    return records


def question_context(body):
    lines = [line.strip() for line in body.splitlines() if line.strip()]
    if (len(lines) < 2 or not lines[0].startswith('Captain hold set: ')
            or not lines[1].startswith('Captain question context: ')):
        return {}
    try:
        value = json.loads(lines[1].split(': ', 1)[1])
        if not isinstance(value, dict):
            return {}
        resolutions = sum(line in ('Resolution recorded by fm-captain-hold.', 'Resolution recorded by fm-decision-hold.')
                          for line in lines)
        stamp = lines[0].removeprefix('Captain hold set: ')
        return value if value.get('lifecycle') in (None, f'{stamp}#{resolutions}') else {}
    except ValueError:
        return {}


def open_decisions(home, state=None):
    script = ('. "$1"; printf "#\\t%s\\n" "${FM_CLASSIFY_RESERVED_KEY_PREFIXES:-$FM_CLASSIFY_RESERVED_KEY_PREFIXES_DEFAULT}"; '
              'for f in "$2"/*.status; do t=${f##*/}; t=${t%.status}; [ -f "$2/$t.meta" ] || continue; '
              'status_open_decisions "$f" | while IFS= read -r l || [ -n "$l" ]; do printf "%s\\t%s\\n" "$t" "$l"; done; done')
    out = run(['bash', '-c', script, '_', str(ROOT / 'bin' / 'fm-classify-lib.sh'), str(state or home / 'state')],
              f'open decisions of {home}', env=home_env(home), timeout=300)
    reserved, rows = ('remote-reply-continuity-',), []
    for line in out.splitlines():
        parts = line.split('\t', 3)
        if parts[0] == '#':
            reserved += tuple(parts[1].split())
        elif len(parts) == 4 and parts[2] == 'needs-decision':
            rows.append((parts[0], parts[1], parts[3]))
    return reserved, rows


def entry(key, title, about='', question='', options=(), recommendation=None, source=''):
    return {'key': key, 'aliases': [], 'title': plain(title, 200), 'about': plain(about, 1220),
            'question': plain(question, 600),
            'options': [{'value': str(o.get('value') or ''), 'label': str(o.get('label') or o.get('value') or ''),
                         'detail': plain(str(o.get('detail') or ''), 400)} for o in options if isinstance(o, dict)],
            'recommendation': recommendation, 'blocks': [], 'sources': [source]}


def captain_fields(row, context, *, task=False, fallback=''):
    row['type'] = 'taak' if task else 'vraag'
    row['has_context'] = bool(context.get('about') and context.get('purpose'))
    about = context.get('about') or fallback
    row['about'] = plain(' '.join(filter(None, (about, context.get('purpose')))), 1220)
    if task:
        steps = context.get('steps') or []
        if not steps and context.get('question'):
            steps = [m[1] for line in context['question'].splitlines() if (m := re.match(r'^\s*\d+[.)]\s+(.+)', line))]
        row['steps'] = {row['key']: [plain(s, 400) for s in steps]}
        row['expected'] = plain(context.get('expected') or '', 600)
    return row


# One owner of "is this Task step exact enough for a person who knows nothing". The check is a few regexes, no
# model call. bin/fm-captain-hold.sh and bin/fm-goal.sh refuse a vague step at write time through --check-card,
# and the renderer reports one as incomplete-captain-card; both use step_problems below.
QUOTED = re.compile(r'"[^"\n]+"|\u201c[^\u201d\n]+\u201d')
STEP_URL = re.compile(r'https://(?!(?:localhost|127\.|0\.0\.0\.0|10\.|192\.168\.|\[::1\]))[^\s"<>\u201c\u201d]{4,}', re.I)
STEP_PATH = re.compile(r'[^\s>][^>\n]*\s>\s[^>\n]*[^\s>]')
STEP_ACCOUNT = re.compile(r'\b(?:(?:signed|logged)[ -]in|(?:sign|log)[ -]?in)\s+(?:as|with|using)\s+\S+'
                          r'|\bno\s+(?:sign|log)[ -]?in\b|\bwithout\s+(?:signing|logging)\s+in\b|\bnot\s+signed\s+in\b', re.I)
STEP_SECRET = re.compile(r'\b(?:password|passwd|passcode|token|secret|api[ _-]?key)\s*(?::|=|is)\s*\S+', re.I)
STEP_RESULT = re.compile(r'\b(?:you\s+(?:should\s+|will\s+|must\s+)?see|should\s+(?:see|show|read|display)|shows?|displays?|'
                         r'reads?|says?|appears?|lists?|result)\b', re.I)
STEP_ACT = re.compile(r'\b(?:click|press|tap|select|choose|tick|toggle|check|fill|type|enter|paste|upload|drag|switch)\b', re.I)
STEP_ENTER = re.compile(r'\b(?:type|enter|fill|paste|input|write)\b', re.I)
STEP_PARTS = {'a': 'full https:// URL (or Application > Menu > "Button" path)',
              'b': 'account to sign in as', 'c': 'quoted label of each control',
              'd': 'quoted text to enter', 'e': 'quoted result to see'}


def step_problems(step):
    """The parts (a) to (e) a Task step lacks, in order; empty when a person who knows nothing can follow it."""
    step = re.sub(r'\bpress(?:es)?\s+enter\b', 'press the key', step, flags=re.I)
    cue = STEP_RESULT.search(step)
    action, result = (step[:cue.start()], step[cue.start():]) if cue else (step, '')
    missing = []
    web = STEP_URL.search(step)
    if not web and not STEP_PATH.search(step):
        missing.append('a')
    if not STEP_ACCOUNT.search(step) or STEP_SECRET.search(step):
        missing.append('b')
    quotes = QUOTED.findall(action)
    if not quotes and (STEP_ACT.search(action) or not web):
        missing.append('c')
    if STEP_ENTER.search(action) and len(quotes) < 2:
        missing.append('d')
    if not QUOTED.search(result):
        missing.append('e')
    return missing


# plain() masks every e-mail address on the page as "[e-mail]", so a card that carries one shows the captain a
# placeholder where the account should be. This is the same pattern as plain(), kept apart so the masking stays as is.
STEP_EMAIL = re.compile(r'[\w.+-]+@[\w-]+\.[\w.]+')
EMAIL_ADVICE = 'contains an e-mail address, which the page masks as "[e-mail]"; write the account by role or login name (for example "your Geris admin login") instead'


def card_step_problems(steps, expected):
    """Plain-language problems of a Task card's steps and expected result; one item per failing step."""
    if not steps:
        return ['Steps']
    out = []
    for number, step in enumerate(steps, 1):
        parts = step_problems(step)
        if parts:
            out.append(f'Step {number} lacks ' + ' and '.join(f'({p}) {STEP_PARTS[p]}' for p in parts))
        if STEP_EMAIL.search(step):
            out.append(f'Step {number} {EMAIL_ADVICE}')
    if not expected:
        out.append('Expected result')
    else:
        if not QUOTED.search(expected):
            out.append('Expected result lacks (e) quoted heading, label, number or state')
        if STEP_EMAIL.search(expected):
            out.append(f'Expected result {EMAIL_ADVICE}')
    return out


def missing_captain_fields(row):
    missing = []
    if not row['title']:
        missing.append('Title')
    if not row.get('has_context'):
        missing.append('Purpose')
    if row['type'] == 'taak':
        missing += card_step_problems([s for texts in row['steps'].values() for s in texts], row.get('expected'))
    else:
        if len(row['options']) < 2 or any(not option['label'] or not option['value'] for option in row['options']):
            missing.append('Options')
        if any(not option['detail'] for option in row['options']):
            missing.append('Effect per option')
        if row['recommendation'] not in {option['value'] for option in row['options']}:
            missing.append('Recommendation')
    return missing


def item_owner(goal, item):
    return f'{item.get("owner") or "unassigned"} (goal {goal["id"]})'


def card_owner(row):
    """Who must complete an incomplete card: the home that holds the call, or the goal item's owner."""
    source = next(iter(row['sources']), '')
    hold = re.fullmatch(r'captain hold (\S+) \((.+)\)', source)
    return f'home {hold[2]}' if hold else source


def captain_hold_rows(home):
    has_backlog = (home / 'data' / 'backlog.md').is_file() or (home / '.tasks.toml').is_file()
    return [r for r in held_rows(home) if r.get('hold_kind') == 'captain'] if has_backlog else []


def captain_list(goals, dropped, homes, scope, sm_projects, decisions, extra_waits):
    """scope is a Scope."""
    links = goal_links(goals)
    dropped_links = {}
    for goal in dropped:
        for item in goal['items']:
            for name in {item['id'], item.get('task')} - {None}:
                dropped_links.setdefault(name, []).append(goal)
    foreign = dropped_links.keys() - links.keys()

    def waiting_on_item(goal, item):
        return [i for i in goal['items'] if item['id'] in i['after'] and i.get('status', i['state']) not in CLOSED]

    def home_names(name):
        return [] if name == 'main' else [name, *sm_projects.get(name, [])]

    def origin_names(task):
        return next(([read_meta(h / 'state' / f'{task}.meta').get('project'), *home_names(n)] for n, h in homes
                     if task and (h / 'state' / f'{task}.meta').is_file()), [])

    buckets, order, skipped, mismatches = {}, [], 0, []

    def add(bucket, new, *aliases):
        keys = [new['key'], *aliases]
        old = next((buckets[k] for k in keys if k in buckets), None)
        if old is None:
            old = {'bucket': bucket, 'entry': new}
            order.append(old)
        else:
            old['bucket'] = min(old['bucket'], bucket, key=('must', 'can', 'later').index)
            have = old['entry']
            for field in ('about', 'question', 'options', 'recommendation'):
                have[field] = have[field] or new[field]
            have['blocks'] += [b for b in new['blocks'] if b not in have['blocks']]
            have['sources'] += [s for s in new['sources'] if s not in have['sources']]
            if new.get('type') == have.get('type'):
                if not have.get('has_context') and new.get('has_context'):
                    have['about'], have['has_context'] = new['about'], True
                if have['type'] == 'taak':
                    if not any(have['steps'].values()) and any(new['steps'].values()):
                        have['steps'] = new['steps']
                    have['expected'] = have['expected'] or new['expected']
            have.setdefault('goal_links', {}).update(new.get('goal_links', {}))
            if new.get('other_project'):
                have['other_project'] = True
        for key in keys:
            buckets[key] = old
            if key != old['entry']['key'] and key not in old['entry']['aliases']:
                old['entry']['aliases'].append(key)

    today = datetime.date.today().isoformat()
    waits = list(waiting_goal_items(goals)) + extra_waits
    held, known, rows_by_home = set(), {}, {}
    for name, home in homes:
        known.update(backlog_records(home))
        has_backlog = (home / 'data' / 'backlog.md').is_file() or (home / '.tasks.toml').is_file()
        rows_by_home[name] = held_rows(home) if has_backlog else []
        held |= {r['id'] for r in rows_by_home[name] if r.get('hold_kind') == 'captain'}
    blockers = {}
    for rows in rows_by_home.values():
        for row in rows:
            for other in re.split(r'[,\s]+', row.get('blocked_by', '')):
                blockers.setdefault(other, []).append(row['id'])

    for name, home in homes:
        rows = [row for row in rows_by_home[name]
                if row.get('hold_kind') == 'captain' and not hold_agent_first(row, held, links)]
        # the list truncates titles and bodies and omits the repo, so each held record is shown in full
        with ThreadPoolExecutor(max_workers=8) as pool:
            records = list(pool.map(lambda row: show_task(home, row['id']), rows))
        for row, record in zip(rows, records):
            task = row['id']
            body = record.get('body', '')
            explicit = re.search(r'^cockpit=(\S+)$', body, re.M)
            origin = re.search(r'^Captain hold origin: (\S+)', body, re.M)
            origin = origin.group(1) if origin else ''
            linked = [(g, i) for _, g, i, ref in waits if task in (ref, i['task'], i['id'])]
            if explicit:
                kind = scope.kind([explicit.group(1)])
            elif task in links:
                kind = 'native'
            elif linked:
                kind = 'other' if all(i.get('other_project') for _, i in linked) else 'native'
            elif task in foreign:
                kind = 'foreign'
            else:
                kind = scope.kind(home_names(name), [record.get('repo')], origin_names(origin),
                                  [id_prefix(task)], [id_prefix(origin)])
            if not scope.shows(kind):
                skipped += 1
                continue
            other = kind == 'other'
            context = question_context(body)
            action = context.get('action') is True
            new = entry(task, record.get('title', task), question=context.get('question') or '',
                        options=context.get('options') or [], recommendation=context.get('recommendation'),
                        source=f'captain hold {task} ({name})')
            captain_fields(new, context, task=action, fallback=record.get('hold_reason') or '')
            linked_goals = [g for g, _ in linked] or (dropped_links.get(task, []) if other else [])
            new['goal_links'] = {g['id']: g['title'] for g in linked_goals}
            new['other_project'] = other
            aliases, blocked = [], False
            for goal, item in links.get(task, []):
                blocked = True
                new['goal_links'][goal['id']] = goal['title']
                aliases += [f'{goal["id"]}/{item["id"]}', f'{goal["id"]}.{item["id"]}'] if item['class'] == 'captain' else []
                new['blocks'].append(plain(f'{goal["title"]}: {item["title"]}', 200))
            new['blocks'] += [f'backlog: {other}' for other in blockers.get(task, [])]
            working = any((h / 'state' / f'{t}.meta').is_file() for _, h in homes for t in (task, origin) if t)
            until = row.get('hold_until', '-')
            lapse = re.match(r'^Captain hold set: [^\n]+\n(?:\n|Captain (?:question context|hold category|hold origin): [^\n]+\n)*'
                             r'Captain lapse at: (\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ)(?:\n|$)', body)
            if lapse and not context.get('default_eligible'):
                try:
                    due = datetime.datetime.strptime(lapse.group(1), '%Y-%m-%dT%H:%M:%SZ')
                    if until not in ('', '-'):
                        due = max(due, datetime.datetime.strptime(until, '%Y-%m-%d') + datetime.timedelta(days=3))
                    now = datetime.datetime.now(datetime.timezone.utc).replace(tzinfo=None)
                    if datetime.timedelta(0) < due - now <= datetime.timedelta(hours=72):
                        new['about'] = (new['about'] + f' This call closes as not needed on {due:%Y-%m-%d}.').strip()
                except ValueError:
                    pass  # A malformed clock never appears on the card.
            deferred = (until not in ('', '-') and until[:10] > today) or row.get('blocked_by') not in ('', '-', 'none', None)
            add('later' if deferred else 'must' if blocked or new['blocks'] or working else 'can', new, *aliases)

    captain_items = {}
    for key, goal, item, wait in waits:
        if item['status'] in CLOSED:
            continue
        if wait and item['class'] != 'captain':
            mismatches.append({'key': key, 'kind': 'captain-wait-not-captain-class', 'owner': item_owner(goal, item),
                               'text': 'captain wait needs a captain-class item with a Section 1 card'})
            continue  # not a captain item, so no card: its goal owner reclassifies it
        task = item['task']
        if not wait and task and task not in held and 'Captain decision:' in known.get(task, ''):
            mismatches.append({'key': key, 'kind': 'answered-not-marked', 'owner': item_owner(goal, item),
                               'text': f'the captain already answered {task}, the item is not marked done'})
            continue
        context = item.get('captain_card') or {}
        new = entry(key, item['title'], question=context.get('question') or '',
                    options=context.get('options') or [], recommendation=context.get('recommendation'),
                    source=f'goal item {key}')
        captain_fields(new, context, task=context.get('action', not context and not wait))
        new['goal_links'] = {goal['id']: goal['title']}
        new['other_project'] = bool(item.get('other_project')
                                    or (item.get('project') and scope.kind([item['project']]) != 'native'))
        new['blocks'] = [plain(f'{goal["title"]}: {i["title"]}', 200) for i in waiting_on_item(goal, item)]
        by_id = {i['id']: i for i in goal['items']}
        ready = all(by_id[a].get('status', by_id[a]['state']) in CLOSED for a in item['after'] if a in by_id)
        aliases = [key.replace('/', '.', 1)] + [a for a in (wait, task, item['id']) if a in buckets]
        add('must' if wait else 'later' if not ready else 'must' if new['blocks'] else 'can', new, *aliases)
        for ref in (wait, item['id'], task):
            if ref:
                captain_items[ref] = key

    # A status key is routed only via a hold or a goal step; otherwise firstmate must triage it.
    for name, home in homes:
        reserved, rows = decisions[home]
        for task, key, note in rows:
            if key.startswith(reserved):
                continue
            relayed = re.fullmatch(r'captain-hold-(.+)-\d+', key)
            target = relayed.group(1) if relayed else key
            label = f'{task}:{key}' if key == 'default' else key
            source = f'needs-decision {key} ({task})'
            match = next((m for m in (target, captain_items.get(target), captain_items.get(task),
                                      task if task in held else None) if m in buckets), None)
            if match:
                # a relayed captain-hold key only echoes the hold; any other open key means someone is waiting
                row = buckets[match]
                add(row['bucket'] if relayed or row['bucket'] == 'later' else 'must',
                    entry(row['entry']['key'], '', source=source), label)
                continue
            meta = read_meta(home / 'state' / f'{task}.meta')
            sm = task if meta.get('kind') == 'secondmate' else name
            kind = ('native' if task in links else 'foreign' if task in foreign else
                    scope.kind(home_names(sm), [meta.get('project')], [id_prefix(task)]))
            if target in held or kind != 'native':  # an unrouted key is its own cockpit's finding
                skipped += 1
            elif target in known:
                mismatches.append({'key': label, 'kind': 'stale-decision-key', 'owner': f'task {task}',
                                   'text': f'{task} still lists {key} as open, but {target} is no longer held'})
            else:
                mismatches.append({'key': label, 'kind': 'unrouted-decision-key', 'owner': f'home {name}',
                                   'text': f'{task} has an open question with no captain hold or captain goal item; '
                                           f'hold it or resolve it: {plain(note, 160)}'})

    section = {b: [] for b in CAPTAIN_BUCKETS}
    for row in order:
        e = row['entry']
        if e.pop('other_project', False):
            e['group'] = 'other_projects'
        missing = missing_captain_fields(e)
        if missing:  # a card the captain cannot act on is a defect with an owner, never a vague card
            mismatches.append({'key': e['key'], 'kind': 'incomplete-captain-card', 'owner': card_owner(e),
                               'text': f'not shown, missing: {", ".join(missing)}'})
            continue
        section[row['bucket']].append(e)
    return section, mismatches, skipped


def read_goal_pace(home):
    path = home / 'state' / 'goal-pace.json'
    try:
        if not stat.S_ISREG(path.lstat().st_mode):
            return None, False
        snapshot = json.loads(path.read_text(encoding='utf-8'))
    except FileNotFoundError:
        return {}, False
    except (OSError, ValueError, RecursionError):
        return None, False
    if not isinstance(snapshot, dict) or snapshot.get('schema') != 'fm-goal-pace.v1':
        return None, False
    epoch, goals = snapshot.get('generated_epoch'), snapshot.get('goals')
    if type(epoch) is not int or not isinstance(goals, list):
        return None, False
    rows = {}
    for row in goals:
        if not isinstance(row, dict) or not isinstance(row.get('id'), str) or row['id'] in rows:
            return None, False
        rows[row['id']] = row
    return rows, 0 <= int(time.time()) - epoch <= 600


def same_drive(goal, row):
    return all(type(row.get(key)) is int and row[key] == goal[key] for key in ('started_epoch', 'drive_revision'))


def goal_readiness(goal, row, fresh, readable):
    total = sum(i['class'] == 'drive' for i in goal['items'])
    unchecked = {'total': total}
    projected = goal.get('drive_ready')
    if not total or not isinstance(projected, dict):
        return unchecked
    revision = projected.get('item_revision')
    counts = ('ready', 'total', 'unknown')
    if (not isinstance(revision, str) or not re.fullmatch(r'[0-9a-f]{64}', revision)
            or any(type(projected.get(key)) is not int or projected[key] < 0 for key in counts)
            or projected['total'] != total or projected['ready'] + projected['unknown'] > total):
        return unchecked
    ready = projected
    if goal['driven']:
        if not readable:
            return unchecked
        if 'drive_ready' in row:
            ready = row['drive_ready']
            # Also compare the live verdict: an owner route or its data can
            # disappear without the item definitions changing.
            if (not fresh or not same_drive(goal, row) or not isinstance(ready, dict)
                    or any(type(ready.get(key)) is not int for key in counts)
                    or any(ready.get(key) != projected[key] for key in (*counts, 'item_revision'))):
                return unchecked
    return {key: ready[key] for key in counts}


def goal_pace(goal, row):
    if not goal['driven'] or not same_drive(goal, row):
        return None
    try:
        running = list(row['running_by_home'].values())
        waits = [wait['count'] for wait in row['waiting_by_kind'].values()]
        idle, ready = row['startable_idle'], row['merge_after_ready']
        minutes = row['idle_minutes']
    except (AttributeError, KeyError, TypeError):
        return None
    if (not isinstance(idle, list) or not isinstance(ready, list)
            or any(type(n) is not int or n < 0 for n in [*running, *waits, minutes])):
        return None
    return {'running': sum(running), 'idle': len(idle) + len(ready), 'idle_minutes': minutes, 'waiting': sum(waits)}


# ---------- budget lines ----------
def owner_answer(args, home, timeout=60):
    """An owner script's stdout for one home, or None when it fails: one unreadable measure stops no refresh."""
    try:
        result = subprocess.run(args, capture_output=True, text=True, env=home_env(home), timeout=timeout)
    except (OSError, subprocess.TimeoutExpired):
        return None
    return result.stdout if result.returncode == 0 else None


def answer_pairs(text):
    """The key=value words of an owner's answer; a bare word has no entry."""
    return dict(word.split('=', 1) for word in (text or '').split() if '=' in word)


def whole(value):
    """A whole number, or None for a missing or `unknown` measure (never zero)."""
    return int(value) if value is not None and re.fullmatch(r'[0-9]+', value) else None


def data_bytes(home):
    try:
        result = subprocess.run(['du', '-sk', str(home / 'data')], capture_output=True, text=True, timeout=120)
    except (OSError, subprocess.TimeoutExpired):
        return None
    kib = whole(result.stdout.split()[0]) if result.stdout.split() else None
    return None if kib is None else kib * 1024


def budget_line(name, home, today):
    """One home's lean-memory measures, each read from the script that owns it (None when unreadable)."""
    bin_dir = ROOT / 'bin'
    queued = answer_pairs(owner_answer(['bash', str(bin_dir / 'fm-tasks-axi.sh'), 'queued-count'], home))
    calls = answer_pairs(owner_answer(['bash', str(bin_dir / 'fm-captain-hold.sh'), 'call-budget', '--count'], home))
    memory = answer_pairs(owner_answer(['bash', str(bin_dir / 'fm-startup-memory-budget.sh'), 'report'], home))
    sweep_text = owner_answer(['bash', str(bin_dir / 'fm-reap.sh'), 'sweep-records-summary'], home)
    sweep = answer_pairs(sweep_text)
    line = {'home': name, 'queued': None, 'calls': None, 'memory': None, 'data_bytes': data_bytes(home), 'sweep': None}
    if whole(queued.get('queued')) is not None and whole(queued.get('limit')) is not None:
        line['queued'] = {'count': whole(queued['queued']), 'limit': whole(queued['limit'])}
    if whole(calls.get('open')) is not None and whole(calls.get('limit')) is not None:
        oldest = None
        if re.fullmatch(r'[0-9]{4}-[0-9]{2}-[0-9]{2}', calls.get('oldest', '')):
            try:
                oldest = max(0, (today - datetime.date.fromisoformat(calls['oldest'])).days)
            except ValueError:
                oldest = None
        line['calls'] = {'count': whole(calls['open']), 'limit': whole(calls['limit']), 'oldest_days': oldest}
    if whole(memory.get('total_estimated_tokens')) is not None and whole(memory.get('effective_budget_tokens')) is not None:
        line['memory'] = {'tokens': whole(memory['total_estimated_tokens']), 'budget': whole(memory['effective_budget_tokens'])}
    if whole(sweep.get('at')) is not None and whole(sweep['at']) < 10 ** 11:
        words = sweep_text.split()
        line['sweep'] = {'at': whole(sweep['at']), 'mode': 'on' if 'closed' in words else 'shadow',
                         'counts': {key: whole(sweep.get(key)) for key in ('lapse', 'mirror', 'reply', 'rows', 'suggestions', 'archive', 'boards')
                                   if key in sweep or key not in ('archive', 'boards')},
                         'failed': sorted(f for f in sweep.get('failed', '').split(',') if f)}
    return line


def budget_lines(homes, scope):
    """A line for each home this cockpit shows: the Scope rule that places captain entries places a home."""
    today = datetime.datetime.now(datetime.timezone.utc).date()
    return [budget_line(name, home, today) for name, home in homes if scope.shows(scope.kind([name]))]


def build_truth(args):
    goal_home = Path(args.goal_home).resolve()
    if not (goal_home / 'state').is_dir():
        raise SyncError(f'goal home {goal_home} has no state directory')
    mates = secondmates(goal_home)
    homes = [('main', goal_home)] + [(sm, home) for sm, home, _ in mates]
    homes += [(Path(h).resolve().name, Path(h).resolve()) for h in args.home]
    unique = []
    for name, home in homes:
        home = home.resolve()
        if not (home / 'state').is_dir():
            raise SyncError(f'home {home} ({name}) has no state directory')
        if home not in [h for _, h in unique]:
            unique.append((name, home))
    goals, dropped = export_goals(goal_home, set(args.goal_id), set(args.also_goal_id),
                                  args.exclude_goal, args.scope, mates, with_drive_ready=True)
    decisions = {home: open_decisions(home) for _, home in unique}
    deciding_tasks = {(home, task) for home, (_, rows) in decisions.items() for task, _, _ in rows}
    samples, fresh = read_goal_pace(goal_home)
    verified, mismatches = build_goals(goals, unique, deciding_tasks, samples, fresh)
    # Work that belongs to no cockpit needs a captain entry on its host, not a second goal card or a forge scan.
    scope = Scope(args.scope, mates)
    outside = [g for g in dropped if not (args.exclude_goal and re.search(args.exclude_goal, g['id']))]
    extra_waits = [(key, goal, dict(item, status=item['state'], other_project=True), wait)
                   for key, goal, item, wait in waiting_goal_items(outside)
                   if scope.scoped and scope.hosts_other and scope.kind(*goal_item_sources(goal, item)) == 'other']
    section, more, skipped = captain_list(verified, dropped, unique, scope,
                                         {sm: projects for sm, _, projects in mates}, decisions, extra_waits)
    return {'schema': SCHEMA, 'goals': verified, 'mismatches': mismatches + more, 'section1': section,
            'out_of_scope': skipped, 'budget_lines': budget_lines(unique, scope)}


# ---------- pages ----------
def write_atomic(target, text):
    mode = stat.S_IMODE(target.stat().st_mode) if target.exists() else 0o644
    with tempfile.NamedTemporaryFile(mode='w', encoding='utf-8', dir=target.parent, delete=False) as handle:
        pending = Path(handle.name)
        try:
            handle.write(text)
            handle.flush()
            pending.chmod(mode)
            pending.replace(target)
        finally:
            pending.unlink(missing_ok=True)


def set_banner(page, reason):
    """Add (reason) or remove (None) the failure banner; the file is written only when it changes."""
    text = page.read_text(encoding='utf-8')
    updated = BANNER.sub('', text)
    if reason is not None:
        banner = ('<!-- fm-cockpit-sync --><div id="cockpit-sync-banner" role="alert" style="background:#5a1620;'
                  'color:#fff;border:2px solid #ff4d4d;border-radius:8px;padding:10px;margin:8px;font-weight:700">'
                  'Verversen mislukt: de gegevens op deze pagina zijn mogelijk verouderd. '
                  f'<span style="font-weight:400">{html.escape(plain(reason))}</span></div><!-- /fm-cockpit-sync -->')
        body = re.search(r'<body[^>]*>', updated)
        at = body.end() if body else 0
        updated = updated[:at] + banner + updated[at:]
    if updated != text:
        write_atomic(page, updated)


# What --verify-page fails on besides the page itself, in the order to fix it: kind, meaning, the one fix.
DEFECTS = (
    ('incomplete-captain-card', 'a captain card lacks a required field and is not shown',
     'complete it with bin/fm-captain-hold.sh correct-card TASK --context-file FILE (a goal item: bin/fm-goal.sh edit GOAL)'),
    ('captain-wait-not-captain-class', 'a captain wait sits on an item that is not captain-class',
     'make the item captain-class with a captain-card through bin/fm-goal.sh edit GOAL'),
    ('answered-not-marked', 'the captain answered, the goal item is still open',
     'bin/fm-goal.sh mark GOAL ITEM done -- RESULT'),
    ('unrouted-decision-key', 'an open worker question reaches no captain hold or goal item',
     'hold it with bin/fm-captain-hold.sh hold TASK ..., or answer it and append its resolved line'),
    ('stale-decision-key', 'a status log lists an answered question as open',
     'its writer appends "resolved [key=KEY]: how" to that status log'),
)


def defect_report(truth):
    """The short ordered fix list: one line per defect kind with its count, owners, first keys and fix."""
    found = {}
    for mismatch in truth['mismatches']:
        found.setdefault(mismatch['kind'], []).append(mismatch)
    lines = []
    for kind, meaning, fix in DEFECTS:
        rows = found.get(kind, [])
        if rows:
            owners = sorted({m.get('owner') or 'record owner' for m in rows})
            why = (lambda m: f' ({m["text"]})') if kind == 'incomplete-captain-card' else (lambda m: '')
            keys = ', '.join(m['key'] + why(m) for m in rows[:3]) + (f' (+{len(rows) - 3} more)' if len(rows) > 3 else '')
            lines.append(f'{len(lines) + 1}. {kind} x{len(rows)}: {meaning}. keys: {keys}. owner: {", ".join(owners[:3])}'
                         f'{" and more" if len(owners) > 3 else ""}. fix: {fix}')
    return lines


def verify_page(page, truth, sections, ignore):
    parsed = GoalPage(page)
    problems = []
    if parsed.by_id['cockpit-sync-banner']:
        problems.append('the failure banner is still on the page')
    problems += verify_captain_section(truth, parsed, sections, ignore)
    problems.extend(verify_goal_views(page, truth['goals'], truth.get('budget_lines')))
    return list(dict.fromkeys(problems))


def verify_captain_section(truth, parsed, sections, ignore):
    candidates = [n for n in parsed.nodes if n.id in sections]
    if len(candidates) != 1 or not candidates[0].visible:
        return [f'expected one visible decisions section with id {" or ".join(sections)}']
    door = candidates[0]
    problems = []
    body = next((n for n in parsed.nodes if n.tag == 'body'), None)
    root = body or next((n for n in parsed.nodes if n.tag == 'html'), None)
    parts = root.parts if root else parsed.root_parts
    first = next((p for p in parts if (p.visible and p.tag != 'head' if isinstance(p, Node) else p.strip())), None)
    if first is not door:
        problems.append('section 1 must be first on the page')
    entries = captain_entries(truth)
    owner = {}
    for _, row in entries:
        for alias in [row['key'], *row['aliases']]:
            if owner.setdefault(alias, row['key']) != row['key']:
                problems.append(f'captain card alias belongs to more than one entry: {alias}')
    expected = {row['key']: (bucket, row) for bucket, row in entries}
    if len(expected) != len(entries):
        problems.append('duplicate captain card key in truth')
    cards, forms, links = {}, {}, set()
    if parsed.by_id['s1-doelen']:
        problems.append('section 1 must not repeat the goal overview')
    for n in parsed.nodes:
        parent = n.parent
        if (n.tag == 'a' and n.visible and parent and parent.parent
                and parent.attrs.get('data-captain-field') == 'goal'):
            links.add((parent.parent, n.attrs.get('href')))
        key = n.attrs.get('data-cockpit-captain')
        question = n.attrs.get('data-lavish-question')
        if question not in owner and question and any(re.search(p, question, re.I) for p in ignore):
            question = None
        if not (key is not None or question or 'data-cockpit-step' in n.attrs):
            continue
        if not n.ancestor(lambda a: a is door):
            problems.append(f'captain content outside section 1: {key or question or n.attrs.get("data-cockpit-step")}')
            continue
        if key is not None:
            if key not in expected:
                problems.append(f'answered or unknown question still listed: {key}')
            elif key in cards:
                problems.append(f'captain card listed more than once: {key}')
            else:
                cards[key] = n
        if question:
            actual = owner.get(question)
            if not actual:
                problems.append(f'answered or unknown question still listed: {question}')
                continue
            if actual in forms:
                problems.append(f'answer form listed more than once: {actual}')
            elif (n.tag == 'form' and n.visible and parent and parent.attrs.get('data-cockpit-captain') == actual
                  and 'data-captain-controls' in n.attrs):
                forms[actual] = n
            else:
                problems.append(f'answer form must be directly inside its own captain card: {question}')
    for key, (bucket, row) in expected.items():
        if key not in cards:
            problems.append(f'missing captain item ({bucket}): {key} - {row["title"]}')
        for gid in row['goal_links']:
            ident = 'doel-' + gid
            targets = parsed.by_id[ident]
            found_link = (cards.get(key), '#' + ident) in links
            if (not found_link or len(targets) != 1 or not targets[0].visible
                    or targets[0].tag not in ('article', 'div', 'section') or targets[0].ancestor(lambda a: a is door)):
                problems.append(f'broken Goal link for {key}: #{ident}')
    for gid, title in captain_goal_refs(truth).items():
        targets = parsed.by_id['doel-' + gid]
        if (len(targets) != 1 or targets[0].text() != title or not targets[0].parent
                or targets[0].parent.id != 'fm-captain-goal-refs'):
            problems.append(f'missing or stale captain goal reference: {gid}')

    try:
        model = GoalPage(captain_section(truth, door.id, forms))
    except ValueError as exc:
        return problems + [str(exc)]
    # A page not yet rebuilt since the English label change still carries the Dutch labels; read it, never write it.
    legacy = GoalPage(captain_section(truth, door.id, forms, LABELS_NL))
    if door.signature() != model.nodes[0].signature() and door.signature() != legacy.nodes[0].signature():
        problems.append('section 1 has missing, stale or out-of-order captain card fields or content')
        for node in model.nodes:
            key = node.attrs.get('data-cockpit-captain')
            if key in cards and cards[key].signature() != node.signature():
                problems.append(f'missing, stale or duplicate captain card content: {key}')
    return problems


def env_list(name):
    return [v.strip() for v in os.environ.get(name, '').split(',') if v.strip()]


def main(argv=None):
    parser = argparse.ArgumentParser(prog='cockpit-sync.py', description=__doc__,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('--goal-home', default=os.environ.get('COCKPIT_GOAL_HOME'))
    parser.add_argument('--captain-waiting', action='store_true',
                        help='audit Section 1 coverage; MISSING goal-class flags a drive item waiting on the captain')
    parser.add_argument('--goal-items-stdin', action='store_true')
    parser.add_argument('--state', type=Path)
    parser.add_argument('--goal-id', action='append')
    parser.add_argument('--also-goal-id', action='append', default=[])
    parser.add_argument('--exclude-goal', default=os.environ.get('COCKPIT_GOAL_EXCLUDE'))
    parser.add_argument('--home', action='append')
    parser.add_argument('--scope', action='append')
    parser.add_argument('--out', default=os.environ.get('COCKPIT_TRUTH'))
    parser.add_argument('--page', type=Path)
    parser.add_argument('--verify-page', type=Path)
    parser.add_argument('--banner-only', metavar='REASON')
    parser.add_argument('--check-card', action='store_true')
    parser.add_argument('--section', action='append')
    parser.add_argument('--ignore-question', action='append')
    args = parser.parse_args(argv)
    args.goal_id = args.goal_id or env_list('COCKPIT_GOAL_IDS')
    args.home = args.home or env_list('COCKPIT_HOMES')
    args.scope = args.scope or env_list('COCKPIT_SCOPE')
    try:
        if args.check_card:
            card = json.loads(sys.stdin.read() or 'null')
            if not isinstance(card, dict):
                raise SyncError('--check-card reads one captain-card context JSON object on stdin')
            problems = card_step_problems([str(x) for x in card.get('steps') or []], card.get('expected')) \
                if card.get('action') is True else []
            print('\n'.join(problems))
            return 1 if problems else 0
        if args.banner_only is not None:
            if not args.page:
                parser.error('--banner-only needs --page')
            set_banner(args.page, args.banner_only)
            return 0
        if args.verify_page:
            if not args.out:
                parser.error('--verify-page needs --out (or COCKPIT_TRUTH)')
            out = Path(args.out)
            truth = json.loads(out.read_text(encoding='utf-8'))
            if truth.get('schema') != SCHEMA:
                raise SyncError(f'{out} is not a {SCHEMA} file')
            problems = verify_page(args.verify_page.read_text(encoding='utf-8'), truth,
                                   args.section or DECISION_SECTIONS,
                                   [PAGE_CONTROL.pattern, *(args.ignore_question or [])])
            defects = defect_report(truth)
            for problem in problems:
                print('STALE: ' + problem)
            for line in defects:
                print('DEFECT ' + line)
            print(f'cockpit verify: {len(problems)} problem(s), {len(defects)} kind(s) of defect to fix')
            return 1 if problems or defects else 0
        if not args.goal_home:
            parser.error('--goal-home (or COCKPIT_GOAL_HOME) is required')
        if args.captain_waiting:
            audit_captain_waiting(args)
            return 0
        out = Path(args.out) if args.out else truth_path(args.goal_home, args.scope)
        truth = build_truth(args)
        text = json.dumps(truth, ensure_ascii=False, indent=1) + '\n'
        changed = not out.is_file() or out.read_text(encoding='utf-8') != text
        if changed:
            write_atomic(out, text)
        if args.page and args.page.is_file():
            set_banner(args.page, None)
        for mismatch in truth['mismatches']:
            print(f'MISMATCH {mismatch["kind"]} {mismatch["key"]}: {mismatch["text"]}')
        section = truth['section1']
        print(f'cockpit sync: {sum(len(g["items"]) for g in truth["goals"])} items in {len(truth["goals"])} goals, '
              f'{len(truth["mismatches"])} mismatch(es), captain: {len(section["must"])} must, {len(section["can"])} can, '
              f'{len(section["later"])} later; truth {"changed" if changed else "unchanged"}')
        return 0
    except Exception as exc:  # any unreadable source must be visible, never a silently stale page
        reason = str(exc) if isinstance(exc, SyncError) else f'{type(exc).__name__}: {exc}'
        print(f'cockpit sync FAILED: {reason}', file=sys.stderr)
        if args.page and args.page.is_file():
            set_banner(args.page, reason)
        return 2


if __name__ == '__main__':
    sys.exit(main())
