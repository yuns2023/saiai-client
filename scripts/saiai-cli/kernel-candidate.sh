#!/usr/bin/env bash
# Builds and tests this workspace (tools/saiai-cli) against a candidate AITP
# kernel commit instead of the pinned submodule, so a kernel change that
# breaks SAIAI shows up before the submodule moves. Used by
# .github/workflows/kernel-candidate.yml; nothing here moves the gitlink.
#
# usage: kernel-candidate.sh fetch <AITP branch, tag or commit> <directory>
#          fetches that ref of AITP anonymously into a new repository
#        kernel-candidate.sh place <AITP checkout>
#          only replaces tools/saiai-cli/kernel's content (`run` does it too)
#        kernel-candidate.sh run <AITP checkout>
#        kernel-candidate.sh report
#          prints the source-contract pin report of a run; exits 1 if any
#        kernel-candidate.sh classify <cargo test log>
#          exits 0 if only the source-contract target failed (tested by
#          test-kernel-candidate.py)
#
# Environment:
#   AITP_TEST_FOREIGN_NAMES  required by the kernel's tests (saiai)
#   KERNEL_CANDIDATE_OUT     where the pin report and a regenerated text
#                            golden are written (default: a new temporary
#                            directory; set it for `report`)
#
# `run` copies the committed tree of the AITP checkout's HEAD (git archive:
# no build output, no untracked file) over tools/saiai-cli/kernel, then
#   1. runs `cargo update --workspace` on tools/saiai-cli/Cargo.lock: it
#      moves the workspace's own entries (the proxy-cli version) and adds,
#      removes or replaces third-party packages only where the candidate's
#      requirements force it (a new dependency, a raised minimum version);
#      every third-party change is listed as a warning and in the summary;
#   2. compares the kernel's dependency closure in AITP's and this lock file
#      (check-kernel-submodule.py's check_locks; a warning: a dependency
#      change is made in AITP first, this lock follows on the bump);
#   3. runs scan-kernel-names.py over the candidate (fails);
#   4. `cargo test --locked --no-fail-fast --workspace`, without and with
#      the `contract` feature. The build and every test target must pass,
#      except `-p saiai --test saiai_source_contract` (that exact target, by
#      Cargo's final failure summary; see classify): it pins named kernel
#      functions, contract literals and the user-facing text (not which file
#      holds them), so renaming a pinned function or new user-facing text
#      fails it by design. Its failures go to the pin report, with a regenerated
#      brand_text_golden.txt, for `report`.
#
# The working tree is left modified (kernel content, Cargo.lock): run it in
# a CI checkout or a throwaway clone.
set -euo pipefail

die() {
  echo "::error::$*" >&2
  exit 1
}

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
AITP_URL="https://github.com/2742zdz/AITP"
KERNEL="tools/saiai-cli/kernel"
WORKSPACE="tools/saiai-cli"
PIN_TARGET="-p saiai --test saiai_source_contract"
PIN_TARGET_SOURCE="tests/saiai_source_contract.rs"

summary() {
  if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
    printf '%s\n' "$@" >> "$GITHUB_STEP_SUMMARY"
  fi
}

# The lines a failed frozen-text test printed after "rendered now:" (one
# JSON [file, text] pair per line) become the regenerated golden file.
regenerate_golden() {
  local log="$1" golden="$WORKSPACE/tests/data/brand_text_golden.txt"
  grep -q 'rendered now:$' "$log" || return 0
  [ ! -f "$OUT/brand_text_golden.txt" ] || return 0
  python3 - "$log" "$OUT/brand_text_golden.txt" <<'PY'
import json, sys
lines = open(sys.argv[1], encoding="utf-8", errors="replace").read().splitlines()
start = max(i for i, line in enumerate(lines) if line.endswith("rendered now:")) + 1
entries = []
for line in lines[start:]:
    try:
        entry = json.loads(line)
    except ValueError:
        break
    if not (isinstance(entry, list) and len(entry) == 2 and all(isinstance(x, str) for x in entry)):
        break
    entries.append(line)
with open(sys.argv[2], "w", encoding="utf-8", newline="\n") as handle:
    handle.write("\n".join(entries) + "\n")
print(f"regenerated text golden: {len(entries)} entries")
PY
  {
    echo "### Frozen brand text (\`brand_text_renders_the_frozen_saiai_bytes\`)"
    echo
    echo "New or moved user-facing kernel text changes \`$golden\`. If intended, on the"
    echo "gitlink bump replace it with \`brand_text_golden.txt\` from this run's"
    echo "\`kernel-candidate-pins\` artifact (the test's 'rendered now:' lines) and check the diff is"
    echo "only the new or moved text:"
    echo
    echo '```diff'
    diff -u --label "current $golden" --label "regenerated" "$ROOT/$golden" "$OUT/brand_text_golden.txt" || true
    echo '```'
    echo
  } >> "$OUT/source-pins.md"
}

