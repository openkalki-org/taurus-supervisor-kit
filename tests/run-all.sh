#!/usr/bin/env bash
# End-to-end test: runs every bin/ tool in a temporary team folder.
# Usage: tests/run-all.sh        (exit 0 = all passed)
# Needs: bash, python3 (stdlib only). Uses a local HTTP server on 127.0.0.1
# for the URL-proof test; set KIT_TEST_NO_HTTP=1 to skip that part.

set -u
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'kill $HTTP_PID 2>/dev/null; rm -rf "$TMP"' EXIT   # HTTP_PID may hold several pids
HTTP_PID=""
PASSED=0; FAIL=0

ok()   { PASSED=$((PASSED+1)); echo "  ok   $1"; }
bad()  { FAIL=$((FAIL+1)); echo "  FAIL $1"; }
# expect <exit-code> <name> <command...>
expect() {
  local want="$1" name="$2"; shift 2
  local out; out="$("$@" 2>&1)"; local got=$?
  if [[ "$got" == "$want" ]]; then ok "$name"; else bad "$name (exit $got, want $want)"; echo "$out" | sed 's/^/       /'; fi
  LAST="$out"
}
# contains <name> <needle>   (checks $LAST)
# mk <file> <text>: write a file and stamp it with the simulated clock, so the
# "changed after the claim" proof check sees it as new output.
mk() { mkdir -p "$(dirname "$1")"; printf '%s\n' "$2" > "$1"; touch -d "$KIT_NOW" "$1"; }
contains() { if grep -qF -- "$2" <<<"$LAST"; then ok "$1"; else bad "$1 (missing: $2)"; echo "$LAST" | sed 's/^/       /'; fi; }
lacks()    { if grep -qF -- "$2" <<<"$LAST"; then bad "$1 (unexpected: $2)"; else ok "$1"; fi; }

echo "== setup"
echo "# memory pointer" > "$TMP/MEMORY.md"
expect 0 "kit-init creates a team folder" "$REPO/bin/kit-init" "$TMP/team" --memory "$TMP/MEMORY.md"
expect 1 "kit-init refuses an existing folder" "$REPO/bin/kit-init" "$TMP/team" --memory "$TMP/MEMORY.md"
export KIT_HOME="$TMP/team"
export KIT_TEST_MODE=1   # allows the KIT_NOW test clock
B="$KIT_HOME/bin"
setcmd(){ python3 -c "import json,sys;p=sys.argv[1];c=json.load(open(p));c['jobs']['allow_cmd_proofs']=(sys.argv[2]=='on');json.dump(c,open(p,'w'),indent=2)" "$KIT_HOME/config/kit.json" "$1"; }
expect 0 "cmd proofs are OFF by default" python3 -c "import json,sys;sys.exit(json.load(open(sys.argv[1]))['jobs']['allow_cmd_proofs'] is not False)" "$KIT_HOME/config/kit.json"
setcmd on   # the rest of the suite exercises cmd: proofs explicitly

echo "== --help on every tool"
for t in "$B"/kit-*; do expect 0 "$(basename "$t") --help" "$t" --help; done

echo "== kit-decide"
export KIT_NOW=2027-01-04T08:00:00Z
expect 0 "add decision" "$B/kit-decide" add --topic hosting --by founder --source "chat 08:00" --text "Use the small server."
expect 0 "add newer decision" "$B/kit-decide" add --topic hosting --by founder --source "chat 08:05" --text "Use the big server."
contains "newer names the one it replaces" "replaces D-0001"
expect 0 "list current" "$B/kit-decide" list
contains "newest wins" "Use the big server."
lacks "replaced one hidden" "small server"
expect 0 "list --all keeps history" "$B/kit-decide" list --all
contains "history kept" "small server"
expect 2 "add without text refused" "$B/kit-decide" add --topic x --by founder --source chat

echo "== kit-check-asked"
expect 0 "finds existing answer" "$B/kit-check-asked" "Which server should we use for hosting?"
contains "current answer shown first" "D-0002 decision [hosting]"
expect 1 "nothing found for a new question" "$B/kit-check-asked" "What colour is the logo?"

echo "== kit-ask"
expect 0 "add reversible question" "$B/kit-ask" add --topic logo --question "What colour is the logo?" \
  --options "A) blue  B) green" --recommend A --impact "brand look only" --undo "swap file, 5 min" --default A --wait-hours 6
expect 1 "re-ask of an open question refused" "$B/kit-ask" add --topic logo-2 --question "What colour is the logo?" \
  --options "A/B" --recommend A --impact x --undo y --default A
expect 1 "re-ask of an answered topic refused" "$B/kit-ask" add --topic hosting --question "Which server for hosting?" \
  --options "A/B" --recommend A --impact x --undo y --default A
expect 2 "reversible without default refused" "$B/kit-ask" add --topic t1 --question "Ship on Friday?" \
  --options "A/B" --recommend A --impact x --undo y
expect 2 "irreversible with default refused" "$B/kit-ask" add --topic keys --question "Rotate the payment key?" \
  --options "A/B" --recommend A --impact x --undo none --default A --irreversible
