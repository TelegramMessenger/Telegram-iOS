"""Reconcile the frozen macOS Rust line misses with the current Swift sources.

Run with --check to validate the inputs and compare the tracked CSV byte for
byte. Assertion references describe recorded evidence, with its scope in
evidence_kind and its remaining question in unresolved. Source mapping and
assertion evidence do not update the historical LLVM coverage measurement.
Line numbers in disposition reasons refer to the historical sources.
"""

import argparse
from collections import Counter
import csv
from dataclasses import dataclass
from difflib import SequenceMatcher
from functools import cache
import hashlib
import io
from pathlib import Path
import re
import subprocess

from reconcile import expand


ROADMAP = Path(__file__).resolve().parent
RUST = ROADMAP.parent
SOURCES = RUST.parent / "TelegramCore" / "Sources"
REFERENCE = "6e7316a65a86d12d545fa9186b83a8bedae25709"
REFERENCE_FILES = "submodules/TelegramCoreRust/Roadmap/files.csv"
SOURCE_PREFIX = "submodules/TelegramCore/Sources/"
FROZEN = {
    "rust-gaps.csv": "3ba6a4c6f9c5cb482d1c9d8f610e33e4e3b868f75a32c7737360e86ece107609",
    "unreachable.csv": "5e60f6cea064a1d5170a3daf086df7d3f1c956e4650e870c166b2ba48f581600",
    "review.csv": "81fbc42ef1f1f8bffd2acd5cc750058e5a837811d7643faf1a6bd2d9bc79d425",
}
OUTPUT = ROADMAP / "current-gaps.csv"
FIELDS = (
    "packet", "source", "kind", "historical_line", "historical_source_sha256",
    "current_line", "current_source_sha256", "mapping", "current_line_text",
    "disposition_source", "disposition", "reason", "evidence_kind",
    "assertion_references", "evidence_source", "unresolved",
)


@dataclass(frozen=True)
class Source:
    packet: str
    lines: int
    sha256: str


@dataclass(frozen=True)
class Evidence:
    kind: str
    assertions: tuple[str, ...]
    source: str
    unresolved: str


OMITTED = {
    "ApiUtils/EncryptedMediaResource.swift": (
        "protocol-only", "Declares a decryption protocol without a method body.",
        Evidence("conformer", (
            "secureid_files::a_secure_file_resource_describes_its_location_and_decrypts_with_the_access_context",
        ), "RESULTS.md#files-with-no-macos-counters", "Other conformers remain unaudited."),
    ),
    "MacOS/GroupReturnAndLeft.swift": ("empty", "Contains only whitespace.", None),
    "State/Sync/DifferenceOutcome.swift": (
        "enum-cases-only", "Declares six outcome cases without executable bodies.",
        Evidence("consumer", (
            "core_exec::slices_are_continued_and_channels_too_long_are_recorded_as_owed_and_reset",
            "z3a_state_mgr::fetch_difference_handles_consecutive_too_long_auth_key_duplicated_and_slice_race",
        ), "RESULTS.md#files-with-no-macos-counters", "Full outcome coverage across consumers remains open."),
    ),
    "SyncCore/SyncCore_TelegramMediaResource.swift": (
        "protocol-only", "Declares a protocol inheriting the media and coding protocols.",
        Evidence("conformer", (
            "codec_resources::cloud_resources_round_trip_and_compare_every_identity_field",
        ), "tests/linked/codec_resources.rs", "Serialization and equality across all conformers remain open."),
    ),
    "TelegramEngine/Messages/FeedHistory.swift": ("empty", "Contains only whitespace.", None),
    "TelegramEngine/Peers/OpaqueChatState.swift": (
        "protocol-only", "Declares a Codable protocol and an equality requirement without a method body.",
        Evidence("source-only", (), "RESULTS.md#files-with-no-macos-counters",
                 "Conformer serialization and equality still need direct assertion evidence."),
    ),
    "TelegramEngine/Stickers/InlineStickers.swift": ("imports-only", "Contains only imports.", None),
    "TelegramEngine/Utils/TempBox.swift": (
        "aliases-only", "Exposes Postbox types through aliases.",
        Evidence("consumer", ("enginemore_storage::buffered_fetch_delivers_one_temporary_file",),
                 "RESULTS.md#files-with-no-macos-counters", "Other file and directory consumers remain unaudited."),
    ),
    "Utils/StringFormat.swift": ("imports-only", "Contains only imports.", None),
}


def need(condition, message):
    if not condition:
        raise ValueError(message)


def sha256(data):
    return hashlib.sha256(data).hexdigest()


def git(*args):
    return subprocess.check_output(["git", "-C", str(RUST), *args])


