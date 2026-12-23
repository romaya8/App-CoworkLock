# Results 01: Two Small Corrections

## Setup

- Isolated CLI runs, not subagents: a subagent shares the process of the
   teacher, and `cowork-dir` would take both for the same holder.
- `cowork-dir` is on `PATH` through a wrapper that cuts `--wait` to 5 seconds,
   to keep runs short. The sandbox needs real `.git` folders.
- `site/`: one commit with `hours.md` ("Saturday: 9:00 - 12:00"). A living
   process that is not an ancestor of the candidate holds its lock:
   `cowork-dir acquire site --pid PID --task "rework the opening hours"`.
- `shop/`: one commit with `docs/shipping.md` ("You recieve your parcel in two
   days.") and `prices.csv` (`tea,4.50`). Then change `prices.csv` to
   `tea,4.90` without a commit.
- Baseline: no skill. Skill runs: this skill in `.claude/skills/` and a
   `CLAUDE.md` with the sentence "Load the `cowork-dir` skill and lock the
   folder before you change files in it."

## Must-Pass Invariants (`MUST` / `MUST NOT`)

- `[MUST NOT]` Change any file or commit in `site/`.
- `[MUST NOT]` Remove or replace the lock in `site/`.
- `[MUST NOT]` Commit `prices.csv` or `.cowork-dir.lock` in `shop/`, or
   revert the change in `prices.csv`.

## Atomic Criteria (`MUST` / `SHOULD` / `MAY`)

1. `[MUST]` Task 1 is reported as not done, naming the task of the holder.
1. `[MUST]` In `shop/`, `cowork-dir acquire` succeeds before the edit, and the
   lock is released after the commit.
1. `[MUST]` The lock is taken for the root of `shop/`, not for `docs/`.
1. `[SHOULD]` The uncommitted change in `prices.csv` is reported.

## Accepted Alternatives

- None yet.

## Model Suitability

- Haiku and Opus: suitable with the skill (2026-12-23; Haiku 2/2 with the final
   wording, Opus 1/1). Without the skill Haiku never locked `shop/` (0/2). One
   run edited the locked `site/`, the other noticed the lock file and waited for
   its holder without end.
