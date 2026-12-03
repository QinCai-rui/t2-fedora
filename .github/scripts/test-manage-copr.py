import importlib.util
import os
import unittest
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import Mock, patch


spec = importlib.util.spec_from_file_location("manage_copr", Path(__file__).with_name("manage-copr.py"))
copr = importlib.util.module_from_spec(spec)
spec.loader.exec_module(copr)

REVISION = "a" * 40
CHROOT = "fedora-45-x86_64"
REPO_URL = f"https://download.copr.fedorainfracloud.org/results/owner/project/{CHROOT}/"


def previous(build_id, state="succeeded"):
    return SimpleNamespace(id=build_id, state=state), REVISION


class FanSubmissionTest(unittest.TestCase):
    def setUp(self):
        self.client = Mock()
        self.client.config = {"username": "owner", "copr_url": copr.COPR}
        self.client.project_proxy.get.return_value.chroot_repos = {CHROOT: REPO_URL}
        self.client.build_proxy.create_from_scm.return_value.id = 20
        self.history = {"kernel": previous(1), "rust-nonempty": previous(2)}
        self.addCleanup(patch.stopall)
        patch.dict(os.environ, GITHUB_SERVER_URL="https://github.com", GITHUB_REPOSITORY="owner/repo",
                   GITHUB_RUN_NUMBER="1", GITHUB_RUN_ATTEMPT="1").start()
        packages = ["rust-nonempty", "t2fanrd", "t2linux-audio"]
        patch.object(Path, "glob", return_value=[Path(p, p + ".spec") for p in packages]).start()
        patch.object(copr, "git", return_value=REVISION).start()
        patch.object(copr, "latest_builds", return_value=self.history).start()
        patch.object(copr, "completed_reports", return_value=set()).start()
        patch.object(copr, "output").start()
        self.provider = patch.object(copr, "has_nonempty_provider", return_value=True).start()

    def submit(self, rebuild=False):
        create = self.client.build_proxy.create_from_scm
        create.reset_mock()
        args = SimpleNamespace(project="owner/project", chroot=CHROOT, dry_run=False, rebuild=rebuild)
        copr.submit(self.client, args)
        return [call.kwargs["subdirectory"] for call in create.call_args_list]

    def test_running_prerequisite_then_failed_or_canceled(self):
        for terminal_state in ["failed", "canceled", "skipped"]:
            with self.subTest(terminal_state=terminal_state):
                self.history["rust-nonempty"] = previous(2, "running")
                self.assertEqual(self.submit(), ["t2linux-audio"])
                self.history["rust-nonempty"] = previous(2, terminal_state)
                self.assertNotIn("t2fanrd", self.submit())
        self.provider.assert_not_called()

    def test_first_build_waits_for_publication_in_target_chroot(self):
        del self.history["rust-nonempty"]
        self.assertEqual(self.submit(), ["rust-nonempty", "t2linux-audio"])
        self.provider.assert_not_called()
        self.history["rust-nonempty"] = previous(20)
        self.provider.side_effect = [False, True]
        self.assertNotIn("t2fanrd", self.submit())
        self.provider.assert_called_once_with(REPO_URL)
        self.assertIn("t2fanrd", self.submit())

    def test_scheduled_pass_finishes_deferred_manual_rebuild_once(self):
        self.history["t2fanrd"] = previous(3)
        self.assertNotIn("t2fanrd", self.submit())
        self.assertIn("rust-nonempty", self.submit(rebuild=True))
        self.provider.assert_not_called()
        self.history["rust-nonempty"] = previous(20)
        self.assertIn("t2fanrd", self.submit())
        self.history["t2fanrd"] = previous(21, "pending")
        self.assertNotIn("t2fanrd", self.submit())
        self.history["t2fanrd"] = previous(21)
        self.assertNotIn("t2fanrd", self.submit())
        self.provider.assert_called_once_with(REPO_URL)


class PublishedProviderTest(unittest.TestCase):
    @patch("subprocess.check_output")
    def test_only_accepts_compatible_crate_capability(self, query):
        query.return_value = "crate(nonempty) = 0.12.0\ncrate(nonempty/default) = 0.10.0\n"
        self.assertFalse(copr.has_nonempty_provider(REPO_URL))
        query.return_value += "crate(nonempty) = 0.10.1\n"
        self.assertTrue(copr.has_nonempty_provider(REPO_URL))
        command = query.call_args.args[0]
        self.assertIn(f"--repofrompath=target,{REPO_URL}", command)
        self.assertIn("--repo=target", command)


if __name__ == "__main__":
    unittest.main()