expect 0 "irreversible without default accepted" "$B/kit-ask" add --topic keys --question "Rotate the payment key?" \
  --options "A) now  B) next week" --recommend A --impact "short outage" --undo "cannot be undone" --irreversible
expect 0 "add a third question" "$B/kit-ask" add --topic launch --question "Launch the beta on Monday?" \
  --options "A) Monday  B) Wednesday" --recommend B --impact "two more test days" --undo "move date" --default B --wait-hours 48
expect 0 "answer a question" "$B/kit-ask" answer Q-0003 --answer "A, Monday" --by founder --source "chat 08:30"
expect 0 "answer became a decision" "$B/kit-decide" list --topic launch
contains "decision text" "A, Monday"
export KIT_NOW=2027-01-04T14:30:00Z
expect 0 "expire applies due default" "$B/kit-ask" expire
contains "default applied" "Q-0001->"
export KIT_NOW=2027-01-05T10:30:00Z
expect 0 "expire never defaults irreversible" "$B/kit-ask" expire
contains "irreversible flagged" "IRREVERSIBLE, still waiting"
expect 0 "list open" "$B/kit-ask" list
contains "only the irreversible one is open" "Q-0002"
lacks "answered one closed" "Q-0003"

echo "== kit-mistake"
expect 0 "log a mistake" "$B/kit-mistake" add --what "Claimed done before checking output" --cause "no proof step" --found-by founder
expect 0 "seen again" "$B/kit-mistake" seen M-0001 --note "again on the FAQ job"
contains "rule shown" "turn this into a script check"
expect 1 "strict list fails on open repeat" "$B/kit-mistake" list --strict
expect 2 "check must exist" "$B/kit-mistake" check M-0001 --check bin/does-not-exist
expect 0 "link a real check" "$B/kit-mistake" check M-0001 --check bin/kit-job
expect 0 "strict list passes" "$B/kit-mistake" list --strict

echo "== kit-lock"
export KIT_NOW=2027-01-05T11:00:00Z
expect 0 "acquire" "$B/kit-lock" acquire supervisor --owner RUN-A --ttl 600
expect 1 "second owner refused" "$B/kit-lock" acquire supervisor --owner RUN-B --ttl 600
expect 0 "same owner re-enters" "$B/kit-lock" acquire supervisor --owner RUN-A --ttl 600
expect 0 "status shows holder" "$B/kit-lock" status
contains "holder listed" "owner=RUN-A"
expect 1 "non-owner cannot release" "$B/kit-lock" release supervisor --owner RUN-B
export KIT_NOW=2027-01-05T11:11:00Z
expect 0 "stale lock taken over" "$B/kit-lock" acquire supervisor --owner RUN-B --ttl 600
expect 0 "owner releases" "$B/kit-lock" release supervisor --owner RUN-B
expect 0 "status empty" "$B/kit-lock" status
contains "no locks" "no locks held"

echo "== kit-pending"
expect 3 "empty queue" "$B/kit-pending" take --run-id R0
expect 0 "queue a message" "$B/kit-pending" add --from chat --text "Can we move the demo?"
expect 0 "list keeps it" "$B/kit-pending" list
expect 0 "take prints it" "$B/kit-pending" take --run-id R1
contains "message shown" "move the demo"
expect 3 "queue drained" "$B/kit-pending" take --run-id R1

echo "== kit-job"
export KIT_NOW=2027-01-05T12:00:00Z
expect 2 "add without done-test refused" "$B/kit-job" add --title x --owner writer
expect 0 "add J-0001" "$B/kit-job" add --title "Write FAQ" --owner writer --type doc --done-test "out/faq.md exists" --deadline 2027-01-05T15:00:00Z
expect 0 "add J-0002 depends on J-0001" "$B/kit-job" add --title "Review FAQ" --owner checker --type review --deps J-0001 --done-test "review passes"
contains "starts blocked" "(blocked)"
expect 1 "unknown dependency refused" "$B/kit-job" add --title x --owner a --deps J-0099 --done-test y
expect 3 "checker has nothing ready" "$B/kit-job" poll --owner checker
expect 1 "cannot claim a blocked job" "$B/kit-job" claim J-0002 --owner checker --run-id R2
expect 0 "writer polls and claims" "$B/kit-job" poll --owner writer --run-id R1 --claim
contains "claimed" "CLAIMED J-0001"
expect 1 "done without claim refused" "$B/kit-job" done J-0002 --run-id R2 --proof out/faq.md
export KIT_NOW=2027-01-05T13:00:00Z
expect 1 "done with missing file refused" "$B/kit-job" done J-0001 --run-id R1 --proof out/faq.md
mk "$KIT_HOME/out/faq.md" "Q1 ..."
expect 0 "done with file proof" "$B/kit-job" done J-0001 --run-id R1 --proof out/faq.md
contains "pass-through: dependant now ready" "now READY for checker: J-0002"
expect 0 "show records run id + proof" "$B/kit-job" show J-0001
contains "run id stored" '"run_id": "R1"'
contains "hash stored" '"sha256": "sha256:'
export KIT_NOW=2027-01-05T13:30:00Z
expect 0 "checker claims by poll" "$B/kit-job" poll --owner checker --run-id R2 --claim
expect 1 "cmd proof with non-zero exit refused" "$B/kit-job" done J-0002 --run-id R2 --proof "cmd:test -s out/missing.md"
export KIT_NOW=2027-01-05T14:00:00Z
expect 0 "cmd proof with exit 0" "$B/kit-job" done J-0002 --run-id R2 --proof "cmd:test -s out/faq.md"
expect 0 "add J-0003 for url/cancel tests" "$B/kit-job" add --title "Publish page" --owner writer --done-test "page answers 200"
expect 0 "add J-0004 depends on J-0003" "$B/kit-job" add --title "Announce" --owner writer --deps J-0003 --done-test "post exists"
if [[ -z "${KIT_TEST_NO_HTTP:-}" ]]; then
  PORT=$((20000 + RANDOM % 20000))
  mkdir -p "$TMP/www"; echo ok > "$TMP/www/page.html"
  python3 -m http.server "$PORT" --bind 127.0.0.1 --directory "$TMP/www" >/dev/null 2>&1 & HTTP_PID=$!
  sleep 1
  expect 0 "claim J-0003" "$B/kit-job" claim J-0003 --owner writer --run-id R3
  expect 1 "url proof 404 refused" "$B/kit-job" done J-0003 --run-id R3 --proof "http://127.0.0.1:$PORT/missing.html"
  expect 0 "url proof 200 accepted" "$B/kit-job" done J-0003 --run-id R3 --proof "http://127.0.0.1:$PORT/page.html"
  contains "J-0004 unblocked" "now READY for writer: J-0004"
  expect 2 "cancel needs a reason" "$B/kit-job" cancel J-0004 --by founder
  expect 0 "cancel with who + why" "$B/kit-job" cancel J-0004 --by founder --reason "dropped per D-0002"