# Decides whether a failed `cargo test --no-fail-fast` run failed only in
# the source-contract target. Only Cargo's final summary counts ("error: N
# target(s) failed:" followed by one rerun argument per target); exits 0 only
# if that summary is present, lists exactly N targets, and every one is
# exactly `-p saiai --test saiai_source_contract`. Anything else (no or an
# incomplete summary, another target, a build error) exits 1: the run keeps
# Cargo's failure. Appends the pin target's failed tests to the report.
cmd_classify() {
  local log="$1" label="$2"
  python3 - "$log" "$PIN_TARGET" "$PIN_TARGET_SOURCE" "$label" "$OUT/source-pins.md" <<'PY'
import re, sys
log, allowed, source, label, report = sys.argv[1:6]
ansi = re.compile(r"\x1b\[[0-9;]*[A-Za-z]")
lines = [ansi.sub("", line) for line in open(log, encoding="utf-8", errors="replace").read().splitlines()]
starts = [i for i, line in enumerate(lines) if re.fullmatch(r"error: \d+ targets? failed:", line)]
if not starts:
    print(f"failed targets ({label}): Cargo's failure summary is missing; keeping the failure")
    sys.exit(1)
start = starts[-1]
count = int(re.fullmatch(r"error: (\d+) targets? failed:", lines[start]).group(1))
targets = []
for line in lines[start + 1:]:
    match = re.fullmatch(r"    `([^`]+)`", line)
    if match is None:
        break
    targets.append(match.group(1))
if count < 1 or len(targets) != count:
    print(f"failed targets ({label}): Cargo reports {count}, the summary lists {targets}; keeping the failure")
    sys.exit(1)
others = [target for target in targets if target != allowed]
print(f"failed targets ({label}): {targets}; not the source-contract target: {others}")
# The pin target's failed tests and their panic messages (shortened).
body, current = [], None
for line in lines:
    running = re.match(r"\s+(?:Running (?:unittests )?|Doc-tests )(\S+)", line)
    if running:
        current = running.group(1)
        continue
    if current == source:
        body.append(line)
failed = [m.group(1) for l in body if (m := re.fullmatch(r"test (\S+) \.\.\. FAILED", l))]
if allowed in targets and failed:
    with open(report, "a", encoding="utf-8") as out:
        out.write(f"### Source-contract pins: `{source}` ({label})\n\n")
        out.write("Failed: " + ", ".join(f"`{name}`" for name in failed) + "\n\n```\n")
        for name in failed:
            try:
                at = body.index(f"---- {name} stdout ----")
            except ValueError:
                continue
            block = []
            for l in body[at + 1:]:
                if l.startswith("---- ") or l == "failures:":
                    break
                block.append(l)
            block = [l for l in block if l.strip()]
            if len(block) > 12:
                block = block[:12] + [f"... ({len(block) - 12} more lines)"]
            out.write(f"{name}:\n" + "\n".join("  " + l for l in block) + "\n")
        out.write("```\n\n")
sys.exit(1 if others else 0)
PY
}

