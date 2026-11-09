Kind: minor
- `kit-deps.sh` reads a `forbid <Kit> <Kit>` line in the Kit rules. It fails when any target of the first Kit depends on the second, whatever their layers allow, and no `exception` lifts it. A `forbid` line that names a Kit with no `Package.swift` fails. A line of a kind the rules don't have, or one missing a word, now fails and names its line number, where before it was ignored and guarded nothing.
- Migration: none. Every project's rules file uses only known kinds today.
