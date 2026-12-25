# DECISIONS: the one record of what was decided

Append-only. Never edit or delete an entry. A newer entry on the same topic
wins and names the one it replaces. Write with `bin/kit-decide add` (or
`bin/kit-ask answer`), read with `bin/kit-decide list`.

Each entry: `## D-NNNN | at: <UTC time> | by: <who decided> | source: <where it was said> | topic: <key>`
then a `Decision:` line. Decisions are stored the moment they are made, not at
the end of a run.

<!-- entries below this line -->
