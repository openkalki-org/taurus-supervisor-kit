# MISTAKES: what went wrong, and how often

Log with `bin/kit-mistake add`. When it happens again, `bin/kit-mistake seen`.
**Rule: the second time (seen >= 2) it must become a script check** (a gate in
bin/ or a test), linked with `bin/kit-mistake check`. Not another sentence in
the prompt. `found-by` records who noticed first: if the human keeps finding
problems before the supervisor, that is itself a signal.

<!-- entries below this line -->
