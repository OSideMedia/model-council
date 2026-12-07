#!/bin/sh
# publicise — the only sanctioned difference between the live commands and the published ones.
#
# This repo is a PUBLIC release of commands that live at ~/.claude on one machine.
# Almost all of the payload is identical; the exceptions are a handful of spots that are
# true on the author's machine and misleading (or private) in public: a fold-in of local
# review-dimension files, one of which names a private project; a routing line pointing
# at a private source repo; two "installed" parentheticals that read as claims about the
# reader's machine; a precedent citation naming a private repo and a file in it; and a
# handful of machine-state claims (a hook that is wired in, a plugin that is installed, a
# dated private audit, a private billing incident) that are facts here and fiction there.
#
# Copying blind would ship a command that tells its seats to read files nobody has.
# Hand-editing after each copy would mean the two files drift a little more every
# release and nobody could tell an intentional difference from a stale one.
#
# So the difference is a FUNCTION instead of a habit: this script is the only thing
# allowed to differ them, and tests/check-upstream-sync.sh defines the gate as "this
# transform, applied to the live file, reproduces the published file exactly". Gate
# and fix are then the same computation and cannot drift apart.
#
# WHY THE ASSERTIONS (each added after the transform was caught failing open):
# every rule below is anchored on live wording. Reword the anchor upstream — "also fold"
# to "fold in" is enough — and an unguarded rule silently does nothing, exits 0, and
# emits the private paragraph. The sync gate then reports STALE, and its prescribed fix,
# refresh-from-live.sh, WRITES that paragraph into the public repo and goes green. A
# guard whose repair step launders the leak is worse than no guard. So:
#
#   1. Every rule ASSERTS every anchor it depends on — BOTH ends of a block, not only
#      the line that opens it. With only the opener asserted, rewording the closing line
#      ("floor)." to "floor.)") left the skip running to end-of-file: exit 0, the rest of
#      the command gone, nothing said. A missing anchor exits 3 and names the rule.
#   2. A block that opens and never closes in the transformed text is ALSO a refusal
#      (anchors out of order, or an earlier rule consumed one) — the awk says so, exit 3.
#   3. Every output is scanned against a DENY-LIST regardless of which rules fired. This
#      catches private tokens no rule has been written for yet — which is exactly how
#      a private repo name reached the public copy in v1.1.0. The list is normalised
#      before use (CR, surrounding whitespace, comments, blank lines): a list saved with
#      CRLF endings once made every token end in a carriage return and match nothing,
#      and a list of zero surviving tokens is a refusal, not a pass.
#   4. Rules dispatch on the file's basename through ONE rule table, and the table is
#      checked against tests/pairs.sh at startup: every published basename must have an
#      arm (redaction rules, or the explicit `norules` marker). Rename a row's live file
#      and its arm goes dead; without the check the file would still be "known" and pass
#      on the deny-list alone. A basename outside the table is a refusal too, so a
#      renamed live file cannot slip through ruleless; `--no-rules` is the explicit
#      override for a file that really has none, and is refused on a file the table knows.
#   5. Output is staged and emitted only after every rule and the scan have passed, so
#      a refusal never prints a partial file for a caller to catch by accident.
#
# The residual hole, named rather than papered over: if private content is renamed such
# that BOTH the anchor and its deny-list entry stop matching, no mechanism here can see
# it. Update the deny-list whenever you rename a private file, repo or project.
#
# NOT IDEMPOTENT, deliberately: the assertions mean this script only accepts a LIVE file.
# Feeding it an already-published copy fails loudly instead of silently doing nothing.
#
# Usage: publicise.sh [--no-rules] <live-file>   # writes the public form to stdout
#   exit 0 published form on stdout · 2 usage · 3 REFUSED (reason on stderr, stdout empty)
#   Any other status is an unexpected stop. Once the work folder exists (the EXIT trap is
#   set right after it), the stop is reported as [block]; before that, as when mktemp
#   fails, only the failing tool speaks. Stdout is empty unless the stop came while the
#   output was being written; then it may hold part of it, and the message says so.
#   The first stderr line of a refusal is `publicise: [<class>] ...` where class is one
#   of anchor | block | rules | unknown-file | deny-list | deny-hit | scan. scan means a
#   tool the verdict rests on (cat, mv, grep, awk, iconv, tr, sed, the python3 deny scan)
#   could not run or could not judge, so nothing about the live file has been judged.
#   The message after the class line names the cause and, where there is one,
#   the next step: each refusal site writes its own, because a class can cover causes
#   with different repairs. A caller prints the message as it is rather than advise from
#   the class (check-upstream-sync.sh adds only "do not refresh").
set -eu

