#!/usr/bin/env bash
# Worked demo: a small fake team of 3 workers and 6 jobs with dependencies.
#
#   researcher  J-0001 gather facts           -> J-0004 make the chart
#   writer      J-0002 outline   (needs J-0001) -> J-0003 draft (needs J-0002)
#   checker     J-0005 check draft (needs J-0003 + J-0004)
#   writer      J-0006 publish note (needs J-0005)
#
# No agents are called. Each "worker run" is simulated by the commands a
# worker would run, and the clock is moved with KIT_NOW, so the output is the
# same every time. Usage: examples/demo-team.sh [output-dir]
set -u
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT="${1:-$(mktemp -d)}"
mkdir -p "$OUT"
echo "# pointer only: run kit-brief first" > "$OUT/MEMORY.md"
"$REPO/bin/kit-init" "$OUT/team" --memory "$OUT/MEMORY.md" >/dev/null
export KIT_HOME="$OUT/team"
export KIT_TEST_MODE=1   # the demo uses a simulated clock (KIT_NOW)
B="$KIT_HOME/bin"
mkdir -p "$KIT_HOME/out"
step() { echo; echo "### $*"; }
at() { export KIT_NOW="$1"; }
# Files a worker writes get the simulated time, so the proof check
# ("changed after the claim") works with the simulated clock.
stamp() { touch -d "$KIT_NOW" "$@"; }

step "Mon 09:00  The founder sets a goal. The supervisor writes the card and the jobs."
at 2027-01-04T09:00:00Z
"$B/kit-decide" add --topic note-scope --by founder --source "chat Mon 08:55" \
  --text "One 2-page note on our test results. Publish by Wed 18:00."
cat > "$KIT_HOME/state/projects/results-note.md" <<'EOF'
# Card: results-note
Goal: A 2-page note on our test results that customers can read.
Done when: out/note.md published and the checker's review passed.
Next deadline: 2027-01-06T18:00:00Z publish
Owner: writer
Blocked by: J-0001
Basis: human-set (decision D-0001); kit-eta once 3 jobs are done
Updated: 2027-01-04T09:00:00Z by supervisor
EOF
"$B/kit-job" add --title "Gather the test facts"  --owner researcher --type research --done-test "out/facts.md lists every test with its result"
"$B/kit-job" add --title "Outline the note"       --owner writer --type outline --deps J-0001 --done-test "out/outline.md has 5-8 headings" \
  --check 'cmd:test $(grep -c . out/outline.md) -ge 5'
"$B/kit-job" add --title "Draft the note"         --owner writer --type draft   --deps J-0002 --done-test "out/note.md is 600-900 words" --deadline 2027-01-05T18:00:00Z \
  --check 'cmd:n=$(wc -w < out/note.md); test $n -ge 600 -a $n -le 900' 
"$B/kit-job" add --title "Make the results chart" --owner researcher --type chart --deps J-0001 --done-test "out/chart.svg exists"
"$B/kit-job" add --title "Check draft and chart"  --owner checker --type review --deps J-0003,J-0004 --done-test "out/review.md says PASS" \
  --check "cmd:grep -q PASS out/review.md"
"$B/kit-job" add --title "Publish the note"       --owner writer --type publish --deps J-0005 --done-test "out/published.txt has the final path" --deadline 2027-01-06T18:00:00Z

step "Mon 09:05  Workers poll on their own schedules. Only the researcher has ready work."
at 2027-01-04T09:05:00Z
for w in researcher writer checker; do echo "- $w:"; "$B/kit-job" poll --owner $w; echo "  (exit $?)"; done

step "Mon 09:10  The researcher claims J-0001; it tries to close it early, with no file. Refused."
at 2027-01-04T09:10:00Z
"$B/kit-job" poll --owner researcher --run-id run-r1 --claim
"$B/kit-job" done J-0001 --run-id run-r1 --proof out/facts.md
"$B/kit-mistake" add --what "Tried to close a job before the output existed" --cause "habit of saying done first" --found-by script

step "Mon 09:50  Facts written. J-0001 done; J-0002 and J-0004 become ready at once (no supervisor needed)."
at 2027-01-04T09:50:00Z
printf 'test A: pass\ntest B: fail\ntest C: pass\n' > "$KIT_HOME/out/facts.md"; stamp "$KIT_HOME/out/facts.md"
"$B/kit-job" done J-0001 --run-id run-r1 --proof out/facts.md

