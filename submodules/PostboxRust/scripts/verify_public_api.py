#!/usr/bin/env python3
"""Audit public API mappings for Postbox."""

import argparse
import csv
import re
import sys
from collections import Counter
from pathlib import Path

SUITE_ROOT = Path(__file__).resolve().parents[1]
POSTBOX_ROOT = SUITE_ROOT.parent / "Postbox"

DOMAIN_NAMES = {
    "D01": "Coding",
    "D02": "ValueBox and recovery",
    "D03": "Schema",
    "D04": "Transactions and subscriptions",
    "D05": "Holes and anchors",
    "D06": "Tag and derived indexes",
    "D07": "Read state and counters",
    "D08": "Chat list",
    "D09": "Queues",
    "D10": "Peers",
    "D11": "Media and files",
    "D12": "Stories",
    "D13": "Lists and cache",
    "D14": "History",
    "D15": "Utilities",
}

MODIFIERS = (
    r"(?:(?:final|indirect|convenience|required|override|mutating|nonmutating|"
    r"static|class|weak|unowned|lazy|dynamic|nonisolated|optional|consuming|borrowing)\s+)*"
)
ATTRS = r"(?:@[A-Za-z_]\w*(?:\([^)]*\))?\s*)*"
DECL_KEYWORDS = r"(struct|class|enum|protocol|actor|extension|func|var|let|init|subscript|typealias)"

PUBLIC_DECL_RE = re.compile(
    rf"^\s*{ATTRS}{MODIFIERS}(public|open)(?:\([^)]*\))?\s+{MODIFIERS}{DECL_KEYWORDS}\b(.*)"
)
MEMBER_DECL_RE = re.compile(
    rf"^\s*{ATTRS}{MODIFIERS}(?:(internal|private|fileprivate)(?:\([^)]*\))?\s+)?{MODIFIERS}{DECL_KEYWORDS}\b(.*)"
)
TYPE_KINDS = {"struct", "class", "enum", "protocol", "actor", "extension", "typealias"}
EXEC_KINDS = {"func", "init", "subscript"}
NO_OP_CASES = {
    ("Sources/Table.swift", 14, "Table.clearMemoryCache"): "noop_invariants.base_cache_clear_preserves_entries_and_silence",
    ("Sources/Table.swift", 17, "Table.ageMemoryCache"): "noop_invariants.base_cache_age_preserves_entries_and_silence",
    ("Sources/Table.swift", 28, "Table.beforeCommit"): "noop_invariants.base_before_commit_preserves_entries_and_silence",
    ("Sources/SqliteValueBox.swift", 750, "SqliteValueBox.beginStats"): "noop_invariants.begin_statistics_preserves_entries_and_silence",
    ("Sources/SqliteValueBox.swift", 753, "SqliteValueBox.endStats"): "noop_invariants.end_statistics_preserves_entries_and_silence",
}


def strip_comments_and_strings(text: str) -> str:
    """Replace Swift comments and string literals with spaces, preserving line numbers."""
    out: list[str] = []
    i = 0
    n = len(text)
    while i < n:
        c = text[i]
        if c == "/" and i + 1 < n and text[i + 1] == "/":
            while i < n and text[i] != "\n":
                out.append(" ")
                i += 1
        elif c == "/" and i + 1 < n and text[i + 1] == "*":
            depth = 1
            out.append("  ")
            i += 2
            while i < n and depth > 0:
                if text[i] == "/" and i + 1 < n and text[i + 1] == "*":
                    depth += 1
                    out.append("  ")
                    i += 2
                elif text[i] == "*" and i + 1 < n and text[i + 1] == "/":
                    depth -= 1
                    out.append("  ")
                    i += 2
                else:
                    out.append("\n" if text[i] == "\n" else " ")
                    i += 1
        elif c == '"':
            if text[i : i + 3] == '"""':
                out.append("   ")
                i += 3
                while i < n and text[i : i + 3] != '"""':
                    out.append("\n" if text[i] == "\n" else " ")
                    i += 1
                if i < n:
                    out.append("   ")
                    i += 3
            else:
                out.append(" ")
                i += 1
                while i < n and text[i] != '"' and text[i] != "\n":
                    if text[i] == "\\" and i + 1 < n:
                        out.append("  ")
                        i += 2
                    else:
                        out.append(" ")
                        i += 1
                if i < n and text[i] == '"':
                    out.append(" ")
                    i += 1
        else:
            out.append(c)
            i += 1
    return "".join(out)


