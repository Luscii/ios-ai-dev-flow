---
name: writing-spec
description: Write an approved feature plan as a spec note in the vault's specs/. Use right after the developer approves a plan in the chat, or for "write the spec", "spec this out". Never before the plan is approved.
---

# Writing a Spec

A feature's spec comes after its grilling (the `grilling` skill, or without it, asking the developer about each open decision one question at a time) and the plan the developer approved in the chat, and before its tickets (AGENTS.md). Start only once the plan is approved. Record what the grilling and the plan settled, and no decision they didn't make: what's still open goes under Further Notes as an open question.

When `.dev/skills/writing-spec.md` exists, read it too: the project's own additions to this skill, such as a section its specs always carry.

## Where it goes

- **Product folder**: the vault folder `./Scripts/dev config vault` prints. Its last component is `<folder>` below, and `./Scripts/dev config name` is `<name>`, the project's name.
- **Spec note**: `specs/YYYY-MM-DD-HHMM-<feature-slug>-spec.md`, stamped with the current local time.
- **Hub note**: the folder's `YYYY-MM-DD-HHMM-<folder>.md`. Add `- [[<spec-note-name>]] — <one-line summary>` under "Key documents".

## Format

```markdown
---
date: YYYY-MM-DD HH:MM
tags: [<folder>, spec]
type: reference
status: ready-for-agent
source-project: <folder>
---

# <Feature> — spec for <version>

Part of [[<hub note>|<name>]]. Tasks live in [[<folder>-tasks]]; roadmap items in [[<roadmap note>]].

## Problem Statement
## Solution
## User Stories
## Implementation Decisions
## Testing Decisions
## Out of Scope
## Further Notes
```

The links name the hub and roadmap notes without their `.md`. The roadmap note is the folder's `YYYY-MM-DD-HHMM-product-roadmap.md`; without one, leave the roadmap's part of the sentence out.

- **Problem Statement**: the problem in the user's words, from their side of the app.
- **Solution**: what gets built, as the user will experience it.
- **User Stories**: a numbered list of "As a \<user\>, I want \<capability\>, so that \<benefit\>.", covering the whole feature, edge cases and empty states included.
- **Implementation Decisions**: every decision the grilling and the plan settled, naming modules and types, not file paths or line numbers. Decisions are recorded here, with no separate ADRs:
  - the Kits or modules touched;
  - model and schema changes, which are the approved design and final once merged;
  - the development flag and the entry points it gates;
  - interfaces;
  - trade-offs, and each rejected alternative with why it was rejected;
  - each choice that departs from the project's vision (its AGENTS.md's Vision, or `Docs/vision.md` when it has one), such as, in an Apple app, a custom control, a third-party library or a pattern no Apple app uses, with the reason it outweighs the long-term cost.
- **Testing Decisions**: which behaviors get tested and at what level, the flag's gate tests included.
- **Out of Scope**: what was explicitly left out.
- **Further Notes**: open questions and follow-ups.

## After writing

Give the developer the note's path and a one-line summary, then go on to the `writing-tickets` skill.