step "Mon 10:00  Writer and researcher work in parallel."
at 2027-01-04T10:00:00Z
"$B/kit-job" poll --owner writer --run-id run-w1 --claim
"$B/kit-job" poll --owner researcher --run-id run-r2 --claim
at 2027-01-04T10:40:00Z
printf '1. Why\n2. What we tested\n3. Results\n4. What failed\n5. Next\n' > "$KIT_HOME/out/outline.md"; stamp "$KIT_HOME/out/outline.md"
"$B/kit-job" done J-0002 --run-id run-w1     # the supervisor's preset check runs
at 2027-01-04T11:30:00Z
echo '<svg xmlns="http://www.w3.org/2000/svg"/>' > "$KIT_HOME/out/chart.svg"; stamp "$KIT_HOME/out/chart.svg"
"$B/kit-job" done J-0004 --run-id run-r2 --proof out/chart.svg

step "Mon 11:35  The supervisor needs the founder. It checks the record first."
at 2027-01-04T11:35:00Z
"$B/kit-check-asked" --topic note-scope "How long should the note be?"; echo "  (exit $?: already answered, so no question is sent)"
"$B/kit-check-asked" "Should the note name test B as a failure?"; echo "  (exit $?: new question)"
"$B/kit-ask" add --topic test-b --question "Should the note name test B as a failure?" \
  --options "A) yes, plainly  B) leave it out" --recommend A --impact "honest; one paragraph more" \
  --undo "edit the note before publish" --default A --wait-hours 4

step "Mon 12:00  The writer drafts the note (an hour of work)."
at 2027-01-04T12:00:00Z
"$B/kit-job" poll --owner writer --run-id run-w2 --claim
at 2027-01-04T13:00:00Z
python3 -c "print(' '.join(['word'] * 700))" > "$KIT_HOME/out/note.md"
"$B/kit-job" done J-0003 --run-id run-w2

step "Mon 13:05  ETA for publishing, from measured durations (4 jobs done: the basis is still thin)."
at 2027-01-04T13:05:00Z
"$B/kit-eta" stats
"$B/kit-eta" job J-0006

step "Mon 15:40  Founder silent for 4 h. The default (A) applies and becomes a decision."
at 2027-01-04T15:40:00Z
"$B/kit-ask" expire

step "Mon 16:00  Checker reviews. Publish follows."
at 2027-01-04T16:00:00Z
"$B/kit-job" poll --owner checker --run-id run-c1 --claim
at 2027-01-04T16:30:00Z
echo "PASS: numbers match out/facts.md; test B named as failed (D-0003)" > "$KIT_HOME/out/review.md"
"$B/kit-job" done J-0005 --run-id run-c1     # runs the check the supervisor set when adding the job
at 2027-01-04T16:45:00Z
"$B/kit-job" poll --owner writer --run-id run-w3 --claim
at 2027-01-04T17:00:00Z
echo "out/note.md" > "$KIT_HOME/out/published.txt"; stamp "$KIT_HOME/out/published.txt"
"$B/kit-job" done J-0006 --run-id run-w3 --proof out/published.txt
sed -i 's/^Blocked by: .*/Blocked by: none/; s/^Next deadline: .*/Next deadline: none (done 2027-01-04T17:00:00Z)/' "$KIT_HOME/state/projects/results-note.md"

step "Mon 17:05  Start-of-run brief for the next supervisor run"
at 2027-01-04T17:05:00Z
"$B/kit-brief"

step "Mon 17:10  Daily scorecard and go/no-go (thresholds in config/go-no-go.json)"
# The demo runs on a test clock (KIT_NOW), which the gate would rightly fail.
# Only for the demo, drop that one check.
python3 -c "import json,sys;p=sys.argv[1];c=json.load(open(p));c.pop('max_clock_override_records');json.dump(c,open(p,'w'),indent=1)" \
  "$KIT_HOME/config/go-no-go.json"
"$B/kit-scorecard" --hours 12 --gate; echo "(exit $?)"
"$B/kit-budget"
"$B/kit-secrets-scan"
echo
echo "Demo folder: $KIT_HOME"
