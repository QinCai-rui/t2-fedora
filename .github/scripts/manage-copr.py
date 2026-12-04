import argparse
import json
import os
import re
import shlex
import subprocess
from pathlib import Path

from copr.v3 import Client
from copr.v3.exceptions import CoprNoResultException
from copr.v3.helpers import wait


COPR = "https://copr.fedorainfracloud.org"
COMMIT = re.compile(r"[0-9a-f]{40}")
FINISHED = {"succeeded", "failed", "skipped", "canceled"}
FAILED = {"failed", "skipped"}
KERNEL_MARKER = "# t2-fedora kernel "
KMOD_MARKER = "# t2-fedora Touch ID module "
KMOD_PREFIX = "t2-touchid-kmod-"
TOUCHID_PACKAGE = "t2-touchid-unlock"
T2_KERNEL_RELEASE = re.compile(r"[0-9]+\.[0-9]+\.[0-9]+-[0-9]+\.t2(?:\.[0-9]+\.[0-9]+)?\.fc[0-9]+\.x86_64")


def git(*args):
    return subprocess.check_output(["git", *args], text=True).strip()


def output(name, value):
    with open(os.environ["GITHUB_OUTPUT"], "a") as file:
        print(f"{name}={json.dumps(value, separators=(',', ':'))}", file=file)


def completed_reports():
    repository = os.environ["GITHUB_REPOSITORY"]
    titles = subprocess.check_output([
        "gh", "api", "--paginate", f"repos/{repository}/issues?state=all&per_page=100",
        "--jq", '.[] | select(.pull_request | not) | '
        'select((.body // "") | contains("<!-- copr-triage-complete -->")) | .title',
    ], text=True)
    return set(titles.splitlines())


def issue_title(package, build_id):
    return f"COPR: {package} build {build_id} failed"


def latest_builds(proxy, owner, project, chroot, repo, packages):
    latest = {}
    for offset in range(0, 10000, 50):
        page = proxy.get_list(
            owner, project,
            pagination={"limit": 50, "offset": offset, "order": "id", "order_type": "DESC"},
        )
        for build in page:
            if chroot not in build.chroots or build.project_dirname != project:
                continue
            name = build.source_package["name"]
            if name and name not in packages - latest.keys():
                continue
            config = proxy.get_source_build_config(build.id)
            source = config.source_dict
            if config.source_type == "custom":
                script = source["script"]
                module = re.search(rf"^{KMOD_MARKER}(\S+) ([0-9a-f]{{40}})$", script, re.M)
                if module:
                    package, revision = KMOD_PREFIX + module[1], module[2]
                else:
                    package = "kernel"
                    match = re.search(rf"^{KERNEL_MARKER}([0-9a-f]{{40}})$", script, re.M)
                    revision = match[1] if match else ""
            elif config.source_type == "scm" and source["clone_url"] == repo:
                package = source["subdirectory"]
                revision = source["committish"]
            else:
                continue
            if package in packages - latest.keys() and COMMIT.fullmatch(revision or ""):
                latest[package] = (build, revision)
        if packages == latest.keys() or len(page) < 50:
            return latest
    raise RuntimeError("Could not finish reading COPR build history")


def build_reason(package, previous, revision, rebuild):
    if not previous:
        return "first build"
    build, built_revision = previous
    if build.state not in FINISHED and built_revision == revision:
        return None
    if rebuild and build.state in FINISHED:
        return "manual rebuild"
    if built_revision == revision:
        return None
    if build.state in {"failed", "canceled", "skipped"}:
        return f"new commit after {build.state} build {build.id}"
    paths = [package]
    if package.startswith(KMOD_PREFIX):
        paths = ["t2-touchid-kmod", f"{TOUCHID_PACKAGE}/active-trial.patch"]
    elif package == "kernel":
        paths.append(f"{TOUCHID_PACKAGE}/active-trial.patch")
    same_inputs = subprocess.run(
        ["git", "diff", "--quiet", built_revision, revision, "--", *paths],
        check=False,
    ).returncode == 0
    if not same_inputs:
        return "package inputs changed"
    if package == "kernel":
        spec = f"{TOUCHID_PACKAGE}/{TOUCHID_PACKAGE}.spec"
        pattern = r"^%global commit [0-9a-f]{40}$"
        before = re.findall(pattern, git("show", f"{built_revision}:{spec}"), re.M)
        after = re.findall(pattern, git("show", f"{revision}:{spec}"), re.M)
        if before != after:
            return "Touch ID driver source changed"
    return None


def repoquery(repo_url, *args):
    # Use the same published metadata that the COPR builder will use.
    runner = ["docker", "run", "--rm", os.environ["FEDORA_CI"]] if "FEDORA_CI" in os.environ else []
    return subprocess.check_output([
        *runner, "dnf5", "--quiet", "--refresh", f"--repofrompath=target,{repo_url}",
        "--repo=target", "--setopt=target.skip_if_unavailable=False", "repoquery",
        *args,
    ], text=True)


