Kind: patch

- A new project's config has Claude Opus 5.6 review what a GPT session builds, in place of Opus 5.5.
- A new project's config no longer takes `minimal` effort for a GPT session, since no current GPT model has it. `max` stays refused, by the developer's decision.
- Migration: install doesn't change a project's `.dev/config.json`. Make the same edits under `families.gpt` there: remove `minimal` from `efforts`, and set the `reviewer`'s `model` to `claude-opus-5-6`. Without them, the project works as before.
