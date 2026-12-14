#!/usr/bin/env python3
"""Self-test for kernel-candidate.sh classify: a failed `cargo test` run is
reported as "source-contract pins only" (exit 0) only when Cargo's final
failure summary lists exactly its count of targets and every one is exactly
`-p saiai --test saiai_source_contract`; anything else keeps the failure."""

from __future__ import annotations

import os
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SCRIPT = ROOT / "scripts/saiai-cli/kernel-candidate.sh"

PIN = "-p saiai --test saiai_source_contract"
PIN_RUN = """\
     Running tests/saiai_source_contract.rs (target/debug/deps/saiai_source_contract-0)

running 2 tests
test pinned_call_site ... FAILED
test something_else ... ok

failures:

---- pinned_call_site stdout ----

thread 'pinned_call_site' panicked at tests/saiai_source_contract.rs:1:1:
fn app_config_dir disappeared from lib.rs

failures:
    pinned_call_site

test result: FAILED. 1 passed; 1 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.01s

error: test failed, to rerun pass `-p saiai --test saiai_source_contract`
"""


def summary(count: int, *targets: str) -> str:
    plural = "target" if count == 1 else "targets"
    return f"error: {count} {plural} failed:\n" + "".join(f"    `{target}`\n" for target in targets)


# (name, log, expected exit status of classify)
CASES: list[tuple[str, str, int]] = [
    ("only the pin target", PIN_RUN + summary(1, PIN), 0),
    ("only the pin target, colored", PIN_RUN + "\x1b[1m\x1b[91merror\x1b[0m: 1 target failed:\n" + f"    `{PIN}`\n", 0),
    ("pin target and another target", PIN_RUN + summary(2, PIN, "-p saiai --test saiai_brand_contract"), 1),
    ("pin target and an unrecognized failure", PIN_RUN + summary(2, PIN) + "    something Cargo printed\n", 1),
    ("more targets counted than listed", PIN_RUN + summary(3, PIN, PIN), 1),
    ("summary missing (only the per-target line)", PIN_RUN, 1),
    ("build error, no summary", "error[E0425]: cannot find value `x`\nerror: could not compile `saiai`\n", 1),
    ("a name containing the pin target", PIN_RUN + summary(1, PIN + "_extra"), 1),
    ("the same name in another package", PIN_RUN + summary(1, "-p proxy-cli --test saiai_source_contract"), 1),
    ("the same name as a library target", PIN_RUN + summary(1, "-p saiai --lib saiai_source_contract"), 1),
    ("an earlier summary only counts if it is the last", summary(1, PIN) + PIN_RUN + summary(1, "-p saiai --lib"), 1),
    ("zero targets", PIN_RUN + summary(0), 1),
]


def main() -> int:
    failures = []
    with tempfile.TemporaryDirectory() as temp:
        for name, log, expected in CASES:
            path = Path(temp) / "test.log"
            path.write_text(log, encoding="utf-8")
            out = Path(temp) / name.replace(" ", "-")
            result = subprocess.run(
                ["bash", str(SCRIPT), "classify", str(path)],
                env={**os.environ, "KERNEL_CANDIDATE_OUT": str(out)},
                capture_output=True,
                text=True,
            )
            if result.returncode != expected:
                failures.append(f"{name}: exit {result.returncode}, expected {expected}\n{result.stdout}{result.stderr}")
            elif expected == 0:
                report = (out / "source-pins.md").read_text(encoding="utf-8")
                if "`pinned_call_site`" not in report or "disappeared from lib.rs" not in report:
                    failures.append(f"{name}: the pin report misses the failed test:\n{report}")
    for failure in failures:
        print(failure, file=sys.stderr)
    if failures:
        return 1
    print(f"kernel-candidate classify: {len(CASES)} cases passed")
    return 0


if __name__ == "__main__":
    sys.exit(main())