def has_nonempty_provider(repo_url):
    provides = repoquery(repo_url, "--whatprovides=crate(nonempty)", "--provides")
    return any(re.fullmatch(r"crate\(nonempty\) = (?:0:)?0\.10\.\d+(?:-\S+)?", line.strip())
               for line in provides.splitlines())


def published_kmods(repo_url):
    options = ("--available", "--arch=x86_64", "--queryformat=%{version}-%{release}.%{arch}\\n")
    headers = repoquery(repo_url, *options, "kernel-devel")
    integrated = repoquery(repo_url, *options, "--whatprovides=t2-touchid-kernel-driver")
    return {KMOD_PREFIX + release for release in set(headers.splitlines()) - set(integrated.splitlines())
            if T2_KERNEL_RELEASE.fullmatch(release)}


def submit_kmod(proxy, owner, project, chroot, repo, revision, kernel_release, build_revision):
    script = f"""#!/usr/bin/bash
{KMOD_MARKER}{kernel_release} {revision}
set -euo pipefail
git init -q t2-fedora
git -C t2-fedora remote add origin {shlex.quote(repo)}
git -C t2-fedora fetch --depth=1 origin {revision}
git -C t2-fedora checkout --detach FETCH_HEAD
cd t2-fedora
export KERNEL_RELEASE={shlex.quote(kernel_release)}
export T2_BUILD_REVISION={shlex.quote(build_revision)}
bash t2-touchid-kmod/prepare-sources.sh
"""
    return proxy.create_from_custom(
        owner, project, script, script_chroot=chroot,
        script_builddeps="git rpmdevtools", script_resultdir="result",
        buildopts={"chroots": [chroot]},
    )


def update_touchid_instructions(client, owner, project, info, repo):
    start = "<!-- unlock-touch-id -->"
    end = "<!-- /unlock-touch-id -->"
    previous = (info.instructions or "").replace("\r\n", "\n")
    instructions = Path(".github/copr-touchid.md").read_text().strip()
    instructions = instructions.replace("{project}", f"{owner}/{project}")
    instructions = instructions.replace("{guide}", repo.removesuffix(".git") + f"/tree/main/{TOUCHID_PACKAGE}")
    prefix, _, section = previous.partition(start)
    _, _, suffix = section.partition(end)
    # The original Copr instructions had an unmarked copy of this section.
    prefix = re.sub(r"^## Unlock Touch ID\n.*?(?=^#{1,2} |\Z)", "", prefix, flags=re.M | re.S)
    updated = f"{prefix.rstrip()}\n\n{start}\n\n## Unlock Touch ID\n\n{instructions}\n\n{end}{suffix}".strip()
    if updated != previous.strip():
        client.project_proxy.edit(owner, project, instructions=updated)


