Kind: patch

- `writing-tickets`: a ticket triaged into `ready-for-agent` links the spec of the area its fix changes, in `spec:` and `Spec:` as its step 2 writes them. When no spec covers that area, it has neither line. The start's usage in the AGENTS.md block reads `--ticket <note's path> [--context <spec's path>]`, and the process doc passes the ticket's spec as context when the ticket links one.
- Migration: none.

## History

- **2026-11-08**: a ticket triaged into `ready-for-agent` links the spec of the area its fix changes, or none when no spec covers it, at the developer's triage ("Ready, before 3.2.0"). A run review's finding has no spec, and one triage had left the agent to pick a spec from the links of earlier tickets.
