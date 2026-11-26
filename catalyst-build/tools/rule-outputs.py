#!/usr/bin/env python3
"""rule-outputs.py -- cache the output files of every srcs/hdrs/data entry that names a RULE.

A `srcs`, `hdrs`, `textual_hdrs`, `data`, `resources` or `non_arc_srcs` entry of a library may be a
label of a rule whose outputs Bazel computes only at analysis time (`lean_library`, `lean_bindings`,
`_lean_shaker`, `lean_stdlib_c`, `apple_intent_library`, ...; `bazel query` shows no output files
for them, so build_targets.py leaves them in `<attr>_rule_refs`).  This tool asks Bazel once per
such label -- the label AS WRITTEN in the BUILD file, so a filegroup with `output_group` is asked
for that group -- with

    bazel cquery <label> --output=files -c dbg --ios_multi_cpus=arm64 --//Telegram:disableExtensions=True

strips the `bazel-out/<config>/bin/` prefix (every output is then the same relative path under the
iOS device bazel-bin gen.py uses as overlay 2, or under catalyst-build/native/) and writes
catalyst-build/rule-outputs.json as {label: [bin-relative paths]} (sorted, deterministic).  Lines
without that prefix are source files a filegroup carries beside the rule and are dropped (they are
already in targets.json).  gen.py reads the file; a label it needs that is not cached is an error
that names this tool.  Which labels are cached is decided by gen.rule_ref_entries(), the same
function gen.py resolves with, so the two cannot drift.

Run it after tools/regen-graph.sh (tools/full-build.sh does), from anywhere; Bazel runs in the
repository root.  Options: --targets, --out, --bazel, --flags "<extra bazel flags>".
"""
import argparse
import json
import os
import re
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.dirname(HERE)
WS = os.path.dirname(OUT)
sys.path.insert(0, OUT)
import gen  # noqa: E402  (catalyst-build/gen.py: load_targets, rule_ref_entries, LIB_KINDS, RULE_REF_ATTRS)

BAZEL_DEFAULT = os.path.join(WS, "build-input", "bazel-9.2.0-darwin-arm64")
CQUERY_FLAGS = ["-c", "dbg", "--ios_multi_cpus=arm64", "--//Telegram:disableExtensions=True"]
BIN_PREFIX = re.compile(r"^bazel-out/[^/]+/bin/")


def labels_to_query(T):
    """Ordered (label, [rule labels], [(consumer, attr)]) over every library of the graph."""
    by_label = {t["label"]: t for t in T}
    order, info = [], {}
    for t in sorted(T, key=lambda x: x["label"]):
        if t["kind"] not in gen.LIB_KINDS:
            continue
        for attr in gen.RULE_REF_ATTRS:
            for lab, rules in gen.rule_ref_entries(t, by_label, attr):
                if lab not in info:
                    order.append(lab)
                    info[lab] = [rules, []]
                info[lab][1].append((t["label"], attr))
    return [(lab, info[lab][0], info[lab][1]) for lab in order]


def cquery_files(bazel, label, extra_flags):
    cmd = [bazel, "cquery", label, "--output=files"] + CQUERY_FLAGS + extra_flags
    r = subprocess.run(cmd, cwd=WS, text=True, capture_output=True)
    if r.returncode != 0:
        sys.exit("rule-outputs.py: `%s` failed (exit %d):\n%s" % (" ".join(cmd), r.returncode, r.stderr.strip()[-4000:]))
    outs, configs, dropped = [], set(), []
    for line in r.stdout.splitlines():
        line = line.strip()
        if not line:
            continue
        m = BIN_PREFIX.match(line)
        if m:
            configs.add(m.group(0))
            rel = line[m.end():]
            if rel not in outs:
                outs.append(rel)
        else:
            dropped.append(line)
    return sorted(outs), sorted(configs), dropped


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--targets", default=gen.TARGETS_DEFAULT)
    ap.add_argument("--out", default=gen.RULE_OUTPUTS_DEFAULT)
    ap.add_argument("--bazel", default=BAZEL_DEFAULT)
    ap.add_argument("--flags", default="", help="extra bazel flags appended to every cquery (one string)")
    args = ap.parse_args()
    if not os.path.exists(args.targets):
        sys.exit("rule-outputs.py: %s not found (run tools/regen-graph.sh first)" % args.targets)
    if not os.access(args.bazel, os.X_OK):
        sys.exit("rule-outputs.py: bazel binary %s is not executable" % args.bazel)
    T = gen.load_targets(args.targets)
    todo = labels_to_query(T)
    extra = args.flags.split()
    result = {}
    total = 0
    for lab, rules, users in todo:
        outs, configs, dropped = cquery_files(args.bazel, lab, extra)
        result[lab] = outs
        total += len(outs)
        print("%s: %d output file(s)%s (outputs of %s; used by %s)%s" % (
            lab, len(outs), " in " + ", ".join(configs) if configs else "", ", ".join(rules),
            ", ".join("%s.%s" % u for u in users),
            "; dropped %d non-bazel-out line(s)" % len(dropped) if dropped else ""))
        if not outs:
            print("  warning: no bazel-out output for %s; gen.py will compile nothing for it" % lab, file=sys.stderr)
    content = json.dumps(dict(sorted(result.items())), indent=1, sort_keys=True) + "\n"
    changed = gen.write_if_changed(args.out, content)
    print("rule-outputs.py: %d label(s), %d output file(s) -> %s%s" % (
        len(result), total, os.path.relpath(args.out, WS), "" if changed else " (unchanged)"))


if __name__ == "__main__":
    main()