def submit(client, args):
    owner, project = args.project.split("/", 1)
    if not re.fullmatch(r"[a-zA-Z0-9_.-]+/[a-zA-Z0-9_.-]+", args.project):
        raise ValueError("COPR_PROJECT must be a personal owner/project name")
    if not args.dry_run and (client.config["username"] != owner or client.config["copr_url"].rstrip("/") != COPR):
        raise ValueError("COPR_PROJECT must belong to the Fedora COPR account in COPR_CONFIG")
    try:
        info = client.project_proxy.get(owner, project)
    except CoprNoResultException:
        if args.dry_run:
            raise
        info = client.project_proxy.add(
            owner, project, [args.chroot],
            description="Fedora kernel with T2 Mac patches and supporting packages",
            homepage=os.environ["GITHUB_SERVER_URL"] + "/" + os.environ["GITHUB_REPOSITORY"],
            repo_priority=80, follow_fedora_branching=False, exist_ok=True,
        )
    if args.chroot not in info.chroot_repos:
        raise ValueError(f"{args.project} does not have chroot {args.chroot}")

    proxy = client.build_proxy
    revision = git("rev-parse", "HEAD")
    repo = os.environ["GITHUB_SERVER_URL"] + "/" + os.environ["GITHUB_REPOSITORY"] + ".git"
    packages = {"kernel"} | {
        spec.parent.name for spec in Path(".").glob("*/*.spec")
        if spec.stem == spec.parent.name and spec.stem != "t2-touchid-kmod"
    }
    if TOUCHID_PACKAGE in packages:
        try:
            packages.update(published_kmods(info.chroot_repos[args.chroot]))
        except subprocess.CalledProcessError:
            # A new project has no package metadata until its first build publishes.
            print("Touch ID: Copr package metadata unavailable; will check again on the next run", flush=True)
    latest = latest_builds(proxy, owner, project, args.chroot, repo, packages)
    nonempty = latest.get("rust-nonempty")
    nonempty_build = nonempty[0] if nonempty else None
    builds = []
    try:
        reports = completed_reports() if not args.dry_run and any(
            build.state in FAILED for build, _ in latest.values()
        ) else set()
        # Submit unrelated packages before checking the fan dependency's metadata.
        for package in sorted(packages, key=lambda name: (name == "t2fanrd", name)):
            previous = latest.get(package)
            if previous and not args.dry_run:
                build, built_revision = previous
                needs_report = build.state in FAILED and issue_title(package, build.id) not in reports
                if build.state not in FINISHED or needs_report:
                    builds.append({"id": build.id, "package": package, "revision": built_revision})
            reason = build_reason(package, previous, revision, args.rebuild)
            if (package == "t2fanrd" and not reason and previous and previous[0].state in FINISHED
                    and nonempty_build and nonempty_build.id > previous[0].id):
                # A later scheduled pass also picks up a deferred manual rebuild.
                reason = "new rust-nonempty build"
            if not reason:
                continue
            if package == "t2fanrd":
                if not nonempty_build or nonempty_build.state != "succeeded":
                    print("t2fanrd: waiting for a successful rust-nonempty build", flush=True)
                    continue
                if not has_nonempty_provider(info.chroot_repos[args.chroot]):
                    print(f"t2fanrd: waiting for crate(nonempty) 0.10 in {args.chroot}", flush=True)
                    continue
            print(f"{package}: {reason}", flush=True)
            if package == "rust-nonempty":
                # This pass will start a new prerequisite, including in the dry-run plan.
                nonempty_build = None
            if args.dry_run:
                continue
            options = {"chroots": [args.chroot]}
            build_revision = f"{os.environ['GITHUB_RUN_NUMBER']}.{os.environ['GITHUB_RUN_ATTEMPT']}"
            if package == "kernel":
                script = Path("kernel/copr-custom-build-script.sh").read_text()
                shebang, _, body = script.partition("\n")
                script = (
                    f"{shebang}\n{KERNEL_MARKER}{revision}\n"
                    f"export SOURCE_REPO={shlex.quote(repo)}\n"
                    f"export SOURCE_COMMIT={revision}\n"
                    f"export T2_BUILD_REVISION={shlex.quote(build_revision)}\n"
                    f"{body}"
                )
                build = proxy.create_from_custom(
                    owner, project, script, script_chroot=args.chroot,
                    script_builddeps="git koji rpmdevtools curl python3", script_resultdir="t2-fedora/kernel",
                    buildopts=options,
                )
            elif package.startswith(KMOD_PREFIX):
                build = submit_kmod(
                    proxy, owner, project, args.chroot, repo, revision,
                    package.removeprefix(KMOD_PREFIX), build_revision,
                )
            else:
                build = proxy.create_from_scm(
                    owner, project, repo, committish=revision, subdirectory=package, buildopts=options,
                )
            builds.append({"id": build.id, "package": package, "revision": revision})
            print(f"{package}: {COPR}/coprs/build/{build.id}/", flush=True)
    finally:
        output("builds", builds)
    if TOUCHID_PACKAGE in packages and not args.dry_run:
        try:
            published = repoquery(info.chroot_repos[args.chroot], "--available", "--queryformat=%{name}\\n",
                                  TOUCHID_PACKAGE)
        except subprocess.CalledProcessError:
            print("Touch ID: waiting for Copr package metadata before updating the instructions", flush=True)
        else:
            if TOUCHID_PACKAGE in published.splitlines():
                update_touchid_instructions(client, owner, project, info, repo)


def watch(client, builds):
    proxy = client.build_proxy
    results = wait([proxy.get(item["id"]) for item in builds], timeout=19500)
    metadata = {item["id"]: item for item in builds}
    failures = []
    reports = completed_reports() if any(build.state in FAILED for build in results) else set()
    for build in results:
        item = metadata[build.id]
        print(f"{item['package']}: {build.state} ({COPR}/coprs/build/{build.id}/)")
        if build.state in FAILED and issue_title(item["package"], build.id) not in reports:
            failures.append(item)
    output("failures", failures)
    if failures or any(build.state == "canceled" for build in results):
        raise SystemExit(1)


def main():
    parser = argparse.ArgumentParser()
    commands = parser.add_subparsers(dest="command", required=True)
    submit_parser = commands.add_parser("submit")
    submit_parser.add_argument("project")
    submit_parser.add_argument("chroot")
    submit_parser.add_argument("--rebuild", action="store_true")
    submit_parser.add_argument("--dry-run", action="store_true")
    watch_parser = commands.add_parser("watch")
    watch_parser.add_argument("builds", type=json.loads)
    args = parser.parse_args()
    client = Client.create_from_config_file()
    if args.command == "submit":
        submit(client, args)
    else:
        watch(client, args.builds)


if __name__ == "__main__":
    main()
