# Examples

`demo-team.sh` runs a small fake team through one working day, with no
agents and a simulated clock:

- 3 workers: `researcher`, `writer`, `checker`
- 6 jobs: facts → outline → draft, facts → chart, (draft + chart) → check → publish
- one refused "done" (no output yet), logged as a mistake
- three jobs closed by a check the supervisor set when it added the job
  (`kit-job add --check`), not by a proof the worker chose
- one question for the founder that was already answered (blocked by the
  re-ask check) and one new question whose default applies after 4 hours
- estimates from measured durations, the brief, the scorecard with a
  go/no-go gate, the budget, and a secrets scan

Run it:

```bash
examples/demo-team.sh /tmp/demo      # keeps the team folder in /tmp/demo/team
```

The output of one run is in `demo-output.txt` (the folder path is shown as
`<demo-dir>`). It is the same every time, because the clock is set with
`KIT_NOW`. Because of that test clock, the demo drops one gate check
(`max_clock_override_records`) that a real trial must keep.
