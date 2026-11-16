Kind: patch

- `changes.sh release` lists a migration whose `- Migration:` line has no text, and whose steps are bullets nested under it, as bullets of the version's `### Migration`: each one level up, with a capital first, and what's nested under it one level up too. It wrote an empty bullet over them, which the release's author filled in by hand. Prose under such a line is the bullet's text, and a `- Migration:` with nothing after it or under it is left out, as a bare none is.
- Migration: none.

## History

- **2026-11-16**: after the 5.0.0 release wrote an empty bullet over a migration's nested steps, the developer decided that the release lists the nested bullets one level up ("Promote nested bullets (Recommended)"), over refusing such a file at the candidate, a stricter gate and one more rule.
