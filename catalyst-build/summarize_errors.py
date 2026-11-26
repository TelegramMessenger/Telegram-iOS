#!/usr/bin/env python3
"""summarize_errors.py -- group the errors of a saved ninja log by target and file.

Usage: python3 summarize_errors.py catalyst-build/logs/full.log [--all] [--json] [--top N]

Reads the output of `ninja -C catalyst-build -k 0 ... 2>&1 | tee LOG`: every `FAILED: ...`
block is attributed to a target (from the obj/<target>/, lib/<target>.a or modules/<Module>
output path), the `path:line:col: error:` lines inside the block are collected, and the
report prints counts per target plus the first error of each target.  `--all` prints every
error, `--json` dumps the structure instead of text.
"""
import argparse
import collections
import json
import os
import re
import sys

PROGRESS = re.compile(r"^\[\d+/\d+\] ")
FAILED = re.compile(r"^FAILED: (?:\[code=\d+\] )?(.*)$")
DIAG = re.compile(r"^(?P<file>[^\s:][^:]*?):(?P<line>\d+):(?:(?P<col>\d+):)? (?P<kind>fatal error|error|warning|note): (?P<msg>.*)$")
GENERIC_ERR = re.compile(r"^(?:error|ld|clang|swiftc|swift-frontend|libtool)\b.*?(?:error|Undefined symbols|not found)", re.I)
NINJA_ERR = re.compile(r"^ninja: error: (.*)$")


def target_of(outputs):
    for o in outputs:
        m = re.search(r"(?:^|/)obj/([^/]+)/", o)
        if m:
            return m.group(1)
        m = re.search(r"(?:^|/)lib/([^/]+)\.(?:a|missing)$", o)
        if m:
            return m.group(1)
        m = re.search(r"(?:^|/)modules/([^/]+)\.swiftmodule$", o)
        if m:
            return m.group(1)
        m = re.search(r"(?:^|/)native/(.+)$", o)
        if m:
            return "native:" + m.group(1)
        if o.endswith("/Telegram") or o == "Telegram":
            return "link:Telegram"
    return outputs[0] if outputs else "?"


def normalize(msg):
    msg = re.sub(r"'[^']*'", "'…'", msg)
    msg = re.sub(r"\d+", "N", msg)
    return msg[:120]


def parse(lines):
    blocks = []
    cur = None
    ninja_errors = []
    for raw in lines:
        line = raw.rstrip("\n")
        m = NINJA_ERR.match(line)
        if m:
            ninja_errors.append(m.group(1))
        if PROGRESS.match(line):
            if cur:
                blocks.append(cur)
                cur = None
            line = PROGRESS.sub("", line)
        m = FAILED.match(line)
        if m:
            if cur:
                blocks.append(cur)
            outs = m.group(1).split()
            cur = {"outputs": outs, "target": target_of(outs), "lines": [], "errors": [], "command": None}
            continue
        if cur is None:
            continue
        if cur["command"] is None:
            cur["command"] = line
            continue
        cur["lines"].append(line)
        d = DIAG.match(line)
        if d and d.group("kind") in ("error", "fatal error"):
            cur["errors"].append({"file": d.group("file"), "line": int(d.group("line")), "msg": d.group("msg"), "kind": d.group("kind")})
        elif line.startswith("error: ") or line.startswith("<unknown>:0: error:"):
            cur["errors"].append({"file": "", "line": 0, "msg": line.split("error: ", 1)[1], "kind": "error"})
        elif "Undefined symbols" in line or line.startswith("ld: "):
            cur["errors"].append({"file": "", "line": 0, "msg": line, "kind": "ld"})
    if cur:
        blocks.append(cur)
    return blocks, ninja_errors


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("log")
    ap.add_argument("--all", action="store_true", help="print every error, not just the first per target")
    ap.add_argument("--json", action="store_true")
    ap.add_argument("--top", type=int, default=25, help="how many distinct error messages to list (default 25)")
    args = ap.parse_args()
    with open(args.log, "r", encoding="utf-8", errors="replace") as f:
        lines = f.readlines()
    blocks, ninja_errors = parse(lines)

    per_target = collections.OrderedDict()
    for b in blocks:
        t = per_target.setdefault(b["target"], {"target": b["target"], "failed_edges": 0, "errors": [], "files": collections.OrderedDict(), "no_diag_blocks": 0})
        t["failed_edges"] += 1
        if not b["errors"]:
            t["no_diag_blocks"] += 1
            tail = [l for l in b["lines"] if l.strip()][-3:]
            t.setdefault("tails", []).append(tail)
        for e in b["errors"]:
            key = (e["file"], e["line"], e["msg"])
            if key in t.setdefault("_seen", set()):
                continue
            t["_seen"].add(key)
            t["errors"].append(e)
            t["files"].setdefault(e["file"] or "(no file)", 0)
            t["files"][e["file"] or "(no file)"] += 1

    # progress summary from the last progress marker
    last_progress = None
    for raw in lines:
        m = re.match(r"^\[(\d+)/(\d+)\]", raw)
        if m:
            last_progress = (int(m.group(1)), int(m.group(2)))
    stopped = any("ninja: build stopped" in l for l in lines)

    msg_counter = collections.Counter()
    for t in per_target.values():
        for e in t["errors"]:
            msg_counter[normalize(e["msg"])] += 1

    ordered = sorted(per_target.values(), key=lambda t: (-len(t["errors"]), -t["failed_edges"], t["target"]))
    if args.json:
        out = {"log": args.log, "progress": last_progress, "build_stopped": stopped, "ninja_errors": ninja_errors,
               "targets": [{k: (v if k != "files" else dict(v)) for k, v in t.items() if k != "_seen"} for t in ordered],
               "top_messages": msg_counter.most_common(args.top)}
        json.dump(out, sys.stdout, indent=1)
        print()
        return

    print("log: %s" % args.log)
    if last_progress:
        print("ninja progress: %d/%d edges%s" % (last_progress[0], last_progress[1], " (build stopped)" if stopped else ""))
    for e in ninja_errors:
        print("ninja error: %s" % e)
    total_err = sum(len(t["errors"]) for t in ordered)
    print("failed targets: %d   failed edges: %d   distinct errors: %d" % (len(ordered), sum(t["failed_edges"] for t in ordered), total_err))
    print()
    print("%-50s %6s %6s %6s  first error" % ("target", "edges", "errors", "files"))
    for t in ordered:
        first = t["errors"][0] if t["errors"] else None
        if first:
            loc = "%s:%d" % (short(first["file"]), first["line"]) if first["file"] else ""
            desc = ("%s: %s" % (loc, first["msg"])) if loc else first["msg"]
        else:
            tails = t.get("tails") or [[]]
            desc = "(no diagnostic parsed) " + " | ".join(tails[0])
        print("%-50s %6d %6d %6d  %s" % (t["target"][:50], t["failed_edges"], len(t["errors"]), len(t["files"]), desc[:160]))
    if args.all:
        print()
        for t in ordered:
            print("== %s (%d errors in %d files)" % (t["target"], len(t["errors"]), len(t["files"])))
            for e in t["errors"]:
                loc = "%s:%d" % (short(e["file"]), e["line"]) if e["file"] else "-"
                print("   %s: %s" % (loc, e["msg"]))
    print()
    print("most frequent error messages (normalized):")
    for m, c in msg_counter.most_common(args.top):
        print("  %5d  %s" % (c, m))


def short(p):
    prefix = os.path.dirname(os.path.dirname(os.path.abspath(__file__))) + os.sep
    if p.startswith(prefix):
        return p[len(prefix):]
    return p


if __name__ == "__main__":
    main()
