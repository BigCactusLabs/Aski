# Backlog conventions

Aski develops in the open: the task queue lives in-repo under `backlog/`, managed by the [Backlog.md CLI](https://github.com/MrLesk/Backlog.md) (`backlog` ≥ 2.0; the repo was upgraded from 1.x on 2026-12-20 following the [2.0 migration guide](https://github.com/MrLesk/Backlog.md/blob/v2.0.0/MIGRATING-TO-2.0.md)). Tasks use the `ASKI-NN` id prefix. (`ASTSK-NN` ids in `CHANGELOG.md` and `docs/Research/` refer to the pre-public private tracker; the two sequences are unrelated.)

## Hard rules

- **Never edit task records directly.** That covers `backlog/tasks/`, `backlog/completed/` and `backlog/archive/`, plus `backlog/decisions/` and `backlog/milestones/`. Create and modify records only through the CLI (`backlog task create`, `backlog task edit`, `backlog task ask`, `backlog decision …`). Direct file edits break the CLI's bookkeeping. `backlog.config.yml` is the exception: the CLI cannot set `labels`, so edit that list by hand.
- **Never pass section markers inside CLI text.** Text given to `-d`, `--notes`, or `--append-notes` must not contain `<!-- SECTION:*:BEGIN/END -->` or `<!-- AC:BEGIN/END -->` lines. The CLI wraps the text in a fresh marker pair without stripping the ones inside, so pasting a description back from the task file or `--plain` output nests markers and later edits swallow the AC and Notes sections (ASKI-60, 2026-09-01; upstream MrLesk/Backlog.md#990). If a task file shows more than one `SECTION:DESCRIPTION:BEGIN`, stop and report it.
- **Text only.** No binaries, images, or attachments in backlog content — SwiftPM consumers clone the whole repository, so the queue stays small and diff-able.
- **Append notes; do not replace them.** Use `--append-notes` to add a note. `--notes` replaces every existing note, and once erased a task's record (ASKI-54).
- **Status and acceptance criteria describe production.** Record a rejected or unmerged experiment in the task notes and its evidence folder. Do not check an acceptance criterion for a candidate that was not integrated, and return the task to To Do when its arm is rejected unless someone is working on the next arm. ASKI-2 and ASKI-4 broke this and were corrected on 2026-11-24.

## Querying

```bash
backlog task list --plain --status "To Do"        # the live queue
backlog task list --plain --status "In Progress"
backlog task list --needs-feedback --plain         # tasks waiting on an owner answer
backlog task list --completed --plain              # finished history
backlog statistics --plain                         # ready, blocked and waiting-on-human summary
backlog task view ASKI-1 --plain
```

`--plain` produces stable, pipe-friendly output; prefer it in scripts and agent workflows.

## Creating and editing

```bash
backlog task create "Title" -d "Description" --ac "First acceptance criterion"
backlog task edit ASKI-1 --status "In Progress"
backlog task edit ASKI-1 --append-notes "Progress note"
```

Rely on `--help` per subcommand for the full field surface; run `backlog agent-instructions` once per session for the CLI's own agent guidance (it lists step guides such as `backlog agent-instructions task-finalization`). Backlog 2.0 has no MCP server; agents use the CLI.

2.0 behavior that differs from 1.x:

- **List flags on `task edit` replace the whole list.** `--label`, `--dep`, `--ref` and `--doc` replace; use `--add-label`/`--remove-label` (and the matching `--add-*`/`--remove-*`) to change one entry, and `--clear-labels`, `--clear-deps`, `--clear-ac` and so on to empty a list. An empty value such as `--label ""` rejects the entire edit. `--labels` remains the filter spelling on `task list`.
- **Finishing needs checked criteria.** `task edit -s Done` refuses while any acceptance criterion or Definition of Done item is unchecked unless you pass `--force`. Do not use `--force` to close a task whose criteria describe unintegrated work (see the hard rules above).
- **Assigned tasks need `--take-over`.** Editing a task someone else holds prints a revision; repeat the edit with `--take-over <revision>` only after checking the holder.
- **Plain lists page at 50 items** and end with a `Next:` command. Pass `--max-count` or `--json` in scripts that need the whole set; `--json` output is versioned (`schemaVersion`, `kind`, and a `tasks` array for `task list`).
- **Finished history** lives in `backlog/completed/` (`backlog task list --completed`). `backlog/archive/tasks/` holds parked, unfinished work (`--archived`). `backlog/tasks/` holds only open tasks.

## Board workflow

- **Finishing a task.** Set `-s Done` with checked criteria, then move it off the board with `backlog task archive ASKI-NN`, which files a Done task under `backlog/completed/`. `backlog cleanup` does the same in bulk but prompts interactively (it needs a TTY).
- **Reopening a task.** `just backlog-check` fails when a task that is Done on `origin/main` is open on your branch. Reopen deliberately: `backlog task restore` it if needed, set the status, and run `backlog task edit ASKI-NN --append-notes "Reopened: <why>"`. The note is what tells the check the change is intended. `python3 -B Scripts/check-backlog.py --base origin/main --allow-reopen ASKI-NN` is the one-off override.
- **Questions for the owner.** When a task cannot move until the owner rules or confirms something, record it with `backlog task ask ASKI-NN "<question>"` instead of a note. Open questions appear in `backlog task list --needs-feedback` and in the "Waiting on Human" section of `backlog statistics`. Record the ruling with `backlog task answer`.
- **Decisions.** Record a choice that governs future work, such as a methodology ruling, with `backlog decision create`, and link it on the tasks it governs with `backlog task edit ASKI-NN --add-decision <id>`. When a ruling replaces an older one, run `backlog decision supersede <old> --with <new>`; do not edit the old record. Research verdicts and their frozen rules stay in `docs/Research/`; a decision record links to the note, it does not copy it.
- **Labels.** `labels:` in `backlog.config.yml` is the canonical list. Use only those labels on open tasks, and do not repeat the task `type` (`spike`, `docs`, …) as a label. Every open task carries a `type`. Aski does not use milestones.
- **Docs stay in `docs/`.** Project and research docs live under `docs/` and are linked with `--doc` or `--ref`. `backlog/docs/` is unused. Aski does not record `--modified-file`.
- **Worker worktrees.** Commit a new task record on the branch the worktree starts from before dispatching a worker, so the worktree can run `backlog task view` and the two branches do not both add the same file (an add/add conflict at merge).

## Checks

`just backlog-check` runs [check-backlog.py](../../Scripts/check-backlog.py) without the Backlog CLI. It loads `backlog/tasks/`, `backlog/completed/` and `backlog/archive/tasks/` as one graph and fails on:

- duplicate IDs in any of those folders, or a filename ID that disagrees with the record,
- self-dependencies and dependency cycles,
- dependencies on IDs that exist nowhere, or on archived tasks that are not Done,
- a task that is Done on `origin/main` (override with `ASKI_BACKLOG_BASE`) but open here, unless it has a `Reopened:` note. Tasks this branch never touched are skipped, because a merge keeps the base status.

`just check` and `just check-fast` run it. Its unit tests are part of `just test-infra`. `backlog doctor` checks duplicates and cycles too, but it needs the CLI and does not cover the dangling-dependency, archive or regression rules.

## Repo-specific configuration

`backlog.config.yml` keeps `remote_operations: false` and `check_active_branches: false` — the queue's truth is the checked-in state on the current branch, and the CLI must not scan other branches or contact remotes. Task work merges via PRs into `main` like any other change.

Because the CLI numbers a new task from the tasks on the current branch only, filing a task while an open PR adds one gives a second task with the same id (this nearly produced a second ASKI-104). Before `backlog task create`, list the task files added by open PR branches (`git diff --name-only --diff-filter=A origin/main...origin/<branch> -- backlog/tasks`) and make sure the CLI sees the highest id.
