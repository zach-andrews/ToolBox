---
name: handoff
description: Write a concise handoff note into the current project repository so a future session can resume without the chat history. Use when the user says "handoff", "wrap up", "save context", "write this down", or at the end of a significant piece of work.
---

# Handoff

Sessions forget, files remember. Capture the state of the work in the project's repository, where the next session (or a person) will find it.

## Where

1. Find the project root with `git rev-parse --show-toplevel`. If you aren't in a git repository, ask the user where the note should go. Don't write it into `~/.claude` or any global location.
2. If the repo already has a place for notes like this (for example `docs/handoffs/`, `docs/decisions/`, `NOTES.md`), use it and follow its format.
3. Otherwise create `docs/handoffs/YYYY-MM-DD-<short-slug>.md`, using today's date.

## Content

Keep it short and factual. Use this template and leave out sections that don't apply:

```markdown
# <Topic> — <YYYY-MM-DD>

## Goal
What we are trying to achieve and why.

## Current state
What is done, what is in progress, which branch.

## Decisions
- <Decision> — <reason> (who decided: user/agent)

## Verified
- <Fact> — <evidence: command, test, file:line>

## Assumptions / unverified
- <Claim not yet checked>

## Open questions
- <Question for the user>

## Next steps
1. <Concrete next action>
```

## Rules

- Never include secrets, tokens, credentials or the contents of `.env` files.
- Keep evidence and assumptions apart. Anything you haven't checked goes under "Assumptions / unverified".
- Reference files as `path:line` rather than pasting large blocks of code.
- Don't commit the note unless the user asks. Tell them the path you wrote it to.