usage() { echo "usage: publicise.sh [--no-rules] <live-file>" >&2; exit 2; }
no_rules=0
if [ "${1:-}" = "--no-rules" ]; then no_rules=1; shift; fi
[ $# -eq 1 ] || usage
[ -f "$1" ] || { echo "publicise: no such file: $1" >&2; exit 2; }

live=$1
name=${live##*/}
here_tests=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)
# shellcheck source=pairs.sh
. "$here_tests/pairs.sh"
work=$(mktemp -d "${TMPDIR:-/tmp}/publicise.XXXXXX")
# From here on every tool's stderr goes to a file and fd 9 keeps the real stderr. A
# refusal's FIRST stderr line must be its [class] line, and any tool can speak first:
# BSD sed under a UTF-8 locale prints "illegal byte sequence" for a byte that is not
# UTF-8, a shell substitution warns about a NUL, grep reports a read error. So fail()
# writes the class line, then quotes what the tools said. The EXIT trap covers the rest:
# a run that publishes replays the tools' words after the output, so a warning is never
# swallowed, and an exit nobody reported (set -e stopping on an unguarded command, a
# live file that cannot be read) gets a [block] line and the tools' words before the
# folder holding them is removed.
exec 9>&2 2>"$work/tools.err"
reported=0
emitting=0
on_exit() {
  on_exit_st=$1
  if [ "$on_exit_st" -eq 0 ]; then
    if [ -s "$work/tools.err" ]; then cat "$work/tools.err" >&9; fi
  elif [ "$reported" -eq 0 ]; then
    if [ "$emitting" -eq 1 ]; then
      # The stop came while the output was being written (a reader that closed stdout
      # early, `| head -c 1`; a full disk), so some of it may have gone out. Every byte
      # of it had passed the scans; the caller still must not use it.
      printf 'publicise: [block] stopped while writing the output (exit %s) for %s. What reached stdout may be partial: do not use it.\n' \
        "$on_exit_st" "$live" >&9
    else
      printf 'publicise: [block] stopped on an unexpected error (exit %s) for %s. Nothing was written.\n' \
        "$on_exit_st" "$live" >&9
    fi
    if [ -s "$work/tools.err" ]; then
      printf '\n  The tools said:\n' >&9
      head -5 "$work/tools.err" | sed 's/^/    /' >&9
    fi
  fi
  rm -rf "$work"
}
trap 'on_exit $?' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
cur=$work/cur    # the text as transformed so far; emitted only at the very end
nxt=$work/nxt    # the next rule's output, promoted to $cur once the rule has passed

# Tokens that must never appear in a published file: one fixed string per line,
# matched in any capitals and any Unicode spelling of the same text (see the Unicode
# deny scan at the end), `#` comments and blank lines ignored.
#
# The list is MACHINE-LOCAL and deliberately not part of this repo. A deny-list
# committed to a public repo publishes the very strings it exists to withhold — which
# is the same class of mistake it is meant to catch. See tests/publicise-deny.example
# for the format; copy it to the path below and fill in your own.
DENY_FILE=${PUBLICISE_DENY:-$HOME/.claude/publicise-deny.txt}

fail() {  # <class> <message> — the class line first, then what the tools said
  reported=1
  printf 'publicise: [%s] %s\n' "$1" "$2" >&9
  if [ -s "$work/tools.err" ]; then
    printf '\n  The tools said:\n' >&9
    head -5 "$work/tools.err" | sed 's/^/    /' >&9
  fi
  exit 3
}

require() {  # <anchor-ERE> <rule-name>
  req_st=0
  grep -E -q -- "$1" "$live" || req_st=$?
  [ "$req_st" -eq 0 ] && return 0
  # Only grep's 1 means "no match" (see the tool probes); 2 is an error, such as a
  # rule's pattern grep cannot compile, which grep's own words below name.
  [ "$req_st" -eq 1 ] || fail scan "rule '$2': grep stopped with status $req_st searching $live for the
  anchor, so whether the anchor is there is unknown. Fix what grep's words below name
  (a rule's pattern, a tool); the live file may be fine. Nothing was written."
  fail anchor "rule '$2': anchor not found in $live

  The live wording changed, or this is not a live file.
  Next step, in order:
    1. Re-anchor rule '$2' in tests/publicise.sh to the new live wording; or
    2. delete the rule, if the live file intentionally no longer carries that content.
  Do NOT run tests/refresh-from-live.sh until one of those is done — it would
  publish the un-redacted text."
}

# awk_refusal <rule> <awk-status> <what the rule's own exit 1 means>. Only the rule's own
# `exit 1` is that verdict (see the tool probes); any other status is awk failing, such as
# a rule's pattern it cannot compile, which awk's own words below name.
awk_refusal() {
  [ "$2" -eq 1 ] && fail block "rule '$1': $3"
  fail scan "rule '$1': awk stopped with status $2 on $live, so the rule's answer is unknown.
  Fix what awk's words below name (a rule's pattern, a tool); the live file may be fine.
  Nothing was written."
}

# advance <rule> — promote the rule's output. Guarded: rules() is invoked as
# `rules "$name" || fail`, which suspends `set -e` for its whole body, so an unguarded
# mv that failed would silently drop this rule's output and carry on from the previous
# $cur as if the rule had run.
advance() { mv -f "$nxt" "$cur" || fail block "rule '$1': could not stage the rule's output ($nxt -> $cur). Nothing was written."; }

# dry=1 while the startup check walks the rule table: the rule helpers then return
# without touching anything, so "does this basename have an arm" can be asked of the one
# table that also does the work, instead of a second list that would drift from it.
dry=0

# redact_block <rule> <opening-anchor-ERE> <terminating-anchor-ERE> <replacement-text>
#   Replaces the lines from the opener through the terminator (inclusive) with the
#   replacement. Both anchors are asserted on the live file BEFORE awk runs; the awk
#   then refuses on its own if it reaches end-of-file still inside the block, or never
#   entered it. The anchors travel to awk through the environment — `-v` would
#   re-interpret every backslash in the pattern — and the same ERE is used by grep and
#   awk, so one pattern cannot be found by one and missed by the other.
redact_block() {
  [ "$dry" -eq 0 ] || return 0
  require "$2" "$1 (opening anchor)"
  require "$3" "$1 (terminating anchor)"
  RULE_OPEN=$2 RULE_CLOSE=$3 RULE_REPL=$4 awk '
    BEGIN { opn = ENVIRON["RULE_OPEN"]; cls = ENVIRON["RULE_CLOSE"]; repl = ENVIRON["RULE_REPL"] }
    !skip && $0 ~ opn { skip = 1; next }
    skip  && $0 ~ cls { printf "%s\n", repl; skip = 0; closed = 1; next }
    skip { next }
    { print }
    END { if (skip || !closed) exit 1 }
  ' "$cur" > "$nxt" || awk_refusal "$1" "$?" "both anchors are in $live, but the block did not open and close
  in order in the transformed text (the terminator precedes the opener, or an earlier
  rule already consumed one of them). Nothing was written; fix the rule or the live file."
  advance "$1"
}

# redact_line <rule> <anchor-ERE> <replacement-line>
#   Replaces every line matching the anchor with the replacement.
redact_line() {
  [ "$dry" -eq 0 ] || return 0
  require "$2" "$1"
  RULE_RE=$2 RULE_REPL=$3 awk '
    BEGIN { re = ENVIRON["RULE_RE"]; repl = ENVIRON["RULE_REPL"] }
    $0 ~ re { printf "%s\n", repl; hit = 1; next }
    { print }
    END { if (!hit) exit 1 }
  ' "$cur" > "$nxt" || awk_refusal "$1" "$?" "grep found the anchor in $live but awk matched no line in the
  transformed text (an earlier rule consumed it, or the two regex engines disagree
  on the pattern). Nothing was written."
  advance "$1"
}

# norules — the explicit marker for a published file with no redaction of its own. It
# still gets the deny-list scan, so it cannot leak a known-private token just by being
# unruled; the marker exists so that "no rules" is a decision on record, not an omission.
norules() { :; }

# THE RULE TABLE. One arm per basename in tests/pairs.sh — redaction rules, or `norules`.
# `*)` returns 1 so the startup check below can tell an arm from its absence.
rules() {  # <basename>
  case $1 in
    council.md)
      # Replace the local-dimensions paragraph with a portable equivalent. Matching is
      # anchored on the sentence that opens it and the one that closes it, so an edit
      # anywhere else in the file flows through untouched and the gate still sees it.
      redact_block 'council/local-dimensions' \
        '^For security-scoped councils, also fold the infra-first dimensions from$' \
        'pixels-or-payload evidence floor\)\.$' \
        'If the repo (or your own setup) carries a file of domain-specific review
dimensions — infra and secrets for a security-scoped council, spend and
provider-contract surfaces for one over generative-media code — fold it into
the brief and state its confidence floor. Seats cannot see your machine, so
any such dimensions have to travel in the brief itself.'
      ;;

    MODEL-PLAYBOOK.md)
      # The header names the author's project root and private source repo.
      redact_block 'playbook/routing-header' \
        '^Routing guide for multi-model work across all ~/Projects repos\. The overseer \(the main$' \
        '; source of truth:' \
        'Routing guide for multi-model work across your repos. The overseer (the main
Claude Code session) reads this when deciding whether to delegate and to whom.
Install it at `~/.claude/MODEL-PLAYBOOK.md` so that `/council` can read it.'
      # The two "installed" parentheticals state what is true on that machine, which a
      # reader will take as a claim about their own.
      redact_line 'playbook/codex-installed' \
        '^### Codex — GPT-6 / GPT-5\.x \(`codex exec`, installed\)$' \
        '### Codex — GPT-6 / GPT-5.x (`codex exec`)'
      redact_line 'playbook/gemini-installed' \
        '^### Gemini via Antigravity CLI \(`agy`, installed\)$' \
        '### Gemini via Antigravity CLI (`agy`)'
      # Anchored short of the parenthetical on purpose: an anchor that spells the private
      # name would publish it, which is the same mistake the deny-list is kept off-repo to
      # avoid. Everything before the '(' is portable prose and stays.
      redact_line 'playbook/judge-precedent' \
        '^scored against the call log it reads as true \(' \
        'scored against the call log it reads as true (from a judging harness, 2026-08-22).'
      # MACHINE-STATE CLAIMS. The four blocks below are true on the author's machine and
      # read as claims about the reader's: a dated private audit cited as precedent, a
      # plugin "already wired into the harness", a Stop hook and a config file described
      # as the reader's own, and a private billing incident. Each is replaced with what a
      # stranger's machine can actually do. Where a line carries a private name the
      # opening anchor stops short of it (same reason as judge-precedent above); the whole
      # line is replaced regardless of what follows the anchor.
      redact_block 'playbook/opus-precedent' \
        '^fresh agent that judges a diff, a draft or another seat'\''s verdict\. Precedent: the$' \
        '^[0-9-]+ Opus verification audit caught real findings a single pass missed\. Use for "is$' \
        'fresh agent that judges a diff, a draft or another seat'\''s verdict. A verification pass at