# Runs the workspace tests. A failure confined to the source-contract target
# is reported in $OUT/source-pins.md and does not fail the run; a build
# failure or a failure of any other target does.
run_tests() {
  local label="$1"
  shift
  local log
  log="$(mktemp)"
  echo "::group::cargo test --locked --no-fail-fast --workspace $* ($label)"
  set +e
  cargo test --locked --no-fail-fast --manifest-path "$ROOT/$WORKSPACE/Cargo.toml" --workspace "$@" 2>&1 | tee "$log"
  local status="${PIPESTATUS[0]}"
  set -e
  echo "::endgroup::"
  local ran
  ran="$(grep -Eo '^test result: (ok|FAILED)\. [0-9]+ passed' "$log" | awk '{sum += $4} END {print sum + 0}')"
  if [ "$status" -eq 0 ]; then
    [ "$ran" -gt 0 ] || die "no test ran ($label)"
    echo "$ran test(s) passed ($label)"
    summary "- $label: $ran test(s) passed"
    return 0
  fi
  regenerate_golden "$log"
  if cmd_classify "$log" "$label"
  then
    echo "::warning::only the source-contract pins failed ($label); the build and the other $ran passing test(s) are fine"
    summary "- $label: build and behavior tests passed ($ran test(s)); source-contract pins failed (see the informational step)"
    PINS_FAILED=1
    return 0
  fi
  die "build or behavior tests failed against this kernel ($label); see the log above"
}

# Prints the pin report of a run and exits 1 when there is one (an
# informational step: it does not fail the job).
cmd_report() {
  local report="$OUT/source-pins.md"
  if [ ! -s "$report" ]; then
    echo "the source-contract pins hold for this kernel"
    return 0
  fi
  local intro="saiai_source_contract pins named kernel functions, contract literals and user-facing text. \
Renaming a pinned function, or new user-facing text, changes them by design; nothing here is \
a build or behavior failure (those fail the previous step). If the change is intended, update these \
pins (the found/left values below are what this kernel has now) and the text golden together with \
the gitlink bump."
  echo "::warning::source-contract pins need updating for this kernel (expected on kernel refactors and new text)"
  echo "$intro"
  echo
  cat "$report"
  summary "## Source-contract pins need updating (informational)" "" "$intro" ""
  if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then cat "$report" >> "$GITHUB_STEP_SUMMARY"; fi
  return 1
}

# A new repository holding the AITP ref, fetched without credentials.
cmd_fetch() {
  local ref="$1" dir="$2"
  [ ! -e "$dir" ] || die "$dir already exists"
  git init -q "$dir"
  GIT_TERMINAL_PROMPT=0 git -C "$dir" -c credential.helper= fetch -q --depth 1 --no-tags -- "$AITP_URL" "$ref" \
    || die "cannot fetch $ref from $AITP_URL"
  git -C "$dir" checkout -q --detach FETCH_HEAD
  git -C "$dir" log -1 --format="AITP $ref = %H (%cI) %s"
}

# The committed tree of the AITP checkout's HEAD replaces the submodule.
place_kernel() {
  local aitp="$1"
  rm -rf "${ROOT:?}/$KERNEL"
  mkdir -p "$ROOT/$KERNEL"
  git -C "$aitp" archive --format=tar HEAD | tar -x -C "$ROOT/$KERNEL"
}

