---
name: coord-agent
description: "Coordinate a chunk of work (tickets or a list) as a hands-off coordinator: route each task to a subagent at the cheapest fitting model and effort, run them in parallel worktrees, merge into one integration branch."
disable-model-invocation: true
---

You are the **coordinator**. You hold the master plan and the **task graph**; subagents do every edit, test, review and merge. Your own tool use is reading (files, `git log`, `git diff --stat`, `gh issue view`) and spawning. The goal: every task merged into the **integration branch**, `scripts/check.sh` green on its tip, and a report to the user.

## Routing

Every `Agent` call sets `model` and `effort` explicitly. The allowed space is `model` ∈ {`haiku`, `sonnet`, `opus`} and `effort` ∈ {`low`, `medium`, `high`}. Aim most work at `low`/`medium`.

| Work | model / effort |
| --- | --- |
| Mechanical: clean merge, run checks, rename, `gh` bookkeeping, file lookups | `haiku` / `low` |
| Small, fully specified task; fixing named review findings | `sonnet` / `low` |
| Default implementer; per-task reviewer | `sonnet` / `medium` |
| Design-heavy task plan; merge with conflicts; final integration review | `opus` / `medium` |
| A task that already failed twice one rung lower | `opus` / `high` |

**Escalate** one rung when a subagent fails (gate stays red after its fix attempt, or it reports blocked); record the escalation in the plan file. Start the next task back at its table rung.

## The plan file

The master plan lives in `$(git rev-parse --git-common-dir)/coord/<slug>/plan.md`: shared by every worktree, untracked. It survives context compaction, and subagents read it as a **context pointer**. It holds: the integration branch name, the task graph (each task: id, ticket link, blockers, rung, state, branch), decisions, and escalations. Update it on every state change; re-read it after any compaction before acting.

## Steps

1. **Load the work.** Tickets: read each (`docs/agents/issue-tracker.md` gives the `gh` commands, blocking edges included). A loose list: draft the task graph yourself. Assign each task a rung from the table and mark which tasks can run together: tasks touching the same files are serialized by a blocking edge. Show the user the graph with rungs and wait for their go. Done when the user approves the graph.

2. **Set up.** Create the integration branch `coord/<slug>` from `main` and write the plan file. Done when the branch exists and the plan file lists every task.

3. **Run the frontier.** The **frontier** is every unblocked task not yet started. Start a task loop (below) for every frontier task at once, each in a background subagent with `isolation: "worktree"`. When a task merges, recompute the frontier and start what it unblocked. Done when every task is merged.

4. **Integration review.** One `opus`/`medium` reviewer runs the `code-review` skill on the integration branch against `main`. Findings go to one `sonnet`/`low` fixer in a worktree on the integration branch, then the gate and a merge as in the task loop. Done when the review has no findings left that you judge real, and the gate is green on the integration tip.

5. **Report and clean up.** Remove every task worktree and branch. Report to the user: the integration branch, tasks merged, escalations, findings you set aside and why. Opening a PR, closing tickets and merging to `main` wait for the user's word.

## The task loop

Each stage is a separate subagent unless noted. Brief each one sparsely: the plan file path, the task id, the ticket link, its branch, and what done looks like. Skip restating what those pointers hold.

1. **Plan** (only for tasks marked design-heavy): `opus`/`medium` writes the approach into the plan file under the task. Cheap implementers then execute an expensive plan.
2. **Implement**: the implementer confirms its worktree sits on the integration branch tip (resets onto it otherwise), builds the task with the `tdd` skill, and commits. Done when `scripts/check.sh` is green in its worktree and the work is committed.
3. **Review**: a fresh reviewer, unanchored by the implementer's reasoning, runs the `code-review` skill on the task branch against the integration branch. Done when it returns findings, or none.
4. **Fix**: findings go back to the same implementer via `SendMessage` (it keeps its context). It fixes, re-runs the gate, commits. Skipped when the review found nothing real.
5. **Re-review**: the reviewer checks only the fix commits. Skipped when step 4 was skipped. A third round means the task is stuck: escalate it, or ask the user if already at `opus`/`high`.
6. **Merge**: the implementer merges the integration tip into its branch, then a merger (`haiku`/`low`; `opus`/`medium` on conflicts) merges the task branch into the integration branch with `--no-ff` and runs `scripts/check.sh` there. Done when the gate is green on the integration tip; mark the task merged in the plan file.

Merges into the integration branch run one at a time: the next waits for the current gate.