def csv_rows(data, name):
    reader = csv.DictReader(io.StringIO(data.decode("utf-8"), newline=""), strict=True)
    need(reader.fieldnames and len(reader.fieldnames) == len(set(reader.fieldnames)),
         f"Invalid header in {name}")
    for row in reader:
        need(None not in row and None not in row.values(), f"Malformed row in {name}:{reader.line_num}")
        yield row


def frozen_rows(name):
    data = (ROADMAP / name).read_bytes()
    need(sha256(data) == FROZEN[name], f"Frozen input changed: {name}")
    return csv_rows(data, name)


def source_manifest(data):
    sources = {}
    for row in csv_rows(data, "files.csv"):
        if row["lane"] != "contract":
            continue
        path = row["path"].removeprefix("Sources/")
        need(row["path"] == "Sources/" + path and path.endswith(".swift") and path not in sources,
             f"Invalid or duplicate source manifest entry: {path}")
        sources[path] = Source(row["packet"], int(row["lines"]), row["sha256"])
    return sources


def checked_lines(data, source, label):
    lines = data.decode("utf-8").splitlines()
    need(sha256(data) == source.sha256 and len(lines) == source.lines, f"Source manifest mismatch: {label}")
    return lines


def history(sources):
    seen = set()
    misses = []
    omitted = set()
    hits = total = 0
    for row in frozen_rows("rust-gaps.csv"):
        path = row["source"]
        source = sources[path]
        need(path not in seen and row["packet"] == source.packet, f"Duplicate source or packet mismatch: {path}")
        seen.add(path)
        if row["status"] == "omitted":
            need(all(not row[key] for key in ("lines", "rust_hits", "remaining", "missing_ranges")),
                 f"Unexpected counters on omitted source: {path}")
            omitted.add(path)
            continue
        size, covered, remaining = (int(row[key]) for key in ("lines", "rust_hits", "remaining"))
        numbers = list(expand(row["missing_ranges"]))
        need(0 < size <= source.lines and 0 <= covered <= size and remaining == size - covered
             and remaining == len(numbers) == len(set(numbers))
             and max(numbers, default=0) <= source.lines and row["status"] == ("partial" if remaining else "all lines"),
             f"Invalid historical line accounting: {path}")
        misses.extend((path, line) for line in numbers)
        hits += covered
        total += size
    need(seen == sources.keys() and len(seen) == 865 and len(seen - omitted) == 856
         and (hits, total, len(misses)) == (201534, 203597, 2063) and omitted == OMITTED.keys(),
         "Historical source or counter totals changed")
    return misses, omitted


def dispositions(sources, misses):
    catalog = {}
    for name in ("unreachable.csv", "review.csv"):
        for row in frozen_rows(name):
            path = row["path"]
            if name == "unreachable.csv":
                numbers = list(range(int(row["first"]), int(row["last"]) + 1))
                need(len(numbers) == int(row["lines"]) > 0, f"Invalid disposition range: {row}")
            else:
                numbers = list(expand(row["ranges"]))
            for line in numbers:
                key = path, line
                need(key not in catalog and 0 < line <= sources[path].lines and row["reason"].strip(),
                     f"Invalid or duplicate disposition: {path}:{line}")
                catalog[key] = (name, row)
    need(all(key in catalog for key in misses), "A historical miss lacks a disposition")
    need(Counter(catalog[key][0] for key in misses) == {"unreachable.csv": 1967, "review.csv": 96},
         "Historical disposition totals changed")
    return catalog


def current_sources(historical, current):
    tracked = set(git("-C", str(SOURCES), "ls-files", "-z", "--", "*.swift").decode().rstrip("\0").split("\0"))
    need(current.keys() == tracked == historical.keys(), "Current, historical, and tracked source lists disagree")
    mappings = {}
    for path, source in current.items():
        before = historical[path]
        need(source.packet == before.packet, f"Current packet changed: {path}")
        lines = checked_lines((SOURCES / path).read_bytes(), source, path)
        if source.sha256 == before.sha256:
            mappings[path] = ("identical", lines, None)
            continue
        old = checked_lines(git("show", f"{REFERENCE}:{SOURCE_PREFIX}{path}"), before, f"historical {path}")
        old_text = "\n" + "\n".join(old) + "\n"
        current_text = "\n" + "\n".join(lines) + "\n"
        exact = {}
        for historical_start, current_start, length in SequenceMatcher(None, old, lines, autojunk=False).get_matching_blocks():
            if length:
                block = "\n" + "\n".join(old[historical_start:historical_start + length]) + "\n"
                if old_text.find(block) == old_text.rfind(block) and current_text.find(block) == current_text.rfind(block):
                    exact.update((historical_start + index + 1, current_start + index + 1) for index in range(length))
        mappings[path] = ("changed-source", lines, exact)
    return mappings