this seat has caught real findings a single pass missed. Use for "is'
      redact_block 'playbook/codex-plugin-wired' \
        '^Independent second implementation, stubborn-bug rescue, cross-vendor code review\. Already$' \
        '^opinion-only work call$' \
        'Independent second implementation, stubborn-bug rescue, cross-vendor code review. Fix
work can go through the codex plugin (`codex:rescue`) if you have it installed; for
opinion-only work call'
      redact_block 'playbook/stop-hook-config' \
        '^and says so on stderr — never pass `-m` to it\. It is a read-only seat: it builds the$' \
        '^<the wrapper'\''s fallback slug> …`\. Its value is exactly that it is NOT Claude — different$' \
        'and says so on stderr — never pass `-m` to it. It is a read-only seat: it builds the
`codex exec` argv itself, ignores the user'\''s Codex config, and refuses (exit 2) any
argument outside its short list and any CLI version it was not measured on (its header
has the list). Point every Codex caller you wire up (a Stop hook, a plugin, an ad-hoc
`codex exec`) at the same wrapper. The codex plugin does not go through it: it leaves
the model unset and inherits `~/.codex/config.toml`, so if `/codex:rescue` dies on a
usage limit the manual fallback is `/codex:rescue --model
<the wrapper'\''s fallback slug> …`. Its value is exactly that it is NOT Claude — different'
      redact_block 'playbook/ledger-incident' \
        '^is measured, not stylistic: those are the passes where a miss is expensive AND invisible —$' \
        '^repeats its own error and looks identical to a correct one from the inside\.$' \
        'is measured, not stylistic: those are the passes where a miss is expensive AND invisible —
the fail-open sweep, a spend ledger that under-counted with every row present, a map that
repeats its own error and looks identical to a correct one from the inside.'
      # AVAILABILITY FALLBACK. Two lines of an otherwise portable section: one opens by
      # attributing the rule to a named person, the other names a hook wired into the
      # author's harness. Each anchor runs from just AFTER the private word to the end of
      # the line, so it never spells what it removes, and the whole line is replaced.
      # The paragraph between them is portable and flows through untouched. The date is
      # matched as a shape, not a value: it is not private, and pinning it would refuse
      # the file on a date edit that leaks nothing. (No {4}: the CI runner's awk is mawk.)
      redact_line 'playbook/fallback-owner' \
        '^[^ ]+ rule, [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]\. When Codex, a council seat, or any review tool is unavailable —$' \
        'When Codex, a council seat, or any review tool is unavailable —'
      redact_line 'playbook/fallback-stop-hook' \
        '^The [^ ]+ Stop hook names this fallback in its systemMessage when Codex is down\.$' \
        'A Stop hook that runs a Codex review can name this fallback in its message when Codex is down, instead of going quiet.'
      # NAMES, PATHS AND USAGE (2026-10-24 refresh). Rulings carry the author's name; the
      # pricing source and the walk test cite private audit folders; the walk test and
      # the media line name private agents and projects; two figures come from the
      # author's own subscription meters. Same anchoring as above: a private word is
      # matched as [^ ]+ or .*, never spelled. Dates are shapes. Literal | and * go in
      # brackets so grep -E, BSD awk and mawk read them the same way.
      redact_line 'playbook/pricing-source' \
        '^\(`~/[^`]*/pricing\.md`\); windows from the models$' \
        '(saved as a local copy); windows from the models'
      redact_line 'playbook/haiku-walk-agent' \
        '^then on: in the [0-9-]+ walk test [0-9]+ of [0-9]+ and [0-9]+ of [0-9]+ [^ ]+ turns did\. It is$' \
        'then on: in one walk test, about half the turns of a long review job did. It is'
      redact_line 'playbook/pin-ruling' \
        '^`sonnet` or `haiku` \([^ ]+ ruling, [0-9-]+\)\. An alias follows its family to the$' \
        '`sonnet` or `haiku`. An alias follows its family to the'
      redact_line 'playbook/chair-call' \
        '^a codebase itself\. The chair is never downgraded for cost; that is [^ ]+ call\.$' \
        'a codebase itself. The chair is never downgraded for cost; that is the user'\''s call.'
      redact_line 'playbook/sonnet-ruling' \
        '^pass will catch\. Since [0-9-]+ \([^ ]+ ruling\), an ad-hoc Agent-tool job with no agent$' \
        'pass will catch. An ad-hoc Agent-tool job with no agent'
      redact_block 'playbook/walk-test-table' \
        '^any arm runs, and a move only when a second run repeats the first\. The [0-9-]+ test$' \
        '^seat stays on Opus until its own test\.$' \
        'any arm runs, and a move only when a second run repeats the first. In one such test, a
gate-checking agent moved to Haiku: all three models caught both planted defects with no
false finding, Haiku did it again on a second run, and its input cost was an eighth to a
fifth of Opus'\''s. A UI flow-testing agent stayed on Opus: Haiku missed the target, and
Sonnet caught it once but not on the repeat. Output tokens were not measured (a subagent
transcript hides thinking), so those costs are the input side only. Every other seat stays
on Opus until its own test.'
      # Re-anchored 2026-11-18: the lead-in gained "moved to the GPT-6.2 models" and now
      # runs over two lines. Only the first carries the name; the second (the date of the
      # move, the speed note) is portable and flows through. The Astra row gained its
      # third cell, which is portable too and is kept word for word.
      redact_line 'playbook/codex-tier-owner' \
        '^[*][*]Which Codex tier for which job[*][*] \([^ ]+ call, [0-9-]+, moved to the GPT-6\.2 models$' \
        '**Which Codex tier for which job** (moved to the GPT-6.2 models'
      redact_line 'playbook/astra-row' \
        '^[|] GPT-6\.2 Astra [|] only when [^ ]+ asks for it [|] the one-run override in the wrapper'\''s header; nothing selects it otherwise [|]$' \
        '| GPT-6.2 Astra | only when you ask for it by name | the one-run override in the wrapper'\''s header; nothing selects it otherwise |'
      redact_line 'playbook/tier-hook' \
        '^The council seat and the [^ ]+ hook always take the first row\. They pin `high`$' \
        'The council seat and any review hook always take the first row. They pin `high`'
      redact_block 'playbook/usage-incident' \
        '^Why: on [0-9-]+ the review rounds of one PR ran on Astra at high and took [0-9]+ points of$' \
        '^median round\. At the vendor'\''s Standard rates the same tokens cost about 6x less on 6\.1$' \
        'Why: on a subscription, review rounds on Astra at high effort spend the weekly usage
window fast. At the vendor'\''s Standard rates the same tokens cost about 6x less on 6.1'
      # The seat's last run is a date read off the author's own logs (usage history).
      redact_line 'playbook/seat-last-run' \
        '^no Pro tier \(the Gemini app still offers 3\.1 Pro\)\. It had not run since [0-9-]+, so nobody$' \
        'no Pro tier (the Gemini app still offers 3.1 Pro). The seat had been idle, so nobody'
      redact_line 'playbook/media-projects' \
        '^Gemini can check a [^ ]+ take against its prompt, a .* kit'\''s motion, a$' \
        'Gemini can check a Seedance take against its prompt, a reference clip'\''s motion, a'
      redact_block 'playbook/argon-meter' \
        '^a call; that 120-page document went to Gemini in one\. The call moved the Argon weekly$' \
        '^meter from [0-9]+% to [0-9]+%, so, on cost grounds, send a manual'\''s relevant chapters rather than$' \
        'a call; that 120-page document went to Gemini in one. A call that size draws noticeably on
