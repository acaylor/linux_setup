#!/usr/bin/env python3
"""Clear rebuildable build caches from a source tree.

    ./clean-build-caches.py [ROOT]           dry run: list what would go
    ./clean-build-caches.py --apply [ROOT]   delete it

ROOT defaults to ~/sourcecode. A directory is removed only when it can be
rebuilt from what stays behind:

- Dependency and build output next to the manifest that rebuilds it:
  node_modules (package.json), target (Cargo.toml, pom.xml), a virtualenv
  (requirements*.txt, pyproject.toml, setup.py, Pipfile, uv.lock; any
  directory with a pyvenv.cfg counts as a virtualenv, whatever its name), ...
- Python tool caches anywhere (__pycache__, .pytest_cache, ...).
- Ambiguous names (build, dist, bin, vendor, .cache, ...) only inside a git
  repository, only when git reports them ignored, and only next to a matching
  build manifest. Outside git there is no way to tell them from source.
- .terraform: only providers/ and modules/. The backend file, workspace marker
  and anything else under .terraform (state backups included) stay.

Every candidate is skipped if it is a symlink, holds a tracked file or a nested
repository, or contains Terraform state or tfvars. Ambiguous names are also
skipped if they hold .env files, keys or databases.
"""

from __future__ import annotations

import argparse
import fnmatch
import os
import shutil
import stat
import subprocess
import sys
from collections import defaultdict
from pathlib import Path

NODE = ("package.json",)
PYTHON = (
    "requirements*.txt",
    "requirements*.in",
    "pyproject.toml",
    "setup.py",
    "setup.cfg",
    "Pipfile",
    "uv.lock",
    "poetry.lock",
)
BUILD_MANIFESTS = (
    NODE
    + PYTHON
    + (
        "Cargo.toml",
        "pom.xml",
        "build.gradle*",
        "settings.gradle*",
        "go.mod",
        "CMakeLists.txt",
        "Makefile",
        "meson.build",
        "*.csproj",
        "*.sln",
        "composer.json",
        "Gemfile",
        "Package.swift",
        "hugo.toml",
        "config.toml",
    )
)

# name -> (manifests required next to it, or None for "always")
SAFE = {
    "node_modules": NODE,
    ".next": NODE,
    ".nuxt": NODE,
    ".svelte-kit": NODE,
    ".turbo": NODE,
    ".parcel-cache": NODE,
    ".angular": NODE,
    ".expo": NODE,
    ".pnpm-store": NODE,
    "target": ("Cargo.toml", "pom.xml", "build.sbt"),
    ".gradle": ("build.gradle*", "settings.gradle*"),
    "__pycache__": None,
    ".pytest_cache": None,
    ".mypy_cache": None,
    ".ruff_cache": None,
    ".tox": PYTHON,
    ".nox": PYTHON,
    ".eggs": PYTHON,
    ".zig-cache": ("build.zig",),
    "zig-cache": ("build.zig",),
    "zig-out": ("build.zig",),
}

# Only when git says ignored and a build manifest sits next to them.
AMBIGUOUS = {
    "build": BUILD_MANIFESTS,
    "dist": BUILD_MANIFESTS,
    "out": BUILD_MANIFESTS,
    "coverage": BUILD_MANIFESTS,
    ".cache": BUILD_MANIFESTS,
    ".build": ("Package.swift",),
    "bin": ("go.mod", "*.csproj", "Cargo.toml", "Makefile"),
    "obj": ("*.csproj", "*.sln"),
    "vendor": ("go.mod", "composer.json", "Gemfile"),
    "public": ("hugo.toml", "config.toml"),
    "resources": ("hugo.toml",),
}

TERRAFORM_CACHES = ("providers", "modules")

NEVER = ("*.tfstate", "*.tfstate.*", "*.tfvars", "*.tfvars.json", "terraform.tfstate.d")
NEVER_AMBIGUOUS = NEVER + (
    ".env",
    ".env.*",
    "*.pem",
    "*.key",
    "id_rsa*",
    "id_ed25519*",
    "secrets*.yml",
    "secrets*.yaml",
    "*.sqlite",
    "*.sqlite3",
    "*.db",
    "*.kdbx",
)


def has_manifest(parent: Path, patterns) -> bool:
    try:
        names = os.listdir(parent)
    except OSError:
        return False
    return any(fnmatch.fnmatch(n, p) for n in names for p in patterns)


def scan(path: Path, never) -> tuple[int, str | None]:
    """Return (bytes, reason to keep) for a candidate, without following links."""
    total = 0
    for dirpath, dirnames, filenames in os.walk(path):
        for name in dirnames + filenames:
            if name == ".git":
                return total, "contains a git repository"
            if any(fnmatch.fnmatch(name, p) for p in never):
                return total, f"contains {name}"
        for name in filenames:
            try:
                total += os.lstat(os.path.join(dirpath, name)).st_blocks * 512
            except OSError:
                pass
    return total, None


