Kind: patch
- The checklist's "earlier results invalidated" counts only the results a return really invalidated. A stage the return found active or blocked doesn't count unless it holds a review, and neither does the PR stage's result for the candidate it shows again, so `publish.sh` updating the same candidate during the developer's review shows nothing. The stages' history keeps every entry.
- Migration: none.
