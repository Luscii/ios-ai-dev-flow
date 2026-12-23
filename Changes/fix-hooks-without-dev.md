Kind: patch

- With `install.hooks`, the chain hooks run the flow's hook from the main checkout. A worktree without `.dev/`, such as one Claude Code made in a private layer, refused every commit and push with "No such file or directory".
- Migration: run `./Scripts/dev install` in the main checkout, which writes the chain hooks again.