def extract_symbol_name(kind: str, tail: str) -> str:
    tail = tail.strip()
    if kind in TYPE_KINDS:
        m = re.match(r"^([A-Za-z_][\w.]*)", tail)
        return m.group(1) if m else kind
    if kind == "func":
        m = re.match(r"^([A-Za-z_]\w*|[+\-*/=<>!&|^~.%?]+)", tail)
        return m.group(1) if m else "func"
    if kind in ("var", "let"):
        m = re.match(r"^([A-Za-z_]\w*)", tail)
        return m.group(1) if m else kind
    if kind == "init":
        if tail.startswith("?"):
            return "init?"
        if tail.startswith("!"):
            return "init!"
        return "init"
    if kind == "subscript":
        return "subscript"
    return kind


def find_decl_end_line(clean_lines: list[str], start_idx: int) -> tuple[int, bool]:
    """Return (1-based end_line, has_brace_body) for a declaration starting at start_idx."""
    b_depth = 0
    started = False
    for j in range(start_idx, len(clean_lines)):
        lj = clean_lines[j]
        if not started:
            if "{" in lj:
                started = True
                b_depth += lj.count("{") - lj.count("}")
                if b_depth <= 0:
                    return j + 1, True
            elif j > start_idx and (
                lj.strip() == ""
                or re.match(
                    r"^\s*(?:public|open|private|fileprivate|internal|override|static|func|var|let|init|case|\})",
                    lj,
                )
            ):
                return j, False
        else:
            b_depth += lj.count("{") - lj.count("}")
            if b_depth <= 0:
                return j + 1, True
    return len(clean_lines), started


def parse_swift_public_decls(rel_path: str, raw_text: str) -> list[dict]:
    clean = strip_comments_and_strings(raw_text)
    clean_lines = clean.splitlines()
    raw_lines = raw_text.splitlines()
    decls: list[dict] = []
    # Stack entries: (target_depth_inside_scope, kind, name, is_public_ext, is_protocol)
    scopes: list[tuple[int, str, str, bool, bool]] = []
    depth = 0

    for idx, line in enumerate(clean_lines):
        lineno = idx + 1
        in_pub_ext = bool(scopes and scopes[-1][3] and depth == scopes[-1][0])
        in_proto = bool(scopes and scopes[-1][4] and depth == scopes[-1][0])

        matched_kind = None
        matched_tail = None
        is_pub = False

        m_pub = PUBLIC_DECL_RE.match(line)
        if m_pub:
            matched_kind = m_pub.group(2)
            matched_tail = m_pub.group(3)
            is_pub = True
        elif in_pub_ext:
            m_mem = MEMBER_DECL_RE.match(line)
            if m_mem and not m_mem.group(1):
                matched_kind = m_mem.group(2)
                matched_tail = m_mem.group(3)
                is_pub = True

        open_braces = line.count("{")
        close_braces = line.count("}")

        if is_pub and matched_kind:
            name = extract_symbol_name(matched_kind, matched_tail)
            scope_prefix = ".".join(s[2] for s in scopes if s[2])
            symbol = f"{scope_prefix}.{name}" if scope_prefix else name
            end_line, has_body = find_decl_end_line(clean_lines, idx)

            is_computed_var = (
                matched_kind == "var"
                and has_body
                and not in_proto
                and not re.search(r"=\s*\{", line)
            )
            is_executable = (
                matched_kind in EXEC_KINDS or is_computed_var
            ) and not in_proto
            has_empty_body = False
            if is_executable and has_body:
                signature = "\n".join(clean_lines[idx:end_line])
                original = "\n".join(raw_lines[idx:end_line])
                has_empty_body = bool(re.fullmatch(r"\s*}\s*", original[signature.index("{") + 1:]))

            decls.append(
                {
                    "file": rel_path,
                    "line": lineno,
                    "end_line": end_line,
                    "kind": matched_kind,
                    "symbol": symbol,
                    "leaf": name,
                    "is_executable": is_executable,
                    "has_empty_body": has_empty_body,
                }
            )

            if matched_kind in ("struct", "class", "enum", "protocol", "actor", "extension") and open_braces > close_braces:
                scopes.append(
                    (
                        depth + open_braces - close_braces,
                        matched_kind,
                        name,
                        matched_kind == "extension",
                        matched_kind == "protocol",
                    )
                )
        else:
            m_mem = MEMBER_DECL_RE.match(line)
            if (
                m_mem
                and m_mem.group(2) in ("struct", "class", "enum", "protocol", "actor", "extension")
                and open_braces > close_braces
            ):
                name = extract_symbol_name(m_mem.group(2), m_mem.group(3))
                scopes.append(
                    (
                        depth + open_braces - close_braces,
                        m_mem.group(2),
                        name,
                        False,
                        m_mem.group(2) == "protocol",
                    )
                )

        depth += open_braces - close_braces
        while scopes and depth < scopes[-1][0]:
            scopes.pop()

    return decls