the Argon weekly limit, so, on cost grounds, send a manual'\''s relevant chapters rather than'
      # Guard changes (2026-12-06): the live text takes its guard-file definition from a
      # source that is not published. A reader has none, so the public copy names the
      # project's own definition, the listing carries a self-contained starting point, and
      # the sentence on the listing's exits drops a load failure only that source can have.
      # Each block runs between public lines that stay put (the section heading and the
      # first line of the paragraph after it, the listing's first line and its `def git`,
      # the two lines of the exit sentence), which the replacement restores. A line added
      # anywhere inside a block is replaced with it, and no anchor spells out what it
      # removes. Every anchor is a whole public line, so a reworded one refuses.
      redact_block 'playbook/guard-definition' \
        '^### Guard changes in a review$' \
        '^The listing compares two commits: `BASE` is `git merge-base origin/main HEAD`, taken before$' \
        '### Guard changes in a review

A change to a test, gate, CI workflow or other safeguard reaches the reviewer by name; it is
not left to be noticed in the diff. Whoever writes the review brief lists the guard files
the comparison touches, computed from the one definition of a guard file the project
already uses (a test lock, a CI path filter), never from a second list. Where it has none,
adapt `is_guard` in the listing below: the list then holds what that predicate matches,
and the whole-diff read below records any safeguard change it misses.

The listing compares two commits: `BASE` is `git merge-base origin/main HEAD`, taken before'
      redact_block 'playbook/guard-definition-loader' \
        '^python3 -I - "\$BASE" "\$HEAD" <<'\''PY'\''$' \
        '^def git\(\*a\):$' \
        'python3 -I - "$BASE" "$HEAD" <<'\''PY'\''
import re, subprocess, sys
# A starting point: replace it with the project'\''s own guard-file definition.
GUARD = re.compile(
    r"(^|/)(tests?|__tests__|spec)/|(^|/)test_[^/]*\.py$|_test\.(py|go)$"
    r"|\.(test|spec)\.[^/]+$|(^|/)(jest|vitest|playwright)\.config\.[^/]+$"
    r"|(^|/)(conftest\.py|pytest\.ini|tox\.ini|\.pre-commit-config\.yaml)$"
    r"|^\.(github/workflows|circleci|buildkite)/"
    r"|(^|/)(\.gitlab-ci\.yml|Jenkinsfile|azure-pipelines\.yml)$")
def is_guard(p): return GUARD.search(p) is not None
def git(*a):'
      redact_block 'playbook/guard-definition-exit' \
        '^empty list instead, when a commit cannot be resolved, the base equals the head, the$' \
        '^definition cannot be loaded or git'\''s output cannot be read\.$' \
        'empty list instead, when a commit cannot be resolved, the base equals the head or git'\''s
output cannot be read.'
      # Silent errors (2026-12-06): the live section is written for one particular lint
      # scanner that is not published: its rule names, command line, exit codes, output
      # cap and suppression comment. The whole section, from its heading to the next one
      # (`## Seats`, which the replacement restores), becomes the same review practice
      # written for whatever linter a project runs, so a line added anywhere in it upstream
      # is replaced too, never passed through.
      redact_block 'playbook/silent-errors' \
        '^### Silent errors in a review$' \
        '^## Seats$' \
        '### Silent errors in a review

A reviewer aid, not a gate. Where a project names critical paths and runs a linter with
error-handling checks, the review brief carries that linter'\''s findings on the changed
files in those paths. These defects pass tests and look like working code: a swallowed
exception (an empty or log-only catch), an async call nobody awaits, a framework'\''s
control-flow exception (a redirect, say) caught by a broad `try`, and an auth or database
call whose error result is never checked. A linter'\''s exit code often ignores warnings, so
a gate built on that code alone can pass all four.

Whoever writes the brief lists the changed files with `git diff --name-only
--diff-filter=d BASE HEAD -- <critical paths>` (all but deletions; `BASE` and `HEAD` as
in § Guard changes) and, in a clean checkout of `HEAD`, runs the linter on each listed
file it covers, warnings included and with no cap on the number of findings, keeping the
full output as evidence. Read each exit code as the linter'\''s documentation defines it. A
file it did not fully check, a language it does not read, or a check it skipped is
reported as missing coverage, never as clean.

The brief stays short: the linter'\''s name and version, `HEAD`, the evidence location and,
per file, the exit code, the finding counts and every error-handling finding by line,
those in or near the changed code marked. Other findings stay in the evidence. The
reviewer'\''s normal diff read covers any suppression comment the diff adds or changes in
those paths, since a scan never reports what a suppression hides.

The reviewer reads each finding against the diff and the code around it, since a changed
caller can make an old swallow matter, and classifies it under the review classes: a
finding is a lead, not a defect. Moved or renamed code, a change outside the paths that
alters how errors reach them, and deleted files are left to that normal read; the listing
does not track them. The scan covers the linter'\''s mechanical checks in the listed files,
nothing more. Each scan is recorded as a receipt (§ Verification receipts); this adds to
§ Guard changes and replaces neither.

## Seats'
      ;;

    codex-seat.sh)
      # The header names a hook that exists on the author's machine as one of the seats
      # the wrapper protects. Anchored short of the hook's name.
      redact_block 'seat/stop-hook-mention' \
        '^# spent, `codex exec` dies with "You'\''ve hit your usage limit" and every seat that pinned$' \
        '^# Astra — the /council seat, the ' \
        '# spent, `codex exec` dies with "You'\''ve hit your usage limit" and every seat that pinned
# Astra — the /council seat, any hook you point at Codex, ad-hoc `codex exec` calls —'
      # cli_words() names its Python twin, a hook on the author's machine. Anchored past the
      # hook's name (the first word), which is replaced with a portable instruction.
      redact_line 'seat/cli-words-twin' \
        '^# [^ ]+ cli_words\(\) is the same rule in Python: keep the two in step\.$' \
        '# Any hook that re-implements cli_words() (in Python, say) must keep the two in step.'
      # The primary-model note names the author and quotes the author's usage meter;
      # the --light note names a private review hook. Anchored past both names.
      # Since 2026-11-18 this paragraph is history: the live header keeps it and adds the
      # current one below it, told apart by their dates. The dates are dropped here, so
      # the replacement says "became" and "needed", and leaves the Astra sentence to the
      # current paragraph: a published header that still said "PRIMARY is GPT-6.1 Sol"
      # above a model line that selects another model would be false.
      redact_block 'seat/primary-note' \
        '^# PRIMARY since [0-9-]+ is GPT-6\.1 Sol, [^ ]+ call after Codex review rounds used [0-9]+%$' \
        '^# 0\.153\.4'\''s catalog did not list it\. Astra is for when [^ ]+ asks for it\.$' \
        '# PRIMARY became GPT-6.1 Sol because, on a subscription, review rounds on Astra at high
