#!/usr/bin/env python3
"""The SAIAI program is built without the kernel's management page.

AITP 0.2 (the kernel, package `proxy-cli`) has a Cargo feature `ui`, on by
default: AITP's local management page (`aitp ui`) and its embedded page
bytes. SAIAI depends on the kernel with `default-features = false`, but
Cargo unifies features across the packages of one invocation: building the
kernel package too (`--workspace`, or a bare `cargo build` while the kernel
was a default member) turns `ui` back on. The shipped program is built with
`-p saiai`; this script checks that this really leaves `ui` off.

  tree --target T [--target T ...]
      `cargo tree --locked -p saiai -e normal,build` for each target lists
      `proxy-cli` without `ui` or `default`. As a control, the same command
      for `-p proxy-cli` alone must list `ui` (the output does carry the
      feature list, so an empty list is not a format accident).
  binary [--run] [--expect-page] PATH
      PATH contains none of the page's markers (with --expect-page: all of
      them, the control on a build that has the page). With --run, `PATH ui`
      in a throwaway HOME exits non-zero with "Unknown command: ui" (the
      kernel also needs provider profiles, which SAIAI never turns on, for
      `ui`: the bytes are the check that tells the builds apart).

The markers are read from the kernel's page sources and must not occur in
any kernel source outside the page module, so a renamed marker fails here
instead of passing vacuously.
"""

from __future__ import annotations

import argparse
import os
import re
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
MANIFEST = ROOT / "tools/saiai-cli/Cargo.toml"
KERNEL = ROOT / "tools/saiai-cli/kernel"
PAGE_DIR = KERNEL / "src/ui"
# Page-only byte strings and the page file each comes from (embedded with
# include_bytes! by src/ui/assets.rs).
PAGE_MARKERS = (
    (b'<meta name="aitp-key" content="">', "src/ui/assets/index.html"),
    (b'meta[name="aitp-key"]', "src/ui/assets/app.js"),
)
FORBIDDEN_FEATURES = {"ui", "default"}
MIN_PROGRAM_BYTES = 1 << 20


class CheckError(Exception):
    pass


def require(condition: bool, message: str) -> None:
    if not condition:
        raise CheckError(message)


def page_markers() -> list[bytes]:
    """The markers, each present in its page file and in no kernel source
    outside the page module."""
    require(len(PAGE_MARKERS) >= 2, "the page markers are missing")
    for marker, source in PAGE_MARKERS:
        path = KERNEL / source
        require(path.is_file(), f"page source is missing: {path}")
        require(marker in path.read_bytes(), f"{source} no longer contains {marker.decode()!r}")
    for path in sorted((KERNEL / "src").rglob("*")):
        if not path.is_file() or PAGE_DIR in path.parents:
            continue
        data = path.read_bytes()
        for marker, _ in PAGE_MARKERS:
            require(marker not in data, f"{path.relative_to(KERNEL)} contains the page marker {marker.decode()!r}")
    return [marker for marker, _ in PAGE_MARKERS]


# One field separator Cargo never puts in a package id or a feature name: a
# path with `)` or spaces cannot shift the feature list.
TREE_FORMAT = "{p}\t{f}"
FEATURE_NAME = re.compile(r"[A-Za-z0-9_][A-Za-z0-9_+.-]*")


def proxy_cli_features(lines: list[str]) -> list[set[str]]:
    """The feature sets of every `proxy-cli` line of `cargo tree --prefix
    none -f '{p}\\t{f}'` output: `proxy-cli v0.2.1 (/path)<TAB>a,b`, a
    repeated node ending in ` (*)`."""
    found = []
    for line in lines:
        if not line.startswith("proxy-cli v"):
            continue
        fields = line.split("\t")
        require(len(fields) == 2, f"unexpected cargo tree line: {line!r}")
        features = fields[1].removesuffix(" (*)").removesuffix("(*)").strip()
        names = [feature for feature in features.split(",")] if features else []
        require(
            all(FEATURE_NAME.fullmatch(name) for name in names),
            f"unexpected feature list in cargo tree line: {line!r}",
        )
        found.append(set(names))
    return found


def cargo_tree(package: str, target: str) -> list[str]:
    command = [
        "cargo", "tree", "--locked", "--manifest-path", str(MANIFEST),
        "-p", package, "-e", "normal,build", "--target", target,
        "--prefix", "none", "-f", TREE_FORMAT,
    ]
    result = subprocess.run(command, capture_output=True, text=True)
    require(result.returncode == 0, f"{' '.join(command)} failed:\n{result.stderr}")
    return result.stdout.splitlines()


def check_tree(targets: list[str]) -> None:
    require(bool(targets), "tree needs at least one --target")
    for target in targets:
        saiai = proxy_cli_features(cargo_tree("saiai", target))
        require(bool(saiai), f"{target}: saiai does not depend on proxy-cli")
        for features in saiai:
            enabled = sorted(features & FORBIDDEN_FEATURES)
            require(not enabled, f"{target}: saiai builds proxy-cli with {enabled}")
        control = proxy_cli_features(cargo_tree("proxy-cli", target))
        require(
            bool(control) and all("ui" in features for features in control),
            f"{target}: control failed: proxy-cli alone does not list feature ui ({control})",
        )
        print(f"{target}: saiai builds proxy-cli with {sorted(set().union(*saiai)) or 'no features'}")


def run_ui(path: Path) -> None:
    with tempfile.TemporaryDirectory(prefix="saiai-no-ui-") as home:
        environment = {
            "HOME": home,
            "USERPROFILE": home,
            "PATH": os.environ.get("PATH", ""),
            "SAIAI_SKIP_START": "1",
        }
        for name in ("SYSTEMROOT", "WINDIR", "TEMP", "TMP", "TMPDIR"):
            if name in os.environ:
                environment[name] = os.environ[name]
        result = subprocess.run(
            [str(path.resolve()), "ui"], capture_output=True, text=True, env=environment, cwd=home, timeout=60
        )
    output = result.stdout + result.stderr
    require(result.returncode != 0, f"`{path} ui` exited 0:\n{output}")
    require("Unknown command: ui" in output, f"`{path} ui` is not an unknown command:\n{output}")


def check_binary(path: Path, run: bool, expect_page: bool) -> None:
    markers = page_markers()
    require(path.is_file(), f"program is missing: {path}")
    data = path.read_bytes()
    require(len(data) >= MIN_PROGRAM_BYTES, f"{path} is too small to be the program ({len(data)} bytes)")
    found = [marker.decode() for marker in markers if marker in data]
    if expect_page:
        require(len(found) == len(markers), f"control failed: {path} lacks page markers (found {found})")
        print(f"{path} carries the management page (control)")
        return
    require(not found, f"{path} carries the management page: {found}")
    if run:
        run_ui(path)
    print(f"{path} carries no management page" + (" and has no `ui` command" if run else ""))


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    commands = parser.add_subparsers(dest="command", required=True)
    tree = commands.add_parser("tree")
    tree.add_argument("--target", action="append", default=[])
    binary = commands.add_parser("binary")
    binary.add_argument("--run", action="store_true")
    binary.add_argument("--expect-page", action="store_true")
    binary.add_argument("path", type=Path)
    arguments = parser.parse_args()
    if arguments.command == "tree":
        check_tree(arguments.target)
    else:
        if arguments.run and arguments.expect_page:
            parser.error("--run and --expect-page exclude each other")
        check_binary(arguments.path, arguments.run, arguments.expect_page)
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except CheckError as error:
        print(f"management page check failed: {error}", file=sys.stderr)
        raise SystemExit(1) from error
