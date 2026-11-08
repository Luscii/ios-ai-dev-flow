Kind: minor

- A checkout with no simulator of its own, nor "<name>" to copy, takes the first iPhone of the newest iOS runtime that has one by its device type, where it looked for "iPhone" in the names. On a Mac whose iPhones were all named after projects, every build, test and run stopped with "No iPhone simulator found".
  - With no iPhone simulator on the Mac, the checkout creates its own, "<name>" or "<name> <worktree folder>", as the newest iOS runtime's newest iPhone.
  - A runtime made for one device, such as a foldable's, has the general runtime's version, and comes after it: its device isn't taken for the checkout's iPhone.
- `simulators.sh ipad` prints the checkout's iPad simulator, "<name> iPad" in the main checkout and "<name> <worktree folder> iPad" in a worktree, with `--udid` for its id. It's created on first use as the newest iOS runtime's newest iPad Pro. `simulators.sh delete`, and so `clean-derived.sh`, deletes it with the worktree's phone and Watch. validate-ui says when to use it.
- Migration: none.