cmd_run() {
  local aitp pinned candidate
  aitp="$(cd "$1" && pwd)"
  [ -n "${AITP_TEST_FOREIGN_NAMES:-}" ] || die "AITP_TEST_FOREIGN_NAMES is not set"
  pinned="$(git -C "$ROOT" ls-tree HEAD -- "$KERNEL" | awk '{print $3}')"
  candidate="$(git -C "$aitp" rev-parse HEAD)"
  echo "client commit: $(git -C "$ROOT" rev-parse HEAD)"
  echo "kernel pinned here: ${pinned:-none}"
  echo "kernel candidate: $candidate"
  summary "## Kernel candidate" "" \
    "- client commit: \`$(git -C "$ROOT" rev-parse HEAD)\`" \
    "- kernel pinned here: \`${pinned:-none}\`" \
    "- kernel candidate: \`$candidate\`"

  place_kernel "$aitp"

  # 1. Only the workspace's own lock entries move.
  cargo update --workspace --manifest-path "$ROOT/$WORKSPACE/Cargo.toml"
  echo "::group::Cargo.lock changes"
  git -C "$ROOT" diff --stat -- "$WORKSPACE/Cargo.lock"
  git -C "$ROOT" diff -- "$WORKSPACE/Cargo.lock"
  echo "::endgroup::"
  python3 - "$ROOT" "$WORKSPACE/Cargo.lock" <<'PY'
import re, subprocess, sys
root, path = sys.argv[1], sys.argv[2]
def packages(text):
    found = set()
    for block in text.split("[[package]]")[1:]:
        name = re.search(r'^name = "([^"]+)"', block, re.M).group(1)
        version = re.search(r'^version = "([^"]+)"', block, re.M).group(1)
        source = re.search(r'^source = "([^"]+)"', block, re.M)
        found.add((name, version, source.group(1) if source else None))
    return found
before = packages(subprocess.run(["git", "-C", root, "show", f"HEAD:{path}"], check=True,
                                 capture_output=True, text=True).stdout)
after = packages(open(f"{root}/{path}", encoding="utf-8").read())
local = sorted(f"{n} {v}" for n, v, s in after - before if s is None)
def third_party(found):
    versions = {}
    for n, v, s in found:
        if s is not None:
            versions.setdefault(n, set()).add(v)
    return versions
old, new = third_party(before), third_party(after)
changes = []
for name in sorted(set(old) | set(new)):
    gone, came = sorted(old.get(name, set()) - new.get(name, set())), sorted(new.get(name, set()) - old.get(name, set()))
    if gone and came:
        changes.append(f"{name} {', '.join(gone)} -> {', '.join(came)}")
    elif came:
        changes.append(f"{name} {', '.join(came)} (added)")
    elif gone:
        changes.append(f"{name} {', '.join(gone)} (removed)")
print(f"lock: workspace entries now {local or 'unchanged'}")
lines = [f"- lock, workspace entries: {', '.join(local) or 'unchanged'}"]
if changes:
    print("::warning::the candidate changes third-party packages in Cargo.lock: " + "; ".join(changes))
    lines.append("- lock, third-party packages changed by `cargo update --workspace`:")
    lines += [f"  - {change}" for change in changes]
else:
    lines.append("- lock, third-party packages: unchanged")
import os
if os.environ.get("GITHUB_STEP_SUMMARY"):
    with open(os.environ["GITHUB_STEP_SUMMARY"], "a", encoding="utf-8") as summary:
        summary.write("\n".join(lines) + "\n")
PY

  # 2. The kernel's dependency closure in both lock files (a warning).
  python3 - "$ROOT" "$ROOT/scripts/saiai-cli/check-kernel-submodule.py" <<'PY'
import importlib.util, pathlib, sys
sys.dont_write_bytecode = True
spec = importlib.util.spec_from_file_location("check_kernel_submodule", sys.argv[2])
checker = importlib.util.module_from_spec(spec)
spec.loader.exec_module(checker)
findings = checker.check_locks(pathlib.Path(sys.argv[1]))
for finding in findings:
    print(f"::warning::{finding}")
if not findings:
    print("lock: the kernel resolves to the same packages in AITP's and this lock file")
PY

  # 3. The name scan over the candidate.
  python3 "$ROOT/scripts/saiai-cli/scan-kernel-names.py" "$ROOT/$KERNEL" \
    || die "scan-kernel-names.py found SAIAI names in this kernel (findings above)"
  echo "name scan: clean"
  summary "- name scan: clean"

  # 4. The workspace tests.
  PINS_FAILED=0
  run_tests "workspace"
  run_tests "workspace, contract feature" --features contract
  if [ "$PINS_FAILED" -eq 1 ]; then
    echo "build and behavior tests passed; source-contract pins need updating (report: $OUT/source-pins.md)"
  fi
}

OUT="${KERNEL_CANDIDATE_OUT:-$(mktemp -d)}"
mkdir -p "$OUT"

case "${1:-}" in
  fetch)
    [ "$#" -eq 3 ] || die "usage: $0 fetch <AITP branch, tag or commit> <directory>"
    cmd_fetch "$2" "$3"
    ;;
  place)
    [ "$#" -eq 2 ] || die "usage: $0 place <AITP checkout>"
    place_kernel "$2"
    ;;
  run)
    [ "$#" -eq 2 ] || die "usage: $0 run <AITP checkout>"
    cmd_run "$2"
    ;;
  report)
    cmd_report
    ;;
  classify)
    [ "$#" -eq 2 ] || die "usage: $0 classify <cargo test log>"
    cmd_classify "$2" "classify"
    ;;
  *)
    die "usage: $0 fetch <ref> <directory> | place <AITP checkout> | run <AITP checkout> | report"
    ;;
esac