@cache
def assertion_source(test):
    module, _, function = test.partition("::")
    if module == "stream":
        path = RUST / "tests" / "transcription.rs"
    else:
        path = RUST / "tests" / "linked" / f"{module}.rs"
        linked = (RUST / "tests" / "linked.rs").read_text(encoding="utf-8")
        need(re.search(rf"(?m)^mod {re.escape(module)};", linked), f"Unknown linked test module: {module}")
    need(function and re.search(rf"(?m)^\s*fn {re.escape(function)}\(", path.read_text(encoding="utf-8")),
         f"Missing assertion reference: {test}")


def line_evidence(path, line, disposition_name, row):
    category = row["category"]
    if (path, line) == ("Network/MultiplexedRequestManager.swift", 404):
        return "released-self", Evidence(
            "adjacent", (
                "netmore_manager::idle_worker_expires_while_a_busy_target_retains_its_worker",
                "netmore_manager::idle_timers_arm_on_completion_and_cancellation_and_dispose_on_reuse_and_release",
            ), "RESULTS.md#execution-evidence | tests/linked/netmore_manager.rs",
            "The recorded expiry keeps the manager alive. The lifecycle assertion checks disposal on release. "
            "A timer callback delivered after release remains unobserved.")
    if category == "legacy-events":
        return category, Evidence("platform-assertion-and-historical-simulator-hit", (row["test"],),
                                  "RESULTS.md#disposition-of-the-previous-2085-misses",
                                  "Current line execution and independent branch sensitivity remain unmeasured.")
    if (path, line) == ("TelegramEngine/Messages/StoryListContext.swift", 532):
        return category, Evidence("assertion-and-historical-macos-hit", (row["test"],),
                                  "concurrency.md#subscription-owner-lifetime | story-reaction-fix.csv",
                                  "Current line counter and other owner-release orderings remain unmeasured.")
    if disposition_name == "review.csv":
        return category, Evidence("adjacent", (row["test"],), "review.csv",
                                  "The listed assertion does not isolate this outcome.")
    return category, Evidence("source-only", (), disposition_name,
                              "Historical reachability rationale awaits an independent witness or proof.")


def render():
    old = source_manifest(git("show", f"{REFERENCE}:{REFERENCE_FILES}"))
    current = source_manifest((ROADMAP / "files.csv").read_bytes())
    misses, omitted = history(old)
    catalog = dispositions(old, misses)
    mappings = current_sources(old, current)
    output = io.StringIO(newline="")
    writer = csv.writer(output, lineterminator="\n")
    writer.writerow(FIELDS)
    counts = Counter()
    for path, line in sorted(misses + [(path, 0) for path in omitted]):
        mapping, lines, exact = mappings[path]
        current_line = ""
        text = ""
        if line:
            kind = "historical-miss"
            current_line = line if exact is None else exact.get(line, "")
            mapping = "unresolved" if not current_line else ("shifted" if current_line != line else mapping)
            text = lines[current_line - 1].strip() if current_line else ""
            origin, row = catalog[path, line]
            category, evidence = line_evidence(path, line, origin, row)
            reason = row["reason"]
        else:
            kind = "historical-omission"
            need(mapping == "identical", f"Changed omitted source requires manual review: {path}")
            origin = "RESULTS.md#files-with-no-macos-counters"
            category, reason, evidence = OMITTED[path]
            evidence = evidence or Evidence("source-only", (), origin, "")
        for assertion in evidence.assertions:
            assertion_source(assertion)
        unresolved = evidence.unresolved
        if mapping == "unresolved":
            unresolved = f"Historical line has no exact current mapping. {unresolved}".strip()
        writer.writerow((old[path].packet, path, kind, line or "", old[path].sha256,
                         current_line, current[path].sha256, mapping, text, origin, category, reason,
                         evidence.kind, " | ".join(evidence.assertions), evidence.source, unresolved))
        counts[mapping] += 1
    return output.getvalue().encode("utf-8"), counts


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true", help="Fail if the inventory is missing or stale without writing it.")
    args = parser.parse_args()
    try:
        data, counts = render()
        if args.check:
            need(OUTPUT.is_file() and OUTPUT.read_bytes() == data, "current-gaps.csv is missing or stale; regenerate it")
            need(not counts["unresolved"], f"{counts['unresolved']} historical line mappings require review")
        else:
            OUTPUT.write_bytes(data)
        summary = ", ".join(f"{count} {name}" for name, count in sorted(counts.items()))
        print(f"2,063 historical misses and nine omitted files reconciled ({summary}).")
    except (OSError, ValueError, KeyError, csv.Error, subprocess.CalledProcessError) as error:
        parser.exit(1, f"Gap inventory: {error}\n")


if __name__ == "__main__":
    main()
