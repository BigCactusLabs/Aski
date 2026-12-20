#!/usr/bin/env python3
"""Validate the Backlog.md task graph and guard against silent Done regressions.

Two checks, both offline and standard-library only (no backlog CLI needed):

graph      Every task record under backlog/tasks/, backlog/completed/ and
           backlog/archive/tasks/ is loaded as one graph. Fails on duplicate IDs
           (across all three folders), a filename ID that disagrees with the
           front-matter ID, self-dependencies, dependency cycles, dependencies
           on IDs that exist nowhere, and dependencies on archived tasks that are
           not in the final status.

regression With --base REF, compares task statuses against REF (for example
           origin/main). Fails when a task is in the final status at REF but
           open in the working tree, unless the task body carries a line that
           starts with "Reopened:" (add one with
           backlog task edit ID --append-notes "Reopened: <why>") or the ID is
           passed with --allow-reopen. A task whose record is byte-identical to
           its merge-base version is skipped: the branch never touched it, so a
           merge keeps REF's status.

Exit status: 0 clean, 1 findings, 2 usage or git error.
"""

from __future__ import annotations

import argparse
import re
import subprocess
import sys
from dataclasses import dataclass, field
from pathlib import Path

TASK_DIRS = ("backlog/tasks", "backlog/completed", "backlog/archive/tasks")
CONFIG_CANDIDATES = ("backlog.config.yml", "backlog/config.yml", ".backlog/config.yml")
FILENAME_ID = re.compile(r"^([A-Za-z]+-\d+(?:\.\d+)*)\s+-\s+")
REOPENED = re.compile(r"^\s*(?:[-*]\s+)?Reopened:", re.MULTILINE)


@dataclass
class Task:
    id: str
    status: str
    dependencies: list[str]
    path: str
    text: str
    folder: str = ""
    archived: bool = field(init=False)

    def __post_init__(self):
        self.archived = self.folder == "backlog/archive/tasks"


def _unquote(value: str) -> str:
    value = value.strip()
    if len(value) >= 2 and value[0] == value[-1] and value[0] in "'\"":
        return value[1:-1]
    return value


def parse_front_matter(text: str) -> dict:
    """Parse the subset of YAML that Backlog.md writes for the keys we need."""
    lines = text.splitlines()
    if not lines or lines[0].strip() != "---":
        raise ValueError("missing front matter")
    try:
        end = next(i for i in range(1, len(lines)) if lines[i].strip() == "---")
    except StopIteration:
        raise ValueError("unterminated front matter") from None
    data: dict = {}
    key = None
    for raw in lines[1:end]:
        if not raw.strip() or raw.lstrip().startswith("#"):
            continue
        if raw[0] not in " \t":
            name, sep, value = raw.partition(":")
            if not sep:
                raise ValueError(f"unreadable front-matter line: {raw!r}")
            key = name.strip()
            value = value.strip()
            if value.startswith("[") and value.endswith("]"):
                inner = value[1:-1].strip()
                data[key] = [_unquote(v) for v in inner.split(",") if v.strip()] if inner else []
            elif value in ("", ">-", ">", "|", "|-"):
                data[key] = [] if value == "" else ""
            else:
                data[key] = _unquote(value)
        elif key is not None:
            item = raw.strip()
            if item.startswith("- ") or item == "-":
                if not isinstance(data.get(key), list):
                    data[key] = []
                data[key].append(_unquote(item[1:]))
            elif isinstance(data.get(key), str):
                data[key] = (data[key] + " " + item).strip()
    return data


def parse_task(text: str, path: str, folder: str) -> Task:
    meta = parse_front_matter(text)
    task_id = meta.get("id")
    if not isinstance(task_id, str) or not task_id:
        raise ValueError("front matter has no id")
    deps = meta.get("dependencies") or []
    if isinstance(deps, str):
        deps = [deps]
    return Task(
        id=task_id.upper(),
        status=str(meta.get("status", "")),
        dependencies=[d.upper() for d in deps],
        path=path,
        text=text,
        folder=folder,
    )


def final_status(root: Path) -> str:
    for name in CONFIG_CANDIDATES:
        cfg = root / name
        if cfg.is_file():
            for line in cfg.read_text(encoding="utf-8").splitlines():
                if line.startswith("statuses:"):
                    items = [_unquote(v) for v in line.split(":", 1)[1].strip().strip("[]").split(",") if v.strip()]
                    if items:
                        return items[-1]
    return "Done"


def load_worktree(root: Path) -> tuple[list[Task], list[str]]:
    tasks, errors = [], []
    for folder in TASK_DIRS:
        directory = root / folder
        if not directory.is_dir():
            continue
        for path in sorted(directory.glob("*.md")):
            rel = path.relative_to(root).as_posix()
            try:
                tasks.append(parse_task(path.read_text(encoding="utf-8"), rel, folder))
            except (ValueError, UnicodeDecodeError) as exc:
                errors.append(f"{rel}: {exc}")
    return tasks, errors


