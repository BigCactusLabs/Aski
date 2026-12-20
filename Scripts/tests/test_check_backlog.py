"""Portable regression tests for Scripts/check-backlog.py (graph and Done-regression checks)."""

import contextlib
import importlib.util
import io
from pathlib import Path
import subprocess
import tempfile
import unittest


SCRIPT = Path(__file__).resolve().parents[1] / "check-backlog.py"
SPEC = importlib.util.spec_from_file_location("check_backlog", SCRIPT)
CHECKER = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(CHECKER)


def record(task_id, status="To Do", deps=(), body="", inline_deps=False):
    if inline_deps:
        dep_yaml = "dependencies: [" + ", ".join(deps) + "]\n"
    elif deps:
        dep_yaml = "dependencies:\n" + "".join(f"  - {d}\n" for d in deps)
    else:
        dep_yaml = "dependencies: []\n"
    return (
        f"---\nid: {task_id}\ntitle: >-\n  Task {task_id}\n  continued\nstatus: {status}\n"
        f"assignee: []\n{dep_yaml}priority: low\n---\n\n## Description\n\n{body}\n"
    )


class BacklogCheckBase(unittest.TestCase):
    def setUp(self):
        self.workspace = tempfile.TemporaryDirectory()
        self.addCleanup(self.workspace.cleanup)
        self.root = Path(self.workspace.name).resolve()
        (self.root / "backlog.config.yml").write_text(
            'statuses: ["To Do", "In Progress", "Done"]\n', encoding="utf-8"
        )

    def write(self, folder, task_id, text):
        target = self.root / folder / f"{task_id.lower()} - Task-{task_id}.md"
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text(text, encoding="utf-8")
        return target

    def run_main(self, *args):
        out, err = io.StringIO(), io.StringIO()
        with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
            code = CHECKER.main(["--root", str(self.root), *args])
        return code, err.getvalue()


class GraphTests(BacklogCheckBase):
    def findings(self):
        tasks, errors = CHECKER.load_worktree(self.root)
        self.assertEqual(errors, [])
        return CHECKER.check_graph(tasks, CHECKER.final_status(self.root))

    def test_clean_graph_across_all_folders_passes(self):
        self.write("backlog/tasks", "ASKI-2", record("ASKI-2", deps=["ASKI-1", "ASKI-3"]))
        self.write("backlog/completed", "ASKI-1", record("ASKI-1", "Done"))
        self.write("backlog/archive/tasks", "ASKI-3", record("ASKI-3", "Done", inline_deps=True))
        self.assertEqual(self.findings(), [])
        self.assertEqual(self.run_main()[0], 0)

    def test_duplicate_id_across_folders_is_reported(self):
        self.write("backlog/tasks", "ASKI-1", record("ASKI-1"))
        (self.root / "backlog/completed").mkdir(parents=True)
        (self.root / "backlog/completed/aski-1 - Other.md").write_text(record("ASKI-1", "Done"), encoding="utf-8")
        findings = self.findings()
        self.assertEqual(len(findings), 1)
        self.assertIn("duplicate ID ASKI-1", findings[0])
        self.assertIn("backlog/completed/", findings[0])
        self.assertIn("backlog/tasks/", findings[0])

    def test_filename_and_front_matter_id_mismatch_is_reported(self):
        (self.root / "backlog/tasks").mkdir(parents=True)
        (self.root / "backlog/tasks/aski-7 - Wrong.md").write_text(record("ASKI-8"), encoding="utf-8")
        self.assertEqual(self.findings(), [
            "backlog/tasks/aski-7 - Wrong.md: filename ID ASKI-7 disagrees with front-matter ID ASKI-8"
        ])

    def test_self_dependency_is_reported(self):
        self.write("backlog/tasks", "ASKI-1", record("ASKI-1", deps=["ASKI-1"]))
        self.assertEqual(len([f for f in self.findings() if "depends on itself" in f]), 1)

    def test_cycle_is_reported_once_with_its_path(self):
        self.write("backlog/tasks", "ASKI-1", record("ASKI-1", deps=["ASKI-2"]))
        self.write("backlog/tasks", "ASKI-2", record("ASKI-2", deps=["ASKI-3"]))
        self.write("backlog/completed", "ASKI-3", record("ASKI-3", "Done", deps=["ASKI-1"]))
        findings = self.findings()
        self.assertEqual(findings, ["dependency cycle: ASKI-1 -> ASKI-2 -> ASKI-3 -> ASKI-1"])

    def test_dangling_dependency_is_reported(self):
        self.write("backlog/tasks", "ASKI-1", record("ASKI-1", deps=["ASKI-99"]))
        self.assertEqual(self.findings(), ["ASKI-1 depends on ASKI-99, which exists in no task folder"])

    def test_dependency_on_archived_unfinished_task_is_reported(self):
        self.write("backlog/tasks", "ASKI-1", record("ASKI-1", deps=["ASKI-2", "ASKI-3"]))
        self.write("backlog/archive/tasks", "ASKI-2", record("ASKI-2", "To Do"))
        self.write("backlog/archive/tasks", "ASKI-3", record("ASKI-3", "Done"))
        findings = self.findings()
        self.assertEqual(len(findings), 1)
        self.assertIn("ASKI-1 depends on ASKI-2, which is archived", findings[0])
        code, err = self.run_main()
        self.assertEqual(code, 1)
        self.assertIn("archived", err)

    def test_subtask_ids_and_custom_final_status(self):
        (self.root / "backlog.config.yml").write_text('statuses: ["Open", "Shipped"]\n', encoding="utf-8")
        self.write("backlog/tasks", "ASKI-4.1", record("ASKI-4.1", deps=["ASKI-4"]))
        self.write("backlog/archive/tasks", "ASKI-4", record("ASKI-4", "Shipped"))
        self.assertEqual(self.findings(), [])

    def test_unreadable_front_matter_is_a_load_error(self):
        (self.root / "backlog/tasks").mkdir(parents=True)
        (self.root / "backlog/tasks/aski-1 - Bad.md").write_text("no header\n", encoding="utf-8")
        tasks, errors = CHECKER.load_worktree(self.root)
        self.assertEqual(tasks, [])
        self.assertEqual(errors, ["backlog/tasks/aski-1 - Bad.md: missing front matter"])
        self.assertEqual(self.run_main()[0], 1)


