#!/bin/bash
# Set a project up on the framework: shims, hooks, skills, doc, templates, AGENTS.md: `dev install`, in Scripts/Tool. -h shows its options, and DEBUG=1 gives verbose output.
exec "$(dirname "$0")/dev" install "$@"
