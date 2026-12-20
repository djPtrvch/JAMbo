#!/usr/bin/env python3
"""Register and package an already published JAMbo application revision."""

import argparse
import io
import os
from pathlib import Path
import re
import subprocess
import tempfile
import zipfile


SWIFT = "refs/heads/swift"
PREFIX = "JAMbo-swift/"
MANIFEST = PREFIX + "ios/JAMbo.swiftpm/Package.swift"
SECTION = "## Реестр выдачи"


def git(*args, **kwargs):
    return subprocess.check_output(["git", *args], **kwargs)


def fetch(branch):
    # FETCH_HEAD is shared by worktrees. Use the SHA advertised by the server.
    sha = git("ls-remote", "--exit-code", "origin", branch).decode().split()[0]
    git("fetch", "--no-tags", "--no-write-fetch-head", "origin", sha)
    return sha


def read(commit, path):
    return git("show", f"{commit}:{path}")


def registry(handoff, revision, branch, status):
    before, section = handoff.split(SECTION + "\n", 1)
    ledger, after = section.split("\n## ", 1)
    rows = re.findall(
        r"^\| `0\.([1-9][0-9]*)` \| `([^\x60]+)` \| `([a-f0-9]{40})` \| (.+) \|$",
        ledger, re.MULTILINE,
    )
    numbers = [int(number) for number, _, _, _ in rows]
    revisions = [sha for _, _, sha, _ in rows]
    if (
        not numbers or min(numbers) != 1 or len(set(revisions)) != len(rows)
        or sorted(n for n in numbers if n > 1) != list(range(2, max(numbers) + 1))
        or len(rows) != sum(line.startswith("| `") for line in ledger.splitlines())
    ):
        raise ValueError("Invalid release registry in origin/swift:HANDOFF.md")
    if revision in revisions:
        return numbers[revisions.index(revision)], handoff
    number = max(numbers) + 1
    row = f"| `0.{number}` | `{branch}` | `{revision}` | {status} |"
    updated = f"{before}{SECTION}\n{ledger.rstrip()}\n{row}\n\n## {after}"
    return number, updated


def package(revision, central, handoff, number, destination):
    archive = git("archive", "--format=zip", f"--prefix={PREFIX}", revision)
    with zipfile.ZipFile(io.BytesIO(archive)) as source:
        manifest = source.read(MANIFEST)
        for key, value in ((b"displayVersion", f"0.{number}"), (b"bundleVersion", str(number))):
            field = rb'(\b' + key + rb':\s*")[0-9.]+(")'
            manifest, count = re.subn(
                field, lambda match: match[1] + value.encode() + match[2], manifest
            )
            if count != 1:
                raise ValueError(f"Expected one {key.decode()} in {MANIFEST}")

        replacements = {
            MANIFEST: manifest,
            PREFIX + "AGENTS.md": read(central, "AGENTS.md"),
            PREFIX + "HANDOFF.md": handoff.encode(),
            PREFIX + "docs/TECHNICAL.md": read(central, "docs/TECHNICAL.md"),
        }
        with zipfile.ZipFile(destination, "w", compression=zipfile.ZIP_DEFLATED) as result:
            result.comment = source.comment
            for entry in source.infolist():
                if set(entry.filename.split("/")) & {"CLAUDE.md", ".claude"}:
                    continue
                if entry.filename in replacements:
                    result.writestr(entry, replacements.pop(entry.filename))
                else:
                    result.writestr(entry, source.read(entry))
            for path, content in replacements.items():
                result.writestr(path, content)
    with zipfile.ZipFile(destination) as result:
        if result.testzip() is not None or result.read(MANIFEST) != manifest:
            raise ValueError("ZIP verification failed")


def handoff_commit(central, handoff, number, index):
    env = dict(os.environ, GIT_INDEX_FILE=str(index))
    git("read-tree", central, env=env)
    blob = git("hash-object", "-w", "--stdin", input=handoff.encode()).decode().strip()
    git("update-index", "--cacheinfo", f"100644,{blob},HANDOFF.md", env=env)
    tree = git("write-tree", env=env).decode().strip()
    return git("commit-tree", tree, "-p", central, "-m", f"Register JAMbo 0.{number}").decode().strip()


def release(branch, revision, status):
    branch_ref = f"refs/heads/{branch}"
    git("check-ref-format", branch_ref)
    if not re.fullmatch(r"[a-f0-9]{40}", revision):
        raise ValueError("Supply the full application commit SHA")
    if not status.strip() or any(char in status for char in "|\r\n"):
        raise ValueError("Supply a nonempty, single-line check status without pipes")
    published = fetch(branch_ref)
    git("merge-base", "--is-ancestor", revision, published)
    with tempfile.TemporaryDirectory(prefix=".jambo-release-", dir=Path.cwd()) as scratch:
        scratch = Path(scratch)
        staged = scratch / "archive.zip"
        for _ in range(5):
            central = fetch(SWIFT)
            original = read(central, "HANDOFF.md").decode()
            number, handoff = registry(original, revision, branch, status)
            destination = Path(f"JAMbo-0.{number}.zip")
            package(revision, central, handoff, number, staged)
            if handoff != original:
                commit = handoff_commit(central, handoff, number, scratch / "index")
                try:
                    git("push", "origin", f"{commit}:{SWIFT}")
                except subprocess.CalledProcessError:
                    if fetch(SWIFT) == central:
                        raise
                    continue
                # Verify the registration is still in the published swift history.
                git("merge-base", "--is-ancestor", commit, fetch(SWIFT))
            staged.replace(destination)
            print(f"JAMbo 0.{number} · {branch} · {revision} · {destination}")
            return
    raise ValueError("origin/swift kept advancing. Retry with the same application SHA.")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("branch", help="published application branch")
    parser.add_argument("sha", help="full application commit SHA")
    parser.add_argument("status", help="checks performed and outstanding")
    args = parser.parse_args()
    try:
        release(args.branch, args.sha, args.status)
    except (ValueError, OSError, subprocess.CalledProcessError, zipfile.BadZipFile) as error:
        parser.exit(1, f"{error}\n")


if __name__ == "__main__":
    main()