# effort spend the usage window fast, and at Standard rates
# (developers.openai.com/codex/pricing) the same tokens cost ~6x less on 6.1 Sol. That
# needed CLI >= 0.163.0: 0.153.4'\''s catalog did not list it.'
      # The current-primary paragraph (2026-11-18). Two of its six lines credit a decision
      # to the author by name: the line that opens it and the Astra line. Each anchor runs
      # the whole line with the name matched as [^ ]+, never spelled, and the whole line
      # is replaced. The four lines between and after them are portable and flow through
      # untouched (the rate, the two CLI catalogs, the one-run override and its slug), so
      # no model slug is written in this file: the wrapper stays the one place they live.
      redact_line 'seat/primary-current' \
        '^# PRIMARY since [0-9-]+ is GPT-6\.2 Sol, [^ ]+ call the day after it shipped: the$' \
        '# PRIMARY is now GPT-6.2 Sol: the'
      redact_line 'seat/astra-on-request' \
        '^# together\. Astra is still only for when [^ ]+ asks, and is now GPT-6\.2 Astra: for that$' \
        '# together. Use Astra only when you ask for it by name; it is now GPT-6.2 Astra: for that'
      # THE ENVIRONMENT-GUARD COMMENTS (2026-11-17). Several spots in them are true of the
      # author's machine and are nothing a reader can use. Every one gets a LINE rule,
      # never a block: a block covers what lies between its two ends, so a line holding
      # a detail would be published the day it moved past the closing one. As a line
      # rule each such line is its own anchor, whole, with the detail as a shape: a
      # reworded line refuses, a moved one is still replaced.
      # First, the source of the allowlist, over two lines: a tool named in the
      # possessive with a file path inside a repository that is not published, then the
      # date its evidence was read. The name and the path are matched as [^ ]+ and the
      # date as [0-9-]+, never spelled. The two replacements keep what the sentence
      # claims and no more: the list is another tool's seat allowlist, its evidence was
      # read on a date the source gives, and (on the third line, which holds nothing of
      # the kind and flows through) real Codex seats have run on it since that reading.
      # They say nothing of how that other tool is started, or of when this wrapper
      # took the list.
      redact_line 'seat/env-allowlist-source' \
        '^# The names are [^ ]+ seat allowlist \([^ ]+ "A$' \
        '# The names are the seat allowlist of another tool of the author'\''s (its own evidence'
      redact_line 'seat/env-allowlist-evidence' \
        '^# seat'\''s environment is an allowlist", evidence read [0-9-]+\), which real Codex seats$' \
        '# was read earlier, and is not published here), which real Codex seats'
      # Second, a remark on which proxy variables the author's machine sets. Third, the
      # number of tool names counted in one test run. Neither holds a name the
      # deny-list could know, so its rule is all that stands between it and the public:
      # each anchor is the whole line, and the whole line is replaced. The remark and the
      # number are matched as shapes (.* between the fixed text either side, [0-9]+), so
      # this file does not repeat what it removes.
      # (The second anchor's spaces are the comment's own indentation, written out.)
      redact_line 'seat/proxy-machine' \
        '^# hold a password, and .*: a machine that needs one adds the name here$' \
        '# hold a password; a machine that needs a proxy adds the name here'
      redact_line 'seat/apps-count' \
        '^#                              \([0-9]+ mcp__codex_apps__ names without it\)\. Whether the$' \
        '#                              (without it the list held mcp__codex_apps__ names). Whether the'
      # One line of the allowlist itself names a file of the source
      # this wrapper is generated from, which is not published. The same file name is
      # already in this wrapper where its own --selftest requires it (see
      # seat/version-gate-probe below); this comment is new, so it does not add another.
      # The path is matched as a shape.
      redact_line 'seat/env-probe-mention' \
        '^#   CODEX_HOME  moves codex'\''s config and sign-in \([^ ]+ relies on it$' \
        '#   CODEX_HOME  moves codex'\''s config and sign-in (the author'\''s probe relies on it'
      # Fourth, the measurement behind allow_login_shell=false, which told what one
      # account's profile did to PATH and which tool then resolved to another install.
      # Two line rules, for the two lines that hold the detail. The lines between and
      # after them are the source's own words and its own date, and flow through.
      redact_line 'seat/login-shell-profile' \
        '^#                              system folders FIRST in PATH; the [^ ]+ profile used to$' \
        '#                              system folders FIRST in PATH; a profile may then'
      redact_line 'seat/login-shell-tool' \
        '^#                              live run: without this [^ ]+ resolved to another install$' \
        '#                              live run: without this one tool resolved differently'
      # Fifth, and the one rule here that touches the wrapper's CODE, not a comment: its
      # --selftest plants made-up secrets under variable names the seat must not hand on,
      # and one of those names is a product's private session variable. The value was
      # always fake. The name is matched as a shape ([A-Z_]+), never spelled, and replaced
      # by one that is plainly synthetic. What the row tests is unchanged: the seat passes
      # names on a fixed list, the row is judged on the names codex was started with, by
      # equality, and the synthetic name is as far off that list as the one it replaces;
      # the count of planted names stays the same. The anchor is the whole line with the
      # name's slot as a shape: a change to its fixed text, or its assignments in another
      # order, refuses. Any other name of that shape in the slot still matches, and the
      # line is replaced wherever in the file it stands. (Its spaces are the line's own
      # indentation.)
      # WHAT THIS RULE IS NOT: the guard. It repairs the one line where the name stands
      # today. A name that moves to another line, or is written a second time, is not
      # this rule's to catch and no shape could catch it: that is the deny-list's job,
      # which reads every published file whole. The name belongs on that list.
      redact_line 'seat/selftest-planted-name' \
        '^                 GEMINI_API_KEY=FAKE-SECRET-ENV-4 [A-Z_]+=FAKE-SECRET-ENV-5 AWS_SECRET_ACCESS_KEY=FAKE-SECRET-ENV-6$' \
        '                 GEMINI_API_KEY=FAKE-SECRET-ENV-4 SYNTH_FAKE_SESSION_TOKEN=FAKE-SECRET-ENV-5 AWS_SECRET_ACCESS_KEY=FAKE-SECRET-ENV-6'
      redact_line 'seat/light-hook' \
        '^# fallback is the same\. The council seat and the [^ ]+ hook never pass it\.$' \
        '# fallback is the same. The council seat and any review hook never pass it.'
      # The read-only seat (2026-11). A comment credits one setting to the author by
      # name. Anchored past the name.
      redact_line 'seat/web-search-owner' \
        '^#   -c web_search="disabled"   [^ ]+ call for the review seat; its effect on the real$' \
        '#   -c web_search="disabled"   chosen for the review seat; its effect on the real'
      # THE READ BOUNDARY (2026-11-18). Two header lines say more than a reader can use.
      # The first ends the sentence on what `--sandbox read-only` left readable with what
      # that once meant on the author's machine. That part is matched as a shape (.*
      # between the fixed text either side), so this file does not repeat what it removes,
      # and the replacement keeps the general statement: such a command could read any
      # file the account can. The second says where the measurement's evidence is kept,
      # with a date, beside the path of the probe, which is not published. Path, name and
      # date are shapes ([^ ]+, [0-9-]+); the replacement says only that the script is not
      # published here and adds no further mention of its file name. Line rules, each
      # line its own anchor, whole: a reworded line refuses, a moved one is still replaced.
      redact_line 'seat/read-limit-example' \
        '^# account can, and .* they were given\.$' \
        '# account can, whether or not the file lies inside the repository under review.'
      redact_line 'seat/boundary-evidence' \
        '^# [^ ]+; evidence: the [^ ]+ audit of [0-9-]+\):$' \
        '# a script of the author'\''s that is not published here):'
      # The version-gate refusal tells the reader to run the probe inside a private repo,
      # by name. Anchored past the name, on both sides of it. The replacement keeps the
      # words "codex-seat-probe.py": the wrapper'\''s own --selftest requires them in this
      # message, and the probe itself is not published here.
      redact_line 'seat/version-gate-probe' \
        '^  refuse "the read-only guarantees were measured on codex-cli \$VERIFIED_CLI, and '\''\$CODEX_BIN --version'\'' answered exit \$rc, \$\(shown "\$\{out:0:80\}"\)\. Nothing was run\. After a CLI upgrade: run '\''python3 -I tests/codex-seat-probe\.py'\'' in [^ ]+ against the new CLI; if every row holds, edit the VERIFIED_CLI line in \$0\."$' \
        '  refuse "the read-only guarantees were measured on codex-cli $VERIFIED_CLI, and '\''$CODEX_BIN --version'\'' answered exit $rc, $(shown "${out:0:80}"). Nothing was run. After a CLI upgrade: this published copy cannot be re-verified from here, because the probe the guarantees were measured with (codex-seat-probe.py) is kept with the wrapper'\''s source and not in this repository. Install the verified version ('\''npm i -g @openai/codex@$VERIFIED_CLI'\'') or take a later release of this wrapper that was verified on the newer CLI."'
      ;;

    agy-seat.sh)
      # Published from 2026-10-24: the live council command runs Gemini through this
      # wrapper, so the published council.md needs it beside codex-seat.sh. One private
      # spot: the header dates the seat's last run from the author's own logs.
      redact_block 'agy/last-run' \
        '^# the Gemini app still offers 3\.1 Pro\)\. The seat had not run since [0-9-]+ \(agy'\''s own$' \
        '^# run logs\), so nobody saw it break\. Here the slugs live in one file, `--check` reads$' \
        '# the Gemini app still offers 3.1 Pro). The seat had been idle, so nobody saw it break.
