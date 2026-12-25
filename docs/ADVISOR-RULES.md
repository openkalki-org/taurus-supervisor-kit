# Rules for advisers

For anyone who steers a supervisor agent from outside: the human who owns
it, a consultant, or another agent acting as an adviser. In the case behind
this kit, the adviser (an outside adviser agent) made several of the
problems worse. These rules come from those mistakes.

## 1. One instruction list, one version at a time

Keep every standing instruction for the supervisor in **one** numbered,
dated list. Each change gets a new version number and a one-line reason.
Before sending a new instruction, read the whole list and check it does not
clash with an older item. If it replaces one, say which.

Why: instructions given across many chat messages pile up and contradict
each other. In the case, one day of advice held seven clashes that nobody
saw until the human asked for a re-read.

## 2. No rule per mistake

When the supervisor makes a mistake, do not answer with a new sentence in
its prompt. Log it (`kit-mistake add`). If it happens again, the fix is a
**script check** that blocks it (`kit-mistake check`), or a change to a
tool. Prompt text is read every turn, competes with every other rule, and is
followed less the longer it gets.

Why: in the case, the prompt and the files loaded with it grew to tens of
thousands of characters, the same complaints came back, and the human was
the one who spotted the cause.

## 3. Freeze during a trial

If you are testing whether the supervisor works, agree the pass marks first
(`config/go-no-go.json`) and then change nothing until the trial ends. Log
problems; fix them after. A trial with six changes in a day measures the
changes, not the supervisor.

## 4. One change at a time

Outside a trial too: make one change, watch its effect on the scorecard for
at least a day, then make the next. Each change comes with how to undo it.

## 5. Read the record before you advise

Before any advice, read the records the advice is about: `kit-brief`, the
scorecard, the relevant job history, the decisions. Quote the record.

- Do not repeat the supervisor's own numbers as fact. Recount them from
  `state/`, or label them "reported by the supervisor, not checked".
- Do not accept a claim about the past, including one that credits your own
  earlier advice, without finding it in the record.
- If you cannot see the records, say so and ask for the files. Do not
  advise blind.

## 6. Do not import your own rules

A rule you think is good may clash with a rule the human has already set. Check `DECISIONS.md` first. The human's decision wins.

## 7. Watch what your instructions stop

Every "do not" has a cost. "Send no separate messages until the report"
can mean hours of silence. "No work before a given time" can freeze every
project. When you add a restriction, name what it will block and for how
long.

## 8. Decide what you recommend, and keep it

Do not swing between "replace the supervisor" and "repair it" within days.
Set a decision date, name what evidence would change your view, and wait for
it.

## 9. Own your misses in the record

When your advice caused a problem, log it in `MISTAKES.md` with `found-by`
and say in the cause field that it came from the adviser. The human needs to
know which problems came from the agent and which from the advice.
