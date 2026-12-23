Kind: patch

- A private layer counts a path as tracked whatever case git tracks it in. On a disk that ignores case, as macOS's does by default, a team's tracked `scripts/build.sh` is the file `Scripts/build.sh` names, and install wrote its shim over it. Install now leaves that script to the team and runs the flow's command by the bootstrap, as for any tracked script. It refuses the same way a bootstrap, git hook, skill link or merged file that git tracks in another case.
- Migration: none.
