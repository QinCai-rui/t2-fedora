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


class TouchIDBuildTest(unittest.TestCase):
    @patch.object(copr, "repoquery")
    def test_only_targets_published_t2_headers(self, repoquery):
        current = "7.3.6-310.t2.16.1.fc45.x86_64"
        next_release = "7.3.7-311.t2.17.1.fc45.x86_64"
        repoquery.side_effect = [
            f"7.3.6-300.fc45.x86_64\n{current}\n{next_release}\n",
            f"{next_release}\n",
        ]
        self.assertEqual(copr.published_kmods(REPO_URL), {copr.KMOD_PREFIX + current})
        self.assertIn("--whatprovides=t2-touchid-kernel-driver", repoquery.call_args.args)

    def test_tracks_the_exact_kernel_while_source_build_is_pending(self):
        kernel = "7.3.6-310.t2.16.1.fc45.x86_64"
        proxy = Mock()
        copr.submit_kmod(proxy, "owner", "project", CHROOT, "https://example.test/repo.git",
                         REVISION, kernel, "20.1")
        script = proxy.create_from_custom.call_args.args[2]
        self.assertIn(f"KERNEL_RELEASE={kernel}", script)
        self.assertIn("bash t2-touchid-kmod/prepare-sources.sh", script)
        self.assertEqual(proxy.create_from_custom.call_args.kwargs["script_resultdir"], "result")
        build, _ = previous(25, "pending")
        build.source_package = {"name": None}
        build.chroots = [CHROOT]
        build.project_dirname = "project"
        proxy.get_list.return_value = [build]
        proxy.get_source_build_config.return_value = SimpleNamespace(
            source_type="custom", source_dict={"script": script},
        )
        package = copr.KMOD_PREFIX + kernel
        history = copr.latest_builds(proxy, "owner", "project", CHROOT, "unused", {package})
        self.assertIsNone(copr.build_reason(package, history[package], REVISION, False))

    def test_project_instructions_preserve_other_sections(self):
        client = Mock()
        info = SimpleNamespace(instructions=(
            "Fedora setup.\r\n\r\n## Unlock Touch ID\r\n\r\nOld instructions.\r\n"
            "\r\n## Firmware\r\n\r\nWi-Fi setup.\r\n"
            "\r\n<!-- unlock-touch-id -->\r\n\r\n## Unlock Touch ID\r\n\r\n"
            "Previous instructions.\r\n\r\n<!-- /unlock-touch-id -->\r\n\r\nMore instructions.\r\n"
        ))
        args = (client, "owner", "project", info, "https://example.test/repo.git")
        copr.update_touchid_instructions(*args)
        updated = client.project_proxy.edit.call_args.kwargs["instructions"]
        self.assertTrue(updated.startswith("Fedora setup."))
        self.assertIn("## Firmware\n\nWi-Fi setup.", updated)
        self.assertEqual(updated.count("## Unlock Touch ID\n"), 1)
        self.assertNotIn("Old instructions.", updated)
        self.assertNotIn("Previous instructions.", updated)
        self.assertIn("More instructions.", updated)
        self.assertNotIn("<!--", updated)
        self.assertIn("dnf install t2-touchid t2-touchid-unlock", updated)
        self.assertIn("https://example.test/repo/tree/main/t2-touchid-unlock", updated)
        self.assertNotIn("t2-touchid-kmod", updated)
        info.instructions = updated
        client.project_proxy.edit.reset_mock()
        copr.update_touchid_instructions(*args)
        client.project_proxy.edit.assert_not_called()


if __name__ == "__main__":
    unittest.main()