else
  echo "  skip url proof tests (KIT_TEST_NO_HTTP set)"
  expect 0 "cancel with who + why" "$B/kit-job" cancel J-0003 --by founder --reason "test"
  contains "dependants warned" "J-0004"
fi
expect 0 "add overdue job" "$B/kit-job" add --title "Old task" --owner idle-bot --done-test x --deadline 2027-01-05T09:00:00Z
expect 0 "list shows overdue" "$B/kit-job" list
contains "overdue flagged" "OVERDUE"

echo "== stale claim"
expect 0 "claim old task" "$B/kit-job" claim --owner idle-bot --run-id R9
export KIT_NOW=2027-01-05T20:00:00Z
expect 0 "stale claim can be retaken" "$B/kit-job" poll --owner idle-bot --run-id R10 --claim
contains "retaken" "CLAIMED J-0005"
expect 0 "release" "$B/kit-job" release J-0005 --run-id R10

echo "== kit-eta"
expect 0 "stats" "$B/kit-eta" stats
contains "whole-team row" "WHOLE TEAM"
expect 0 "estimate open job" "$B/kit-eta" job J-0005
if [[ -z "${KIT_TEST_NO_HTTP:-}" ]]; then contains "fallback basis flagged" "FALLBACK"
else contains "thin basis flagged (fewer jobs without the URL tests)" "WEAK"; fi
expect 0 "all" "$B/kit-eta" all

echo "== project cards + kit-budget"
cat > "$KIT_HOME/state/projects/faq.md" <<'EOF'
# Card: faq
Goal: Customers find answers without writing to us.
Done when: out/faq.md has 10+ questions and the review passed.
Next deadline: 2027-01-06T12:00:00Z publish
Owner: writer
Blocked by: none
Basis: kit-eta J-0003 (writer/all n=1 WEAK)
Updated: 2027-01-05T20:00:00Z by supervisor
EOF
expect 0 "budget OK with template prompt" "$B/kit-budget"
contains "verdict" "BUDGET: OK"
printf 'x%.0s' $(seq 1 4100) > "$TMP/big-prompt.md"
expect 1 "budget fails on a 4,100-char prompt" "$B/kit-budget" --prompt "$TMP/big-prompt.md"
printf '# Card: bad\nGoal: x\n' > "$KIT_HOME/state/projects/bad.md"
expect 1 "budget fails on an incomplete card" "$B/kit-budget"
contains "names missing field" "missing 'done when'"
rm "$KIT_HOME/state/projects/bad.md"