def check_graph(tasks: list[Task], done: str) -> list[str]:
    findings: list[str] = []
    by_id: dict[str, list[Task]] = {}
    for task in tasks:
        by_id.setdefault(task.id, []).append(task)
        match = FILENAME_ID.match(Path(task.path).name)
        if match and match.group(1).upper() != task.id:
            findings.append(f"{task.path}: filename ID {match.group(1).upper()} disagrees with front-matter ID {task.id}")
    for task_id, records in sorted(by_id.items()):
        if len(records) > 1:
            findings.append(f"duplicate ID {task_id}: " + ", ".join(r.path for r in records))
    index = {task_id: records[0] for task_id, records in by_id.items()}
    for task in tasks:
        for dep in task.dependencies:
            if dep == task.id:
                findings.append(f"{task.id} depends on itself ({task.path})")
            elif dep not in index:
                findings.append(f"{task.id} depends on {dep}, which exists in no task folder")
            elif index[dep].archived and index[dep].status != done:
                findings.append(
                    f"{task.id} depends on {dep}, which is archived with status {index[dep].status!r}, not {done!r}"
                )
    # Cycle detection over the whole graph (iterative DFS, colours 0/1/2).
    colour = {task_id: 0 for task_id in index}
    reported: set[frozenset] = set()
    for start in sorted(index):
        if colour[start]:
            continue
        stack = [(start, iter(index[start].dependencies))]
        path = [start]
        colour[start] = 1
        while stack:
            node, deps = stack[-1]
            nxt = next(deps, None)
            if nxt is None:
                colour[node] = 2
                stack.pop()
                path.pop()
                continue
            if nxt == node or nxt not in index:
                continue
            if colour[nxt] == 1:
                cycle = path[path.index(nxt):] + [nxt]
                key = frozenset(cycle)
                if key not in reported:
                    reported.add(key)
                    findings.append("dependency cycle: " + " -> ".join(cycle))
            elif colour[nxt] == 0:
                colour[nxt] = 1
                path.append(nxt)
                stack.append((nxt, iter(index[nxt].dependencies)))
    return findings


def _git(root: Path, *args: str, input_text: str | None = None) -> str:
    result = subprocess.run(
        ["git", *args], cwd=root, input=input_text, capture_output=True, text=True, check=False
    )
    if result.returncode != 0:
        raise RuntimeError(f"git {' '.join(args)} failed: {result.stderr.strip()}")
    return result.stdout


def load_revision(root: Path, rev: str) -> dict[str, Task]:
    listing = _git(root, "ls-tree", "-r", "--name-only", rev, "--", *TASK_DIRS)
    paths = [p for p in listing.splitlines() if p.endswith(".md")]
    tasks: dict[str, Task] = {}
    if not paths:
        return tasks
    out = subprocess.run(
        ["git", "cat-file", "--batch"], cwd=root, capture_output=True, check=False,
        input="".join(f"{rev}:{p}\n" for p in paths).encode("utf-8"),
    )
    if out.returncode != 0:
        raise RuntimeError("git cat-file --batch failed")
    data, pos = out.stdout, 0
    for path in paths:
        header_end = data.index(b"\n", pos)
        size = int(data[pos:header_end].split()[2])
        body = data[header_end + 1: header_end + 1 + size].decode("utf-8")
        pos = header_end + 1 + size + 1
        folder = next(f for f in TASK_DIRS if path.startswith(f + "/"))
        try:
            task = parse_task(body, path, folder)
        except ValueError:
            continue
        tasks[task.id] = task
    return tasks


def check_regressions(root: Path, base: str, current: list[Task], done: str, allowed: set[str]) -> list[str]:
    _git(root, "rev-parse", "--verify", "--quiet", base + "^{commit}")
    base_tasks = load_revision(root, base)
    merge_base = _git(root, "merge-base", base, "HEAD").strip()
    ancestor = load_revision(root, merge_base)
    findings = []
    for task in current:
        before = base_tasks.get(task.id)
        if before is None or before.status != done or task.status == done:
            continue
        if task.id in allowed or REOPENED.search(task.text):
            continue
        old = ancestor.get(task.id)
        if old is not None and old.text == task.text:
            continue  # untouched by this branch; a merge keeps the base status
        findings.append(
            f"{task.id} is {done!r} on {base} but {task.status!r} here ({task.path}); "
            f"add a 'Reopened: <why>' note or pass --allow-reopen {task.id}"
        )
    return findings


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=(__doc__ or "").split("\n\n")[0])
    parser.add_argument("--root", type=Path, default=Path(__file__).resolve().parents[1])
    parser.add_argument("--base", help="git ref to compare statuses against, e.g. origin/main")
    parser.add_argument("--allow-reopen", action="append", default=[], metavar="ID",
                        help="task ID allowed to leave the final status (repeatable)")
    args = parser.parse_args(argv)
    root = args.root.resolve()
    done = final_status(root)
    tasks, findings = load_worktree(root)
    findings += check_graph(tasks, done)
    if args.base:
        try:
            findings += check_regressions(root, args.base, tasks, done, {a.upper() for a in args.allow_reopen})
        except RuntimeError as exc:
            print(f"backlog-check: {exc}", file=sys.stderr)
            return 2
    for finding in findings:
        print(f"backlog-check: {finding}", file=sys.stderr)
    scope = f"; regression base {args.base}" if args.base else ""
    print(f"backlog-check: {len(tasks)} task records, {len(findings)} findings{scope}")
    return 1 if findings else 0


if __name__ == "__main__":
    sys.exit(main())
