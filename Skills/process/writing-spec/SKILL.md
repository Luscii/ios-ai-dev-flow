---
name: writing-spec
description: Turn an approved plan for a new feature into a spec note in the Obsidian vault's specs/ folder. Use right after the user approves a feature plan in the chat, or when the user says "write the spec", "save the plan as a spec", "create a spec note", "spec this out".
---

# Writing a Spec

A new feature moves from idea to code in five steps (see `Docs/development-process.md`):

1. Grill the idea with the `grilling` skill.
2. Plan it in the chat, without entering plan mode.
3. Write the spec with this skill.
4. Split the spec into tickets with `writing-tickets`.
5. Code it one ticket at a time.

Start only once the user has approved the plan. The spec records what the grilling and the plan settled. Don't add decisions they didn't make: anything still unresolved goes under Further Notes as an open question.

## Where it goes

- **Product folder**: `~/Vaults/Brain/javier/personal/product/tepuy/`
- **Spec note**: `specs/YYYY-MM-DD-HHMM-<feature-slug>-spec.md`, stamped with the current local time
- **Hub note**: `2026-05-04-1211-tepuy.md`. Add `- [[<spec-note-name>]] — <one-line summary>` under "Key documents".

## Format

```markdown
---
date: YYYY-MM-DD HH:MM
tags: [tepuy, spec]
type: reference
status: ready-for-agent
source-project: tepuy
---

# <Feature> — spec for <version>

Part of [[2026-05-04-1211-tepuy|Tepuy]]. Tasks live in [[tepuy-tasks]]; roadmap items in [[2026-05-05-0741-product-roadmap]].

## Problem Statement
## Solution
## User Stories
## Implementation Decisions
## Testing Decisions
## Out of Scope
## Further Notes
```

- **Problem Statement**: the problem in the user's words, from their side of the app.
- **Solution**: what gets built, as the user will experience it.
- **User Stories**: a numbered list of "As a \<user\>, I want \<capability\>, so that \<benefit\>." Cover the whole feature, including edge cases and empty states.
- **Implementation Decisions**: every decision the grilling and plan settled. Include:
  - the Kits touched
  - model and schema changes, which are the approved design and final once merged
  - the development flag and the entry points it gates
  - interfaces
  - trade-offs, and rejected alternatives with the reason each was rejected
  - every choice that differs from Apple's (a custom control, a third-party library, a pattern no Apple app uses), with the reason it outweighs the long-term cost (`Docs/vision.md`)

  This section is where decisions are recorded; there are no separate ADRs. Name modules and types, not file paths or line numbers.
- **Testing Decisions**: which behaviors get tested and at what level, including the flag's gate tests.
- **Out of Scope**: what was explicitly left out.
- **Further Notes**: open questions and follow-ups.

## After writing

Give the user the note's path and a one-line summary, then move on to `writing-tickets`. That skill proposes the ticket breakdown for the user's approval before writing any ticket.