def checked_evidence(declarations, cases, links, *, require_review=False):
    executable = {
        (r["file"], r["line"], r["symbol"]): r for r in declarations if r["is_executable"]
    }
    invariant_cases = set(NO_OP_CASES.values())
    reviewed = set()
    evidence = {}
    for row in links:
        key = row["file"], int(row["line"]), row["symbol"]
        if key not in executable or key in reviewed:
            raise ValueError(f"Stale or duplicate API evidence: {key}")
        reviewed.add(key)
        if not (row.get("observation") or "").strip():
            raise ValueError(f"Missing observation or blocker: {key}")
        direct_case = row["rust_case"]
        invariant_case = row.get("invariant_case", "")
        allowed_invariant = NO_OP_CASES.get(key)
        declaration = executable[key]
        empty_function = declaration.get("kind") == "func" and declaration.get("has_empty_body")
        if direct_case and (allowed_invariant or empty_function or direct_case in invariant_cases):
            raise ValueError(f"No-op invariant cannot supply direct evidence: {key}")
        if invariant_case and (
            direct_case
            or invariant_case != allowed_invariant
            or not declaration["has_empty_body"]
        ):
            raise ValueError(f"Invalid no-op invariant evidence: {key}")
        case = direct_case or invariant_case
        if case == "":
            continue
        module, _, name = case.rpartition(".")
        if case not in cases or not re.fullmatch(r"(?:\w+\.)?\w+", case):
            raise ValueError(f"Unknown behavior: {case}")
        source = f"tests/domains/{module}.rs" if module else "tests/conformance.rs"
        if cases[case] != source or not re.search(
            rf"#\[test\]\s*fn\s+{re.escape(name)}\s*\(", (SUITE_ROOT / source).read_text()
        ):
            raise ValueError(f"Missing Rust test: {case}")
        status = "observable-no-op" if invariant_case else "mapped"
        evidence[key] = status, f"{source}::{name}"
    if require_review and executable.keys() != reviewed:
        raise ValueError(f"Missing declaration reviews: {sorted(executable.keys() - reviewed)}")
    return evidence


def classify_declarations() -> list[dict]:
    with (SUITE_ROOT / "resources/sources.csv").open() as f:
        sources = {r["source"]: r["task"] for r in csv.DictReader(f)}
    actual = {str(p.relative_to(POSTBOX_ROOT)) for p in (POSTBOX_ROOT / "Sources").rglob("*.swift")}
    if actual != set(sources):
        sys.exit(f"Source file mismatch: {sorted(actual ^ set(sources))}")
    declarations = [
        declaration
        for rel in sorted(actual)
        for declaration in parse_swift_public_decls(rel, (POSTBOX_ROOT / rel).read_text())
    ]
    with (SUITE_ROOT / "resources/behaviors.csv").open() as f:
        cases = {r["id"]: r["rust_source"] for r in csv.DictReader(f)}
    with (SUITE_ROOT / "resources/api_evidence.csv").open() as f:
        evidence = checked_evidence(declarations, cases, csv.DictReader(f), require_review=True)
    rows = []
    for d in declarations:
        key = d["file"], d["line"], d["symbol"]
        default_status = "unverified" if d["is_executable"] else "type-only"
        status, test = evidence.get(key, (default_status, ""))
        rows.append(dict(domain=sources[d["file"]], file=d["file"], line=str(d["line"]),
                         kind=d["kind"], symbol=d["symbol"], status=status,
                         covering_test=test if status == "mapped" else "",
                         invariant_test=test if status == "observable-no-op" else ""))
    return rows


