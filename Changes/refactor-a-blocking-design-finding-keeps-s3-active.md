Kind: minor

- A Critical or High design finding keeps S3 active, as a code finding keeps S7, where it sent the task back to S2 by itself. `flow.sh` names the session's return, `task.sh back S2 --reason <why>`, as it does for a Medium one, and once the developer rejects each finding that needs a revision, S3 completes on that review, with no return and no new review.
- S2 completes only on a design recorded since it last became active, by `task.sh stage S2 completed` as by `flow.sh`. A return to S2 for a code finding that changes the design could complete on the design S3 had already accepted.
- A review's questions block S3, never S2.
- The architecture review after a return to S2 is told why: the return's reason, and each open code finding whose fix changes the design.
- Past the rounds the developer allows, the design's stop names another round and their decision on each finding, at S3 or at S2 after a return, where it named only another round.
- Migration: none. A task the bump finds at S2 after a review sent its design back records the design again, `task.sh design <file>`, before S2 completes, even when the developer rejected each finding, and the next review checks it. One it finds at S3 after S2 completed that way has its design reviewed again.
