Kind: patch

- The generic skills, the AGENTS.md block and the other templates name every flow command by the bootstrap, `./Scripts/dev <command>`, or `dev <command>` where they left the path out, as `dev task back S4`. That's the flow's command in every layout. In a private layer whose team tracks a script of a command's name, such as `Scripts/test.sh`, a skill named the shim, which there was the team's script: an agent following `run-tests` or `opening-pr` ran it with the flow's options. The shims stay, for whoever types them.
- The block's commands table names each command `./Scripts/dev <command>`, with its summary, in every layout, and install no longer rewrites a left shim's name only inside the block. The block's PR-ready rule names `dev publish`, with `pr.draft` or without.
- The template config's example steps, the checks, `idle` and `after-merge`, are `./Scripts/dev <command>`. A project's own config keeps what it gives, and the block quotes its checks as given.
- `test-skills.sh` fails on a skill or template line that names a flow command by its shim.
- Migration: none.
