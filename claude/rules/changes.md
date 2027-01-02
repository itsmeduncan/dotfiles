---
description: One directive from dg is one branch and one change; split only for a named external blocker.
alwaysApply: true
---

# Changes: one directive, one change

**Never break up the work of a single directive into multiple changes.** When dg
gives one instruction ("fix the nightly", "build X", "add Y"), everything that
instruction requires goes on ONE branch and into ONE change. Land it whole.

These are NOT reasons to split, ever:

- Different subsystems or languages. Rust, Swift, Kotlin, Docker, xtask, docs,
  tests can all ride the same change.
- "A shared fix lands on main first as its own small change" (AGENTS.md). That
  applies ONLY to a fix that unblocks OTHER branches already in flight. It is
  not license to peel the easy or fast part off the job you were just asked to
  do.
- One part could merge faster, or is trivial, or makes review look cleaner, or
  one part needs a slow simulator/CI cycle. If one part is slow, the WHOLE
  change waits. Do not ship the fast half now and the rest later.
- "I'll file a task and do the rest next." Work the directive already named
  stays in this change.

The only legal split is a genuine EXTERNAL blocker: an unmerged dependency, a
token or access dg must provision, or a hard upstream limit. Name the blocker;
never split for subsystem, speed, size, or review tidiness.

A different directive from dg is its own change. That is not splitting.
Splitting is cutting up the work of ONE directive.

Keep one open change and one CI job at a time (see memory
`one-grouped-change-at-a-time`). Make that one change carry the whole job.