class RegressionTests(BacklogCheckBase):
    def git(self, *args):
        subprocess.run(["git", *args], cwd=self.root, check=True, capture_output=True)

    def setUp(self):
        super().setUp()
        self.git("init", "-q", "-b", "main")
        self.git("config", "user.email", "test@example.invalid")
        self.git("config", "user.name", "test")
        self.git("config", "commit.gpgsign", "false")
        self.write("backlog/tasks", "ASKI-1", record("ASKI-1", "To Do"))
        self.write("backlog/tasks", "ASKI-2", record("ASKI-2", "To Do"))
        self.commit("start")
        self.git("checkout", "-q", "-b", "feature")
        self.git("checkout", "-q", "main")
        # main finishes ASKI-1 and moves it to completed/
        (self.root / "backlog/tasks/aski-1 - Task-ASKI-1.md").unlink()
        self.write("backlog/completed", "ASKI-1", record("ASKI-1", "Done"))
        self.commit("finish ASKI-1")

    def commit(self, message):
        self.git("add", "-A")
        self.git("commit", "-q", "-m", message)

    def test_stale_branch_that_never_touched_the_task_passes(self):
        self.git("checkout", "-q", "feature")
        self.assertEqual(self.run_main("--base", "main"), (0, ""))

    def test_branch_that_edits_the_task_back_to_open_fails(self):
        self.git("checkout", "-q", "feature")
        self.write("backlog/tasks", "ASKI-1", record("ASKI-1", "To Do", body="more notes"))
        code, err = self.run_main("--base", "main")
        self.assertEqual(code, 1)
        self.assertIn("ASKI-1 is 'Done' on main but 'To Do' here", err)

    def test_regression_on_the_base_branch_itself_fails(self):
        (self.root / "backlog/completed/aski-1 - Task-ASKI-1.md").unlink()
        self.write("backlog/tasks", "ASKI-1", record("ASKI-1", "In Progress"))
        code, err = self.run_main("--base", "main")
        self.assertEqual(code, 1)
        self.assertIn("'In Progress'", err)

    def test_reopened_note_allows_the_status_change(self):
        (self.root / "backlog/completed/aski-1 - Task-ASKI-1.md").unlink()
        self.write("backlog/tasks", "ASKI-1", record("ASKI-1", "To Do", body="Reopened: AC#2 regressed on macOS 27.1"))
        self.assertEqual(self.run_main("--base", "main")[0], 0)

    def test_allow_reopen_flag_allows_the_status_change(self):
        (self.root / "backlog/completed/aski-1 - Task-ASKI-1.md").unlink()
        self.write("backlog/tasks", "ASKI-1", record("ASKI-1", "To Do"))
        self.assertEqual(self.run_main("--base", "main", "--allow-reopen", "aski-1")[0], 0)

    def test_unknown_base_ref_is_a_usage_error(self):
        code, err = self.run_main("--base", "no-such-ref")
        self.assertEqual(code, 2)
        self.assertIn("no-such-ref", err)


if __name__ == "__main__":
    unittest.main()