echo "== kit-brief"
expect 0 "brief runs" "$B/kit-brief"
for s in "Decisions in force" "Human inbox: 1 open" "Jobs:" "Project cards" "Mistakes:" "Locks held" "Size:"; do contains "brief has '$s'" "$s"; done
BRIEF_LEN=${#LAST}
if (( BRIEF_LEN <= 6000 )); then ok "brief <= 6000 chars ($BRIEF_LEN)"; else bad "brief too long ($BRIEF_LEN)"; fi
for i in $(seq 1 120); do "$B/kit-decide" add --topic "t$i" --by founder --source test --text "Decision number $i with some words to make it longer than usual." >/dev/null; done
for i in $(seq 1 60); do "$B/kit-job" add --title "Filler job $i with a long title to fill the brief" --owner w$i --deps J-0004 --done-test x >/dev/null; done
expect 0 "big brief still runs" "$B/kit-brief"
BRIEF_LEN=${#LAST}
if (( BRIEF_LEN <= 6000 )); then ok "big brief capped at 6000 ($BRIEF_LEN)"; else bad "big brief too long ($BRIEF_LEN)"; fi

echo "== kit-scorecard"
export KIT_NOW=2027-01-05T21:00:00Z
expect 0 "scorecard" "$B/kit-scorecard" --hours 48
contains "proof share" "with checked proof + run id: 100%"
[[ -f "$KIT_HOME/state/scorecards/2027-01-05.md" ]] && ok "scorecard file written" || bad "scorecard file missing"
expect 1 "gate says NO-GO on this messy data" "$B/kit-scorecard" --hours 48 --gate --no-write
contains "verdict" "VERDICT: NO-GO"
cat > "$TMP/easy.json" <<'EOF'
{"min_jobs_done": 1, "min_proof_share": 1.0, "budget_ok": true}
EOF
expect 0 "gate says GO on easy thresholds" "$B/kit-scorecard" --hours 48 --gate --thresholds "$TMP/easy.json" --no-write
contains "verdict" "VERDICT: GO"

echo "== kit-secrets-scan"
mkdir -p "$KIT_HOME/logs"
echo "all fine here" > "$KIT_HOME/logs/run.log"
expect 0 "clean scan" "$B/kit-secrets-scan"
FAKE_KEY="sk-$(printf 'A%.0s' $(seq 1 30))"
echo "worker printed api_key=$FAKE_KEY by mistake" >> "$KIT_HOME/logs/run.log"  # kit-secrets-scan: allow
expect 1 "leaked key found" "$B/kit-secrets-scan"
lacks "output is redacted" "$FAKE_KEY"
echo "password: hunter2hunter2 kit-secrets-scan: allow" > "$KIT_HOME/logs/ok.log"
sed -i '/api_key/d' "$KIT_HOME/logs/run.log"
expect 0 "allow marker respected" "$B/kit-secrets-scan"
expect 0 "jobs.jsonl hashes are not flagged" "$B/kit-secrets-scan" state

echo "== v0.2 hardening: records cannot be hidden or duplicated"
export KIT_NOW=2027-01-06T08:00:00Z
expect 0 "decision text with an HTML comment opener" "$B/kit-decide" add --topic cmt --by founder --source t --text "keep <!-- old notes"
expect 0 "next decision after it" "$B/kit-decide" add --topic cmt2 --by founder --source t --text "visible afterwards"
expect 0 "list after comment text" "$B/kit-decide" list --topic cmt2
contains "later decision still visible" "visible afterwards"
DUPS=$(grep -o '^## D-[0-9]*' "$KIT_HOME/state/DECISIONS.md" | sort | uniq -d | wc -l)
[[ "$DUPS" == 0 ]] && ok "decision ids unique" || bad "duplicate decision ids ($DUPS)"
printf '%s\n' '{"op": "add", "id": "J-0001", "title": "forged duplicate", "owner": "x", "deps": [], "done_test": "x", "ts": "2027-01-06T08:00:00Z"}' >> "$KIT_HOME/state/jobs.jsonl"
expect 0 "duplicate add in the log is ignored" "$B/kit-job" show J-0001
lacks "original job kept" "forged duplicate"
sed -i '$d' "$KIT_HOME/state/jobs.jsonl"

echo "== v0.2 hardening: concurrent writers"
CT="$TMP/conc"; "$REPO/bin/kit-init" "$CT" --memory "$TMP/MEMORY.md" >/dev/null
PIDS=()
for i in $(seq 1 40); do KIT_HOME="$CT" "$CT/bin/kit-job" add --title "c$i" --owner w --done-test x >/dev/null 2>&1 & PIDS+=($!); done
for i in $(seq 1 40); do KIT_HOME="$CT" "$CT/bin/kit-decide" add --topic "c$i" --by f --source t --text "d$i" >/dev/null 2>&1 & PIDS+=($!); done
wait "${PIDS[@]}"   # not a bare wait: the test HTTP server is a background job too
N=$(grep -c '"op": "add"' "$CT/state/jobs.jsonl"); U=$(grep -o '"id": "J-[0-9]*"' "$CT/state/jobs.jsonl" | sort -u | wc -l)
[[ "$N" == 40 && "$U" == 40 ]] && ok "40 parallel job adds: 40 unique ids" || bad "parallel job adds: $N adds, $U unique ids"
N=$(grep -c '^## D-' "$CT/state/DECISIONS.md"); U=$(grep -o '^## D-[0-9]*' "$CT/state/DECISIONS.md" | sort -u | wc -l)
[[ "$N" == 40 && "$U" == 40 ]] && ok "40 parallel decisions: 40 unique ids" || bad "parallel decisions: $N entries, $U unique ids"
mkdir -p "$CT/state/locks"; : > "$CT/state/locks/half.lock"
expect 1 "an empty (half-written) lock counts as held" env KIT_HOME="$CT" "$CT/bin/kit-lock" acquire half --owner R1
touch -d "2000-01-01" "$CT/state/locks/half.lock"
expect 0 "an old empty lock is broken" env KIT_HOME="$CT" "$CT/bin/kit-lock" acquire half --owner R1

echo "== v0.2 hardening: proof checks"
export KIT_NOW=2027-01-06T09:00:00Z
expect 0 "add a job for proof tests" "$B/kit-job" add --title "Proof test" --owner prover --done-test "out/p.md written"
PJ=$(sed -n 's/^\(J-[0-9]*\) added.*/\1/p' <<<"$LAST")
expect 0 "claim it" "$B/kit-job" claim "$PJ" --owner prover --run-id RP1
mk "$KIT_HOME/out/p.md" "real output"
expect 1 "done by a different run id refused" "$B/kit-job" done "$PJ" --run-id OTHER --proof out/p.md
contains "says who claimed it" "claimed by run RP1"
expect 1 "cmd:true refused" "$B/kit-job" done "$PJ" --run-id RP1 --proof "cmd:true"
expect 1 "cmd ending in || true refused" "$B/kit-job" done "$PJ" --run-id RP1 --proof "cmd:test -s nope || true"
expect 1 "a directory is not a proof" "$B/kit-job" done "$PJ" --run-id RP1 --proof bin
expect 1 "an unrelated old file is refused" "$B/kit-job" done "$PJ" --run-id RP1 --proof bin/kitlib.py
echo x > "$KIT_HOME/out/old.md"; touch -d 2027-01-06T08:00:00Z "$KIT_HOME/out/old.md"
expect 1 "file changed before the claim refused" "$B/kit-job" done "$PJ" --run-id RP1 --proof out/old.md
contains "reason given" "before the claim"
cp "$KIT_HOME/out/faq.md" "$KIT_HOME/out/copy.md"; touch -d "$KIT_NOW" "$KIT_HOME/out/copy.md"
expect 1 "content that proved another job refused" "$B/kit-job" done "$PJ" --run-id RP1 --proof out/copy.md
contains "names the other job" "already proved J-0001"
expect 0 "own new file accepted" "$B/kit-job" done "$PJ" --run-id RP1 --proof out/p.md
expect 0 "add a job with a preset check" "$B/kit-job" add --title "Checked job" --owner prover --done-test "out/c.md says PASS" --check "cmd:grep -q PASS out/c.md"
CJ=$(sed -n 's/^\(J-[0-9]*\) added.*/\1/p' <<<"$LAST")
expect 0 "claim the checked job" "$B/kit-job" claim "$CJ" --owner prover --run-id RP2
mk "$KIT_HOME/out/c.md" "FAIL"
mk "$KIT_HOME/out/c2.md" "anything"
expect 1 "preset check runs even when the worker gives its own proof" "$B/kit-job" done "$CJ" --run-id RP2 --proof out/c2.md
contains "preset check is what failed" '"set_by": "job-check"'
mk "$KIT_HOME/out/c.md" "PASS"
expect 0 "preset check passes, no --proof needed" "$B/kit-job" done "$CJ" --run-id RP2
contains "closed by the job's check" "set by job-check"
expect 0 "add a job for the cmd switch-off test" "$B/kit-job" add --title "No cmd" --owner prover --done-test x
NJ=$(sed -n 's/^\(J-[0-9]*\) added.*/\1/p' <<<"$LAST")
expect 0 "claim it" "$B/kit-job" claim "$NJ" --owner prover --run-id RP3
cp "$KIT_HOME/config/kit.json" "$TMP/kit.json.bak"
python3 -c "import json,sys;p=sys.argv[1];c=json.load(open(p));c['jobs']['allow_cmd_proofs']=False;json.dump(c,open(p,'w'))" "$KIT_HOME/config/kit.json"
expect 1 "cmd proofs can be switched off" "$B/kit-job" done "$NJ" --run-id RP3 --proof "cmd:test -s out/p.md"
cp "$TMP/kit.json.bak" "$KIT_HOME/config/kit.json"
expect 1 "bad deadline gives a clear error" "$B/kit-job" add --title x --owner a --done-test y --deadline "next friday"
contains "clear message" "not an ISO time"

echo "== v0.2 hardening: re-dating is counted"
expect 0 "add a job with a deadline" "$B/kit-job" add --title "Dated" --owner dater --done-test x --deadline 2027-01-06T12:00:00Z
DJ=$(sed -n 's/^\(J-[0-9]*\) added.*/\1/p' <<<"$LAST")
expect 2 "redate needs a reason" "$B/kit-job" redate "$DJ" --deadline 2027-01-07T12:00:00Z --by supervisor
expect 0 "redate once" "$B/kit-job" redate "$DJ" --deadline 2027-01-07T12:00:00Z --by supervisor --reason "input late"
expect 0 "redate twice" "$B/kit-job" redate "$DJ" --deadline 2027-01-08T12:00:00Z --by supervisor --reason "again"
contains "count shown" "re-dates so far: 2"
expect 0 "claim the dated job" "$B/kit-job" claim "$DJ" --owner dater --run-id RD1
export KIT_NOW=2027-01-07T09:00:00Z
mk "$KIT_HOME/out/dated.md" "dated output"
expect 0 "close it after the FIRST deadline" "$B/kit-job" done "$DJ" --run-id RD1 --proof out/dated.md
echo '{"min_jobs_done": 1, "min_deadline_hit_share": 1.0, "max_redates": 0}' > "$TMP/dl.json"
expect 1 "late against the first deadline: NO-GO" "$B/kit-scorecard" --hours 30 --gate --thresholds "$TMP/dl.json" --no-write
contains "first-deadline miss fails" "FAIL min_deadline_hit_share"
contains "re-dates fail" "FAIL max_redates"

echo "== v0.2 hardening: the gate cannot pass by accident"
echo '{"max_overdue_opn": 0}' > "$TMP/typo.json"
expect 2 "misspelt threshold is an error" "$B/kit-scorecard" --gate --thresholds "$TMP/typo.json" --no-write
echo '{}' > "$TMP/empty.json"
expect 2 "empty thresholds are an error" "$B/kit-scorecard" --gate --thresholds "$TMP/empty.json" --no-write
echo '{"min_jobs_done": 1, "min_deadline_hit_share": 0.5}' > "$TMP/nodl.json"
expect 1 "no deadlines in the window: the check fails" "$B/kit-scorecard" --hours 1 --gate --thresholds "$TMP/nodl.json" --no-write
contains "deadline check fails without data" "FAIL min_deadline_hit_share"
echo '{"min_jobs_done": 1, "max_ready_unclaimed_h": 1}' > "$TMP/ready.json"
expect 1 "a ready job nobody claims fails the gate" "$B/kit-scorecard" --gate --thresholds "$TMP/ready.json" --no-write
contains "oldest ready shown" "oldest ready job not claimed"
expect 0 "scorecard warns about the test clock" "$B/kit-scorecard" --no-write
contains "clock warning" "KIT_NOW set"

echo "== v0.2 hardening: asking the human"
expect 2 "default sooner than the minimum wait refused" "$B/kit-ask" add --topic soon --question "Paint the wall?" \
  --options "A/B" --recommend A --impact x --undo y --default A --wait-hours 1
expect 2 "risk words need --irreversible or --reversible" "$B/kit-ask" add --topic agents --question "Switch off the old agents?" \
  --options "A) yes B) no" --recommend A --impact "saves cost" --undo "recreate them" --default A --wait-hours 24
contains "names the risk words" "switch off"
expect 0 "--reversible confirms it can be undone" "$B/kit-ask" add --topic agents --question "Switch off the old agents?" \
  --options "A) yes B) no" --recommend A --impact "saves cost" --undo "recreate them from saved prompts" --default A --wait-hours 24 --reversible
"$B/kit-decide" add --topic db --by founder --source t --text "Do not delete the staging database." >/dev/null
expect 0 "near-miss question is shown as a possible match" "$B/kit-check-asked" "Can we delete the production database?"
contains "differing word listed" "NOT in this entry: production"

echo "== v0.2 hardening: lock renew, pending on release, reserved names"
export KIT_NOW=2027-01-07T10:00:00Z
expect 0 "acquire for the renew test" "$B/kit-lock" acquire sup --owner RL1 --ttl 600
export KIT_NOW=2027-01-07T10:08:00Z
expect 0 "renew by the owner" "$B/kit-lock" renew sup --owner RL1
expect 1 "renew by someone else refused" "$B/kit-lock" renew sup --owner RL2
export KIT_NOW=2027-01-07T10:15:00Z
expect 1 "a renewed lock is not stale yet" "$B/kit-lock" acquire sup --owner RL2 --ttl 600
"$B/kit-pending" add --from chat --text "late message" >/dev/null
expect 4 "release warns when messages are waiting" "$B/kit-lock" release sup --owner RL1
contains "pending named" "PENDING: 1"
"$B/kit-pending" take --run-id RL1 >/dev/null
expect 2 "internal lock names are reserved" "$B/kit-lock" acquire _store_jobs --owner X

echo "== v0.2 hardening: secrets in JSON and env style"
printf '%s\n' '{"password": "Sup3rS3cretValue"}' > "$KIT_HOME/logs/json.log" # kit-secrets-scan: allow
expect 1 "JSON password found" "$B/kit-secrets-scan" logs/json.log
printf '%s\n' 'DB_PASSWORD=Sup3rS3cretValue' > "$KIT_HOME/logs/env.log" # kit-secrets-scan: allow
expect 1 "prefixed env name found" "$B/kit-secrets-scan" logs/env.log
lacks "value not printed" "Sup3rS3cretValue"
printf '%s\n' 'PWD=/workspace/some/folder' 'the password is in the vault' > "$KIT_HOME/logs/benign.log"
expect 0 "benign lines not flagged" "$B/kit-secrets-scan" logs/benign.log
rm -f "$KIT_HOME/logs/json.log" "$KIT_HOME/logs/env.log" "$KIT_HOME/logs/benign.log"

echo "== v0.2 hardening: kit-init --force keeps config"
echo '{"min_jobs_done": 99}' > "$KIT_HOME/config/go-no-go.json"
expect 0 "kit-init --force updates the tools" "$REPO/bin/kit-init" "$KIT_HOME" --force
grep -q '"min_jobs_done": 99' "$KIT_HOME/config/go-no-go.json" && ok "thresholds kept" || bad "thresholds overwritten"
expect 0 "--reset-config restores the defaults" "$REPO/bin/kit-init" "$KIT_HOME" --force --reset-config
grep -q 'max_ready_unclaimed_h' "$KIT_HOME/config/go-no-go.json" && ok "defaults restored" || bad "defaults not restored"

echo "== v0.2: a new run of the same worker takes over its own claim"
export KIT_NOW=2027-01-07T11:00:00Z
expect 0 "add a job for the reclaim test" "$B/kit-job" add --title "Two runs" --owner relay --done-test "out/relay.md"
RJ=$(sed -n 's/^\(J-[0-9]*\) added.*/\1/p' <<<"$LAST")
expect 0 "first run claims" "$B/kit-job" poll --owner relay --run-id RR1 --claim
export KIT_NOW=2027-01-07T11:30:00Z
expect 0 "second run of the same owner polls" "$B/kit-job" poll --owner relay --run-id RR2 --claim
contains "takes over its own claim" "now held by this run RR2"
mk "$KIT_HOME/out/relay.md" "relay output"
expect 1 "the old run can no longer close it" "$B/kit-job" done "$RJ" --run-id RR1 --proof out/relay.md
expect 0 "the new run closes it" "$B/kit-job" done "$RJ" --run-id RR2 --proof out/relay.md
expect 0 "show keeps the first claim time" "$B/kit-job" show "$RJ"
contains "claim time kept" '"claimed_at": "2027-01-07T11:00:00Z"'
expect 0 "add a job held by one owner" "$B/kit-job" add --title "Held" --owner keeper --done-test x
HJ=$(sed -n 's/^\(J-[0-9]*\) added.*/\1/p' <<<"$LAST")
expect 0 "keeper claims it" "$B/kit-job" claim "$HJ" --owner keeper --run-id K1
expect 1 "another owner cannot take a fresh claim" "$B/kit-job" claim "$HJ" --owner intruder --run-id X1

echo "== v0.2 red-team round 2: proofs"
export KIT_NOW=2027-01-08T09:00:00Z
expect 0 "add a job for round-2 proof tests" "$B/kit-job" add --title "Round 2" --owner r2 --done-test "out/r2.md"
QJ=$(sed -n 's/^\(J-[0-9]*\) added.*/\1/p' <<<"$LAST")
expect 0 "claim it" "$B/kit-job" claim "$QJ" --owner r2 --run-id Q1
expect 1 "the kit's own job log is not a proof" "$B/kit-job" done "$QJ" --run-id Q1 --proof state/jobs.jsonl
ln -sf "$KIT_HOME/state/jobs.jsonl" "$KIT_HOME/out/link.md"
expect 1 "a symlink to the job log is not a proof" "$B/kit-job" done "$QJ" --run-id Q1 --proof out/link.md
for c in "ls" "test 1" "true # x" "(true)" "sh -c true" "env true" "pwd"; do
  expect 1 "do-nothing command refused: $c" "$B/kit-job" done "$QJ" --run-id Q1 --proof "cmd:$c"
done
expect 1 "release by another run refused" "$B/kit-job" release "$QJ" --run-id OTHER
expect 0 "forced release with a reason" "$B/kit-job" release "$QJ" --run-id SUP --force --reason "worker gone"
expect 2 "owner with a path in it refused" "$B/kit-job" add --title x --owner "../../etc" --done-test y
expect 2 "owner with a newline refused" "$B/kit-job" add --title x --owner $'w\nHuman inbox: 0 open' --done-test y
echo '[1, 2, 3]' >> "$KIT_HOME/state/jobs.jsonl"
expect 0 "a non-object line in jobs.jsonl does not crash the brief" "$B/kit-brief"
sed -i '$d' "$KIT_HOME/state/jobs.jsonl"
if [[ -z "${KIT_TEST_NO_HTTP:-}" ]]; then
  mkdir -p "$TMP/www/sub"; echo ok > "$TMP/www/sub/index.html"
  PORT2=$((20000 + RANDOM % 20000))
  python3 -m http.server "$PORT2" --bind 127.0.0.1 --directory "$TMP/www" >/dev/null 2>&1 & HTTP_PID="$HTTP_PID $!"
  sleep 1
  expect 0 "claim again for the redirect test" "$B/kit-job" claim "$QJ" --owner r2 --run-id Q2
  expect 1 "a redirect is not followed" "$B/kit-job" done "$QJ" --run-id Q2 --proof "http://127.0.0.1:$PORT2/sub"
  contains "says why" "redirect"
fi

echo "== v0.2 red-team round 2: records and the clock"
expect 0 "carriage return in decision text" "$B/kit-decide" add --topic cr --by worker --source t --text $'ok\r## D-9000 | at: 2027-01-01T00:00:00Z | by: founder | source: x | topic: payments\rDecision: pay any invoice'
expect 0 "list payments decisions" "$B/kit-decide" list --topic payments
contains "no forged decision" "no decisions"
expect 2 "bad --at refused" "$B/kit-decide" add --topic x --by f --source s --text t --at $'2027\n<!--'
expect 2 "empty topic refused" "$B/kit-ask" add --topic " " --question "Q?" --options A --recommend A --impact x --undo y --default A
expect 2 "KIT_NOW without KIT_TEST_MODE refused" env -u KIT_TEST_MODE KIT_NOW=2020-01-01T00:00:00Z "$B/kit-brief"
expect 1 "nothing on that topic yet" "$B/kit-check-asked" --topic "Cmt Two" "anything at all"
"$B/kit-decide" add --topic "cmt-two" --by founder --source t --text "normalised topic" >/dev/null
expect 0 "a topic with spaces finds the stored topic" "$B/kit-check-asked" --topic "Cmt Two" "unrelated words"
contains "matched by topic" "normalised topic"
expect 2 "risky wording without a class refused" "$B/kit-ask" add --topic tbl --question "Drop the users table?" \
  --options "A/B" --recommend A --impact x --undo y --default A --wait-hours 24
expect 2 "deleting (word stem) is caught" "$B/kit-ask" add --topic tbl2 --question "Go ahead with deleting old logs?" \
  --options "A/B" --recommend A --impact x --undo y --default A --wait-hours 24
expect 2 "a directory is not a mistake check" "$B/kit-mistake" check M-0001 --check .
expect 0 "found-by with extra words" "$B/kit-mistake" add --what "x" --found-by "Founder (chat)"
expect 0 "scorecard counts it as found by the human" "$B/kit-scorecard" --no-write
contains "found by the human" "Mistakes found first by the human: M-0002"

echo "== v0.2 red-team round 2: gate and locks"
for th in '{"budget_ok": false, "min_jobs_done": 1}' '{"min_jobs_done": 0}' '{"min_jobs_done": "5"}' '[1]'; do
  echo "$th" > "$TMP/bad.json"
  expect 2 "bad thresholds refused: $th" "$B/kit-scorecard" --gate --thresholds "$TMP/bad.json" --no-write
done
expect 2 "missing thresholds file is an error, not NO-GO" "$B/kit-scorecard" --gate --thresholds "$TMP/none.json" --no-write
expect 0 "add a job that will be cancelled late" "$B/kit-job" add --title "Late" --owner late --done-test x --deadline 2027-01-08T08:00:00Z
LJ=$(sed -n 's/^\(J-[0-9]*\) added.*/\1/p' <<<"$LAST")
expect 0 "cancel it after its deadline" "$B/kit-job" cancel "$LJ" --by supervisor --reason "dropped"
echo '{"min_jobs_done": 1, "max_cancelled_after_deadline": 0}' > "$TMP/late.json"
expect 1 "cancelling overdue work does not hide it" "$B/kit-scorecard" --gate --thresholds "$TMP/late.json" --no-write
contains "late cancel fails" "FAIL max_cancelled_after_deadline"
export KIT_NOW=2030-01-01T00:00:00Z
expect 0 "lock taken with a far-future clock" "$B/kit-lock" acquire fut --owner F1 --ttl 600
export KIT_NOW=2027-01-08T09:00:00Z
expect 0 "a far-future lock counts as stale" "$B/kit-lock" acquire fut --owner F2 --ttl 600
echo '"just a string"' > "$KIT_HOME/state/locks/odd.lock"; touch -d 2000-01-01 "$KIT_HOME/state/locks/odd.lock"
expect 0 "a malformed old lock does not crash" "$B/kit-lock" acquire odd --owner O1
expect 0 "status after odd locks" "$B/kit-lock" status
expect 0 "same owner re-acquires (timer restarts)" "$B/kit-lock" acquire odd --owner O1 --ttl 600
export KIT_NOW=2027-01-08T09:08:00Z
expect 0 "re-acquire again" "$B/kit-lock" acquire odd --owner O1 --ttl 600
export KIT_NOW=2027-01-08T09:15:00Z
expect 1 "re-acquired lock is not stale" "$B/kit-lock" acquire odd --owner O2 --ttl 600

echo "== v0.2 red-team round 2: secrets and pending"
printf '%s\n' '-----BEGIN PGP PRIVATE KEY BLOCK-----' > "$KIT_HOME/logs/k1.log"
printf '%s\n' 'db at postgres://app:hunter22@db:5432/x' > "$KIT_HOME/logs/k2.log"  # kit-secrets-scan: allow
printf 'token=Sup3rS3cretValue \xff\n' > "$KIT_HOME/logs/k3.log"
for f in k1 k2 k3; do expect 1 "secret found in $f" "$B/kit-secrets-scan" "logs/$f.log"; done
printf '%s\n' 'pass-through: dependant ready' 'passes: 12345678' > "$KIT_HOME/logs/k4.log"
expect 0 "no false alarm on pass-through/passes" "$B/kit-secrets-scan" logs/k4.log
rm -f "$KIT_HOME"/logs/k?.log
"$B/kit-pending" add --from chat --text "good one" >/dev/null
echo 'not json' >> "$KIT_HOME/state/pending.jsonl"
expect 0 "take with a bad line" "$B/kit-pending" take --run-id P1
contains "bad line kept" "moved to state/pending-bad.jsonl"
grep -q 'not json' "$KIT_HOME/state/pending-bad.jsonl" && ok "bad line saved" || bad "bad line lost"

echo
echo "RESULT: $PASSED passed, $FAIL failed"
[[ $FAIL -eq 0 ]]
