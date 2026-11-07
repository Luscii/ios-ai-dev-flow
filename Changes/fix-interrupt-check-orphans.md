Kind: patch

- Interrupting a run during a check stops everything the check started, including a process it forks while the interruption is under way. Each check leads a process group of its own, as a reviewer run already does, and an interruption stops the whole group, as the old scripts' traps did.
  - It used to signal only the processes `ps` had listed. One forked after the listing, such as a build's next compiler, outlived the runner, and the flow suite's interrupt case failed on a loaded Mac.
  - On Ctrl-C, a check now gets the tool's TERM. Before, the terminal's SIGINT reached it as well.