def write_csv(rows: list[dict], path: Path) -> None:
    fields = ["domain", "file", "line", "kind", "symbol", "status", "covering_test", "invariant_test"]
    with path.open("w", newline="") as f:
        writer = csv.DictWriter(f, fieldnames=fields, lineterminator="\n")
        writer.writeheader()
        writer.writerows(rows)


def write_report(rows: list[dict], path: Path) -> None:
    counts = Counter((row["domain"], row["status"]) for row in rows)
    lines = [
        "# Postbox public API evidence",
        "",
        "[Declaration inventory](../resources/public_api.csv) · [Reviewed links](../resources/api_evidence.csv) · [Case counters](api-profiles.csv) · [Execution](STATUS.md)",
        "",
        "Each executable declaration is keyed by source file, line, and symbol. Mapped rows",
        "cite a Rust assertion about the declaration’s result or effect. A blank pair of case",
        "fields records an evidence gap. The verifier checks the ledger against the Swift",
        "source inventory, Rust test declarations, and behavior catalog. Per-case source",
        "counters provide a separate execution check. The source scanner leaves overload type",
        "resolution and conditional compilation to review.",
        "",
        "The audit reconciled all 1,132 declaration reviews with the source inventory",
        "and the 1,127 archived profile links. The archived run recorded 1,098 declaration",
        "counters and 29 body or accessor counters across 302 Rust tests. Two ledger",
        "decisions changed after tracing the Swift observations into Rust expectations.",
        "",
        "- `NoticeTable.clearMemoryCache` has a clean-cache conformance assertion and a",
        "  [paired Debug guard](../tests/guards/current_bugs.rs). The guard requires the",
        "  clean reply followed by the exact assertion when the pending key is retained.",
        "- `SimpleDictionary.init(_:)` now cites the peer-map equality test. The original",
        "  test expects unequal results for every map-backed instance, which also holds",
        "  if initialization drops the input. The peer-map case observes matching and",
        "  differing maps. See the current profile ledger for execution.",
        "",
        "Five empty hooks have observable no-op contracts. Their Rust fixtures check exact",
        "table metadata, row bytes and counts around the call, silence during the call, and",
        "committed values after restart. The strict gate accepts only the designated invariant",
        "for each of these declarations while its body is empty. Each uses `invariant_case`",
        "in the ledger and `invariant_test` in the inventory. The `rust_case` and",
        "`covering_test` fields stay empty, so these contracts confer zero execution credit.",
        "Omitting an empty hook can yield the same observations. The synthetic controls",
        "check that the comparator rejects changed observations.",
        "",
        "| Domain | Executable | Direct mappings | Observable no-ops | Unverified | Declaration only |",
        "|---|---:|---:|---:|---:|---:|",
    ]
    totals = Counter()
    for domain, label in DOMAIN_NAMES.items():
        mapped, invariants, missing, types = (
            counts[domain, status] for status in ("mapped", "observable-no-op", "unverified", "type-only")
        )
        executable = mapped + invariants + missing
        totals.update(executable=executable, mapped=mapped, invariants=invariants, missing=missing, types=types)
        lines.append(f"| {domain} {label} | {executable} | {mapped} | {invariants} | {missing} | {types} |")
    lines.append(f"| Total | {totals['executable']} | {totals['mapped']} | {totals['invariants']} | {totals['missing']} | {totals['types']} |")
    path.write_text("\n".join(lines) + "\n")


def main() -> None:
    parser = argparse.ArgumentParser(description="Verify Postbox public API evidence.")
    parser.add_argument("--generate", action="store_true", help="Refresh the declaration inventory.")
    parser.add_argument("--strict", action="store_true", help="Require explicit evidence for every executable declaration.")
    args = parser.parse_args()
    rows = classify_declarations()
    inventory = SUITE_ROOT / "resources/public_api.csv"
    if args.generate:
        write_csv(rows, inventory)
    with inventory.open() as f:
        if list(csv.DictReader(f)) != rows:
            sys.exit("Stale API inventory or unsupported evidence. Review before running --generate.")
    write_report(rows, SUITE_ROOT / "reports/public-api.md")
    counts = Counter(r["status"] for r in rows)
    print(f"{len(rows)} declarations, {counts['mapped']} direct mappings, "
          f"{counts['observable-no-op']} observable no-ops, {counts['type-only']} type-only, "
          f"{counts['unverified']} unverified")
    if args.strict and counts["unverified"]:
        sys.exit("Incomplete public API evidence")


if __name__ == "__main__":
    main()