class Repos:
    """Answers git questions for the repository that contains a path."""

    @staticmethod
    def git(repo: Path, *args) -> subprocess.CompletedProcess:
        return subprocess.run(
            ["git", "-C", str(repo), *args],
            capture_output=True,
            text=True,
            check=False,
        )

    def tracked(self, repo: Path, path: Path) -> bool:
        out = self.git(repo, "ls-files", "-z", "--", str(path.relative_to(repo)))
        return bool(out.stdout)

    def ignored(self, repo: Path, path: Path) -> bool:
        return (
            self.git(
                repo, "check-ignore", "-q", "--", str(path.relative_to(repo))
            ).returncode
            == 0
        )


def find(root: Path):
    """Yield (path, rule, never-patterns) candidates and (path, reason) skips."""
    repos = Repos()
    stack = [(root, None)]
    while stack:
        here, repo = stack.pop()
        try:
            entries = sorted(os.scandir(here), key=lambda e: e.name)
        except OSError as err:
            yield "skip", here, f"unreadable: {err.strerror}"
            continue
        if any(e.name == ".git" for e in entries):
            repo = here
        for entry in entries:
            if not entry.is_dir(follow_symlinks=False) or entry.name == ".git":
                continue
            path = Path(entry.path)
            name = entry.name
            rule = None
            never = NEVER
            if name in SAFE:
                need = SAFE[name]
                if need is None or has_manifest(here, need):
                    rule = name
                else:
                    yield "skip", path, f"no {' / '.join(need)} next to it"
                    continue
            elif (path / "pyvenv.cfg").is_file():
                if has_manifest(here, PYTHON):
                    rule = "virtualenv"
                else:
                    yield (
                        "skip",
                        path,
                        "virtualenv without requirements or pyproject next to it",
                    )
                    continue
            elif name == ".terraform":
                for sub in TERRAFORM_CACHES:
                    target = path / sub
                    if target.is_dir() and not target.is_symlink():
                        yield "candidate", target, f".terraform/{sub}", repo, NEVER
                continue
            elif name in AMBIGUOUS and has_manifest(here, AMBIGUOUS[name]):
                if repo is None:
                    yield "skip", path, f"{name}/ outside a git repository"
                elif not repos.ignored(repo, path):
                    pass  # not ignored: treat as source and descend
                else:
                    rule = name
                    never = NEVER_AMBIGUOUS
            if rule:
                yield "candidate", path, rule, repo, never
            else:
                stack.append((path, repo))


def remove(path: Path) -> None:
    """rmtree that also clears read-only files (Go and some npm packages)."""

    def retry(func, p, _exc):
        os.chmod(os.path.dirname(p), stat.S_IRWXU)
        if not os.path.islink(p):
            os.chmod(p, stat.S_IRWXU)
        func(p)

    if sys.version_info >= (3, 12):
        shutil.rmtree(path, onexc=retry)
    else:
        shutil.rmtree(path, onerror=retry)


def human(n: float) -> str:
    for unit in ("B", "KB", "MB", "GB"):
        if n < 1024:
            return f"{n:.1f} {unit}"
        n /= 1024
    return f"{n:.1f} TB"


def main() -> int:
    parser = argparse.ArgumentParser(
        description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter
    )
    parser.add_argument("root", nargs="?", default=os.path.expanduser("~/sourcecode"))
    parser.add_argument(
        "--apply", action="store_true", help="delete (default: dry run)"
    )
    parser.add_argument(
        "--list", action="store_true", help="print every candidate, not just totals"
    )
    args = parser.parse_args()
    root = Path(args.root).resolve()
    if not root.is_dir():
        print(f"not a directory: {root}", file=sys.stderr)
        return 2

    repos = Repos()
    by_rule: dict[str, list] = defaultdict(list)
    skipped: list[tuple[Path, str]] = []
    for item in find(root):
        if item[0] == "skip":
            skipped.append((item[1], item[2]))
            continue
        _, path, rule, repo, never = item
        if path.is_symlink():
            skipped.append((path, "symlink"))
            continue
        if repo is not None and repos.tracked(repo, path):
            skipped.append((path, "holds tracked files"))
            continue
        size, keep = scan(path, never)
        if keep:
            skipped.append((path, keep))
            continue
        by_rule[rule].append((path, size))

    total = 0
    verb = "Removed" if args.apply else "Would remove"
    for rule, items in sorted(
        by_rule.items(), key=lambda kv: -sum(s for _, s in kv[1])
    ):
        size = sum(s for _, s in items)
        total += size
        print(f"{human(size):>10}  {len(items):5d}  {rule}")
        if args.list:
            for path, s in sorted(items, key=lambda x: -x[1]):
                print(f"{'':12}{human(s):>10}  {path.relative_to(root)}")
    print(
        f"{verb} {human(total)} in {sum(len(v) for v in by_rule.values())} directories under {root}"
    )

    if skipped:
        print(f"\nKept {len(skipped)} cache-like directories:")
        for path, reason in sorted(skipped):
            print(f"  {path.relative_to(root)}: {reason}")

    if args.apply:
        failed = 0
        for items in by_rule.values():
            for path, _ in items:
                try:
                    remove(path)
                except OSError as err:
                    failed += 1
                    print(f"failed: {path}: {err}", file=sys.stderr)
        return 1 if failed else 0
    print("\nDry run: nothing was deleted. Re-run with --apply to delete.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