# Here the slugs live in one file, `--check` reads'
      ;;

    audit-claude-md.md)
      norules
      ;;

    council-seat.md)
      # Published from 2026-11-13: the council command seats its Claude seat as this
      # named agent, so the published council.md needs the agent file beside it. Verbatim
      # on purpose: the frontmatter IS the restriction (model, effort, the declared tool
      # list), and the command's shadow search holds the installed file to those exact
      # lines, so a rule that reworded them would publish a seat the search refuses.
      norules
      ;;

    *) return 1 ;;
  esac
}

# Startup: every row of tests/pairs.sh must have an arm above. Walked in dry mode, so
# the question is asked of the table that does the work, not of a second list.
dry=1
check_arm() {  # <live-rel> <published-rel>
  rules "${1##*/}" || fail rules "tests/pairs.sh row '$1 -> $2' has no arm in the rule table

  publicise.sh dispatches on the live file's basename ('${1##*/}'), and the table has no
  case for it: either the row was renamed and its rules are now dead, or the pair is new.
  Add an arm to rules() in tests/publicise.sh — redaction rules, or \`norules\` if the
  file is published verbatim — before anything is published. Nothing was written."
}
for_each_pair check_arm
dry=0

if [ "$no_rules" -eq 1 ] && pair_known "$name"; then
  echo "publicise: --no-rules is for a file outside tests/pairs.sh; '$name' is in the table and gets its rules regardless" >&9
  reported=1
  exit 2
fi

# The deny-list normaliser: carriage returns out, then surrounding whitespace, comments
# and blank lines (why each: where the list is read, below). Two stages, each writing a
# file and each status read. sh reports only a pipeline's LAST status, so `tr | sed` let
# a tr that printed part of the list and then failed hand sed the shortened list, and
# sed's 0 made it the deny-list: a token past the break published (Codex round 11). On a
# failure, dn_tool and dn_st name the stage and its status.
deny_norm() {  # <list> <out>; also writes <out>.cr
  dn_tool='tr'; dn_st=0
  tr -d '\r' < "$1" > "$2.cr" || dn_st=$?
  [ "$dn_st" -eq 0 ] || return 1
  dn_tool='sed'
  sed 's/^[[:space:]]*//; s/[[:space:]]*$//; /^#/d; /^$/d' "$2.cr" > "$2" || dn_st=$?
  [ "$dn_st" -eq 0 ]
}

# The Unicode deny scan (what it folds and why: where it runs, at the end). Exit 10 is a
# hit, with the first three hit lines on stdout; 11 is none; 2 is an error it caught.
uscan() {  # <normalised deny-list> <text>
  python3 -I -c '
import sys, unicodedata as u
class Unknown(Exception):
    pass
def known(s, where):
    for c in s:
        if u.category(c) == "Cn":
            raise Unknown("%s holds U+%04X, which this python3 (Unicode %s) does not know, so"
                          " it cannot fold it" % (where, ord(c), u.unidata_version))
    return s
def fold(s):
    return u.normalize("NFKD", u.normalize("NFKD", u.normalize("NFD", s).casefold()).casefold())
FILLERS = (chr(0x115F), chr(0x1160))
def drop(s):
    return "".join(c for c in s
                   if u.category(c)[0] != "M" and u.category(c) != "Cf" and c not in FILLERS)
def views(s):
    return (drop(fold(s)), drop(fold(drop(u.normalize("NFD", s)))))
try:
    toks = []
    with open(sys.argv[1], "rb") as fh:
        for t in fh.read().decode("utf-8").split("\n"):
            if t:
                v = views(known(t, "a deny-list token"))
                if not (v[0] and v[1]):
                    raise Unknown("a deny-list token is nothing but marks and invisible characters,"
                                  " so it names no text to look for")
                toks.append(v)
    hits = []
    with open(sys.argv[2], "rb") as fh:
        for n, raw in enumerate(fh, 1):
            line = known(raw.decode("utf-8").rstrip("\n"), "line %d of the output" % n)
            seen = views(line)
            if any(t[0] in seen[0] or t[1] in seen[1] for t in toks):
                hits.append("%d:%s" % (n, line))
    out = "".join(h + "\n" for h in hits[:3])
    sys.stdout.buffer.write(out.encode("utf-8"))
    rc = 10 if hits else 11
except Exception as e:
    sys.stderr.write("unicode deny scan: %s: %s\n" % (type(e).__name__, e))
    rc = 2
sys.exit(rc)
' "$1" "$2"
}

# Tool probes. A tool's answer is read as a verdict on the live file (an anchor that moved,
# a block that never closed, a byte that is not UTF-8, a token found or not) only once
# that tool has given the right answer on known inputs, and only on the status it
# documents for that verdict: grep's 1 is "no match", the rule awk's own `exit 1` is "no
# block", iconv's failure after a passing probe is a bad byte, the deny scan's 10 and 11
# are a hit and none. A tool that answers yes or no is asked both ways, so a stub that
# always exits 0 is caught as surely as one that always fails (an iconv that passes
# everything would let a bad byte hide text from the deny scans, a deny scan that always
# says "none" would pass every token). A tool that copies or rewrites text (cat, mv, tr,
# sed) must give the known output, since one that exits 0 having written nothing, or
# too little, would drop a rule's redaction or shorten the deny-list. A missing or broken
# tool fails on every input (a grep whose shared library is gone exits 127, a stub exits
# 1 like a real "no match"), and reading that as the file's fault prescribes the wrong
# repair for a file that is fine. Any other answer names the tool, as [scan]. The probes
# exercise what the rules use: an ERE with a group through grep -E, a pattern carried in
# ENVIRON and an END exit through awk, a line holding é through iconv (a check that
# rejects every byte above 127 fails), a list with CRLF endings, indentation, comments
# and a blank line through the deny-list normaliser, and "ÉQUIPE" against the token
# "équipe" through the deny scan (a hit only its fold can make).
# No pipeline carries a verdict, since sh reads only a pipeline's last status: the ones
# left feed a probe from printf, or carry a message (fail(), found_lines()).
# ponytail: a tool that answers the probe right and the file wrong (an input-dependent bug)
# is still read as a verdict. Upgrade: none planned; that is a broken tool, not a refusal.
probe_fail() {  # <tool> <what it was asked>
  fail scan "$1 gave the wrong answer on a known input ($2), so no answer it gives can
  be used to judge $live. Restore a working $1 on PATH; the live file may be fine.
  Nothing was written."
}
[ "$(printf 'cat probe\n' | cat)" = 'cat probe' ] || probe_fail cat "a line on stdin"
printf 'mv probe\n' > "$work/probe.mv"
probe_st=0; mv -f "$work/probe.mv" "$work/probe.moved" || probe_st=$?
{ [ "$probe_st" -eq 0 ] && [ ! -e "$work/probe.mv" ] && [ "$(cat "$work/probe.moved")" = 'mv probe' ]; } \
  || probe_fail mv "moving a file, status $probe_st"
probe_re='^pro(be)? line$'
probe_awk='BEGIN { re = ENVIRON["PROBE_RE"] } $0 ~ re { hit = 1; next } { print } END { if (!hit) exit 1 }'
printf 'probe line\n' | grep -E -q -- "$probe_re" || probe_fail grep "grep -E on a matching line"
probe_st=0; printf 'other line\n' | grep -E -q -- "$probe_re" || probe_st=$?
[ "$probe_st" -eq 1 ] || probe_fail grep "grep -E on a line that does not match, status $probe_st"
probe_out=$(printf 'probe line\nkept\n' | PROBE_RE=$probe_re awk "$probe_awk") && [ "$probe_out" = kept ] \
  || probe_fail awk "a pattern from ENVIRON on a matching line"
probe_st=0; printf 'other line\n' | PROBE_RE=$probe_re awk "$probe_awk" > /dev/null || probe_st=$?
[ "$probe_st" -eq 1 ] || probe_fail awk "an END exit 1 with no matching line, status $probe_st"
printf 'utf-8 probe \303\251\n' | iconv -f UTF-8 -t UTF-8 > /dev/null || probe_fail iconv "a valid UTF-8 line"
if printf 'utf-8 probe \377\n' | iconv -f UTF-8 -t UTF-8 > /dev/null; then probe_fail iconv "a byte that is not UTF-8"; fi
printf ' zq1 \r\n# note\r\n\r\n\tzq2\t\n   # indented\nzq3\r\n' > "$work/probe.deny"
deny_norm "$work/probe.deny" "$work/probe.norm" \
  || probe_fail "$dn_tool" "the deny-list normaliser on a known list, status $dn_st"
[ "$(cat "$work/probe.norm.cr")" = "$(printf ' zq1 \n# note\n\n\tzq2\t\n   # indented\nzq3')" ] \
  || probe_fail tr "tr -d on a list with CRLF endings"
[ "$(cat "$work/probe.norm")" = "$(printf 'zq1\nzq2\nzq3')" ] \
  || probe_fail sed "the deny-list trim on a known list"
printf '\303\251quipe\n' > "$work/probe.tok"
printf 'the \303\211QUIPE line\n' > "$work/probe.hit"
printf 'another line\n' > "$work/probe.miss"
probe_st=0; uscan "$work/probe.tok" "$work/probe.hit" > /dev/null || probe_st=$?
[ "$probe_st" -eq 10 ] || probe_fail python3 "the Unicode deny scan on a token in other capitals, status $probe_st"
probe_st=0; uscan "$work/probe.tok" "$work/probe.miss" > /dev/null || probe_st=$?
[ "$probe_st" -eq 11 ] || probe_fail python3 "the Unicode deny scan on a line without the token, status $probe_st"

cat -- "$live" > "$cur"

if pair_known "$name"; then
  rules "$name" || fail rules "'$name' is in tests/pairs.sh but has no arm in the rule table (the startup check should have refused this)"
elif [ "$no_rules" -eq 1 ]; then
  : # The caller vouched that this file needs no rules; the scan below still runs.
else
  fail unknown-file "unknown file '$name': this repo publishes no file by that name (see tests/pairs.sh),
  so no redaction rules exist for it and it would ship with only the deny-list between
  it and the public. Either:
    1. add the pair to tests/pairs.sh and its arm to rules() (a renamed live file); or
    2. re-run with --no-rules if the file genuinely carries nothing to redact.
  Nothing was written."
fi

# Both output scans below go through scan(), which reads the output as TEXT (-a) and
# decides on grep's exit status, never on whether anything was printed. GNU grep 3.5 and
# later reports a match in a file it judges binary (a NUL byte, or bytes invalid in the
# locale) as one notice on STDERR with nothing on stdout, so a test of the captured text
# read that match as clean and published it; BSD grep puts the notice on stdout, which is
# why only Linux, CI's platform, ever showed it. A grep error (status 2 or more) is a
# refusal, not a pass, and fail() quotes grep's own words after the class line. The
# matched lines lose their NUL bytes on the way to the message, so the message itself
# stays text.
#
# scan() reads bytes (LC_ALL=C), so what it matches never depends on the caller's
# locale; matching beyond ASCII is the Unicode deny scan's job. LC_ALL=C is prefixed to
# grep, an external command, so it cannot outlive the call (prefixed to a shell function,
# sh in POSIX mode would keep it for the rest of the script).
scan() {  # <grep-args...>: 0 on a match (the lines in $work/found), 1 on none
  scan_st=0
  LC_ALL=C grep -a -n "$@" "$cur" > "$work/found" || scan_st=$?
  [ "$scan_st" -le 1 ] || fail scan "grep failed (status $scan_st) scanning the output for $live. Nothing was written."
  return "$scan_st"
}
found_lines() { tr -d '\000' < "$work/found" | head -3 | sed 's/^/    /'; }

# The output must be valid UTF-8. Every tool here reads a byte that is not UTF-8 its own
# way: under a UTF-8 locale BSD grep misses even a plain ASCII token on a line holding
# one, a negated class like [^0-9A-Za-z] matches nothing at one, BSD sed refuses the
# line, GNU sed passes it. Rather than prove each scan against each encoding error, an
# output that is not UTF-8 is refused outright: these are markdown and shell files, and
# none of the published ones holds such a byte. (A NUL is valid UTF-8; scan() handles it.)
# iconv was proven able to judge before the rules ran (the tool probes above).
if ! iconv -f UTF-8 -t UTF-8 < "$cur" > /dev/null; then
  fail block "the output for $live is not valid UTF-8.

  A byte that is not UTF-8 can hide text from the scans below, so nothing that holds one
  is published. iconv stops at the first such byte and names its position:
    iconv -f UTF-8 -t UTF-8 < \"$live\" > /dev/null
  Remove or re-encode it in the live file. Nothing was written."
fi

# Ledger ids — runs for every file, whether or not any rule fired. The author's live
# comments cite private work-ledger items as `ow-` plus six hex digits. They are opaque,
# but they mean nothing to a reader here and point at a private ledger, and no fixed
# deny-list token can name ids that do not exist yet. The two shapes the live comments
# use are stripped: " (<id>)" goes whole, and "(<id>, " keeps its parenthesis. An id
# left in any other shape is a REFUSAL, case-insensitive, with only a letter or digit on
# either side exempting it ("flow-…", seven hex digits), so a shape nobody wrote a strip
# for cannot ship by default. An id is ASCII, so the strip and the scan read bytes
# (LC_ALL=C) and do not depend on the caller's locale.
LC_ALL=C sed -e 's/ (ow-[0-9a-f]\{6\})//g' -e 's/(ow-[0-9a-f]\{6\}, /(/g' "$cur" > "$nxt" \
  || fail scan "rule 'ledger-ids': sed stopped with status $? on $live, so whether ledger
  ids are left in it is unknown. Restore a working sed on PATH; the live file may be fine.
  Nothing was written."
advance ledger-ids
if scan -i -E '(^|[^0-9A-Za-z])ow-[0-9a-f]{6}([^0-9A-Za-z]|$)'; then
  fail deny-hit "a work-ledger id is left in the output for $live:

$(found_lines)

  Only \" (<id>)\" and \"(<id>, \" are stripped. Reword the live comment, or add its shape
  to the ledger-ids strip above. Nothing was written."
fi

# Deny-list scan — runs for every file, whether or not any rule fired.
# An unreadable list is a REFUSAL, not a skip: a redaction tool with no idea what is
# private must not be the thing that decides a file is safe to publish.
if [ ! -r "$DENY_FILE" ]; then
  fail deny-list "no readable deny-list at $DENY_FILE

  This is the list of strings that must never reach the published copy. It is
  machine-local by design — committing it here would publish them.
  Next step, if you have no list yet:
    cp $here_tests/publicise-deny.example \"$DENY_FILE\"
  then edit it to name your own private projects, repos and usernames. If a list is
  there and this user cannot read it, fix its permissions; never copy the example over
  a real list. Override the path with PUBLICISE_DENY=/some/other/file."
fi

# Normalise before use. CR: a list saved with CRLF endings makes every token end in a
# carriage return and match nothing. Surrounding whitespace: a trailing space on a token
# turns "ACME" into "ACME " and misses "ACME.md". Then comments (with or without leading
# indentation) and blank lines go, and what survives is counted. deny_norm (above, and
# proven by the probes) reads each stage's status: a stage that fails would hand on a
# shortened list, and a token past the break would publish.
deny_norm "$DENY_FILE" "$work/deny" || fail scan "$dn_tool stopped with status $dn_st normalising the deny-list at $DENY_FILE,
  so which tokens it names is unknown, and a shortened list would let private text
  through. Restore a working $dn_tool on PATH; the list may be fine. Nothing was written."
# Counted with the same read the byte scan below uses, so no tool stands between the list
# and the number that says it is not empty (a grep -c behind `|| true` read any grep
# failure as an empty list), and the count and the scan cannot disagree about a last
# line with no newline.
ntokens=0
while IFS= read -r token || [ -n "$token" ]; do ntokens=$((ntokens + 1)); done < "$work/deny"
[ "$ntokens" -gt 0 ] || fail deny-list "deny-list at $DENY_FILE has no tokens

  Only comments and blank lines survived normalisation. An empty idea of \"private\"
  would pass every file, so this is a refusal. Add the names that only mean something
  inside your own setup — see tests/publicise-deny.example."

deny_hit() {
  fail deny-hit "a deny-list token is present in the output for $live:

$(found_lines)

  This text would have been published. Either add a redaction rule above for it,
  or change the wording in the live file. Nothing was written."
}

# Two views of the same list; a hit in either refuses.
#
# 1. Bytes, one grep per token (LC_ALL=C, -i folds A-Z): exact and locale-free.
# `|| [ -n "$token" ]`: sed preserves a missing final newline, and a plain `read` never
# returns an unterminated last line. The count above was once `grep -c ''`, which still
# counted it: a list whose only (or last) token lacked a newline was counted, waved
# through, and never scanned. The count now uses this same read.
while IFS= read -r token || [ -n "$token" ]; do
  # NB: `grep | head` would report head's exit status (always 0) and fire on every
  # file; scan() keeps grep's own status.
  if scan -i -F -- "$token"; then deny_hit; fi
done < "$work/deny"

# 2. Unicode: token and output compared under compatibility caseless matching (Unicode
# D146, NFKD(casefold(NFKD(casefold(NFD(x)))))), whatever the locale. grep -i folds one
# character to one and compares code points as written, so it passed "STRASSE" for a list
# naming "straße", a decomposed "é" (e + U+0301, as text copied from a macOS file name
# arrives) for a precomposed one, a ligature or a full-width letter for its plain spelling.
# Over-matching is the safe direction: a fold that joins two spellings can only refuse more.
# Both sides then drop what a reader does not see as a letter of its own: every
# mark (category M), every format character (Cf: zero-width space and joiners, soft hyphen,
# word joiner, direction controls, byte-order mark) and the two Hangul fillers left after
# NFKD. A substring test on the fold alone missed a token with one more mark on one of its
# letters (canonical ordering sorts the marks, and the token's own mark is no longer next
# to its letter), a token typed without its accent, and a token with a mark or a
# zero-width character between two letters. Token and line are compared twice, and a
# hit in either refuses. First with the drop after the fold: dropping the same characters
# from both sides keeps every match the fold alone made. Then with a drop before the fold
# as well, because case folding turns one mark, U+0345 (the Greek iota subscript), into
# the letter iota, which the first comparison then keeps between a token's letters. The
# second alone would lose a match the fold made (a small alpha with that subscript against
# its capitals, which are two letters), which is why both run. It only decides: the text
# is never rewritten. Its price is more refusals: a token "résumé" now stops a file that says
# "resume", and in scripts that write vowels as marks a token matches its consonants.
# A token that is nothing but marks and format characters names no text; it stops the run.
# ponytail: a homoglyph from another script (Cyrillic "а" for Latin "a") still passes; a
# confusables skeleton (Unicode TR39) is the upgrade if a token is ever disguised on purpose.
# ponytail: a token that holds an iota subscript AND is dressed with another one, and a
# Turkish dotless "ı" for "i" (no case folding joins them outside a Turkish locale), pass.
# ponytail: a token broken by a space, punctuation or a line break, an invisible character
# that is not category M or Cf (a blank Braille cell), and text in another encoding
# (base64, percent-escapes) still pass; none is a spelling of the token a fold can undo.
# The fold is only as complete as this python3's Unicode tables. A character newer than
# them (category Cn, unassigned as far as they know) has no case mapping or decomposition
# here, so "Ɤ" (U+A7CB, added in Unicode 16) passed a list naming "ɤ" on a python3 with
# Unicode 14. Unicode's Case Folding Stability and Normalization Stability policies freeze
# this fold and the decompositions for every character a table does know, so an unknown
# character is the only gap, and a token or an output line holding one is a refusal that
# names the code point, never a guess.
# ponytail: fail-closed on the reader's tables, so an older python3 refuses ordinary text
# holding a newer character (an emoji added after its Unicode version); the refusal names
# the code point, and a newer python3 is the fix.
# Tokens split on LF alone, as grep and the byte loop read them: splitlines() also breaks
# at U+2028, U+0085 and the other separators Python counts as line ends, and turned one
# token into two that each matched far more than the token did.
# Exit 10 is a hit (lines in $work/found), 11 none. Those two are never what a failure
# returns: an uncaught error, a syntax error or a broken python3 exits 1, a missing one
# 127, so anything but 10 or 11 refuses, and a crash cannot read as "clean".
uscan_st=0
uscan "$work/deny" "$cur" > "$work/found" || uscan_st=$?
case $uscan_st in
  10) deny_hit ;;
  11) ;;
  *) fail scan "the Unicode deny scan could not run or could not judge the text (status $uscan_st) for $live

  It needs python3, a deny-list that is valid UTF-8 and whose every token holds at least
  one letter, digit or sign of its own, and Unicode tables that know every character in
  the list and the output. A scan that cannot judge is a refusal, not a
  pass. Nothing was written." ;;
esac

# The one write to stdout. From here an unexpected stop may leave part of the output with
# the caller, and the EXIT trap says so instead of "Nothing was written".
emitting=1
cat "$cur"
