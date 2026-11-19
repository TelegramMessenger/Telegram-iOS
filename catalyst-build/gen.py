#!/usr/bin/env python3
"""gen.py -- Ninja build generator for compiling the //Telegram:Telegram library graph
for Mac Catalyst (arm64-apple-ios15.0-macabi) outside Bazel.

Input : targets.json (bazel query deps(//Telegram:Telegram) converted by build_targets.py;
        paths in it refer to the pristine checkout and are rewritten to this working copy).
Output: build.ninja, modulemaps/<Module>/module.modulemap, params/*.rsp, resources.json
        (all next to this script).  Deterministic; re-runnable; standard library only.

Compilation model (mirrors Bazel / rules_swift / apple_support, dbg mode):
  swift_library -> one swiftc invocation per module (-wmo -num-threads N, -Onone -g -DDEBUG,
                   -emit-module into modules/, objects into obj/<name>/, then libtool -static).
  objc_library  -> clang per source (-fobjc-arc unless -fno-objc-arc, -fmodules + module maps
                   when enable_modules), then libtool -static into lib/<name>.a.
  cc_library    -> clang per source without ObjC flags, then libtool -static.
Generated inputs are resolved through an overlay: native/<bazel-bin-relative> first (Mac
Catalyst builds of the script-built native libraries), then the iOS device bazel-bin for
platform-neutral generated sources/headers only (never .a/.o).  Missing generated inputs get a
`missing_input` edge that fails with an explanation so ninja -k 0 can continue elsewhere.
A srcs/hdrs/data entry that names a RULE gen.py cannot build (lean_library, lean_bindings,
apple_intent_library, ...) is resolved through rule-outputs.json, the cache of `bazel cquery
--output=files` answers that tools/rule-outputs.py writes; its paths go through the same overlay.

Usage: python3 gen.py [--strict] [--swift-threads N] [--private-header-dirs] [--targets PATH]
                      [--bin PATH] [--rule-outputs PATH]
"""
import argparse
import collections
import fnmatch
import glob as globmod
import json
import os
import re
import shlex
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = HERE
WS = os.path.dirname(HERE)
BIN_DEFAULT = os.path.join(WS, "bazel-bin")
NATIVE = os.path.join(OUT, "native")
GEN = os.path.join(OUT, "gen")              # trivially synthesised genrule outputs (empty.swift)
MODULEMAPS = os.path.join(OUT, "modulemaps")
PARAMS = os.path.join(OUT, "params")
OBJ = os.path.join(OUT, "obj")
LIB = os.path.join(OUT, "lib")
MODULES = os.path.join(OUT, "modules")
CLANG_CACHE = os.path.join(OUT, "module-cache")
SWIFT_CACHE = os.path.join(OUT, "swift-module-cache")
TRIPLE = "arm64-apple-ios15.0-macabi"
TARGETS_DEFAULT = os.path.join(OUT, "targets.json")
RULE_OUTPUTS_DEFAULT = os.path.join(OUT, "rule-outputs.json")   # written by tools/rule-outputs.py
RULE_OUTPUTS_TOOL = "catalyst-build/tools/rule-outputs.py"
# attributes whose entries may name a rule instead of a file (build_targets.py keeps the unresolved
# ones in <attr>_rule_refs and the raw label list in <attr>_labels)
RULE_REF_ATTRS = ("srcs", "hdrs", "textual_hdrs", "data", "resources", "non_arc_srcs")
# rule kinds referenced from `data` that gen.py handles itself (resources.json), so they are never
# looked up in rule-outputs.json
RESOURCE_RULE_KINDS = {"apple_resource_bundle"}
RECAPTCHA_STUB_DIR = os.path.join(WS, "third-party", "recaptcha", "catalyst-stub")
RECAPTCHA_LABEL = "//third-party/recaptcha:RecaptchaEnterprise"

LIB_KINDS = ("swift_library", "objc_library", "cc_library")
C_EXT = {".c"}
CXX_EXT = {".cc", ".cpp", ".cxx", ".c++"}
OBJC_EXT = {".m"}
OBJCXX_EXT = {".mm"}
ASM_CPP_EXT = {".S"}
ASM_EXT = {".s"}
HDR_EXT = {".h", ".hpp", ".hh", ".inc", ".ipp", ".def", ".tcc", ""}
COMPILE_EXT = C_EXT | CXX_EXT | OBJC_EXT | OBJCXX_EXT | ASM_CPP_EXT | ASM_EXT

# select() conditions that are TRUE for this build (everything else is false, then
# //conditions:default).  We mirror the iOS arm64 device configuration in -c dbg.
TRUE_CONDITIONS = {
    "@build_bazel_rules_apple//apple:ios_arm64",
    "@platforms//os:ios",        # master-2026-11 config_settings carry constraint_values on os:ios
    "@platforms//cpu:arm64",
}
TRUE_CONDITION_NAMES = {"debug_build", "debug"}   # :debug_build / :debug in any package (-c dbg)

# rust_static_library -> archive produced by rules_rust (same basename as in bazel-bin)
RUST_ARCHIVES = {
    "//submodules/tlottie:tlottie_archive": "submodules/tlottie/libtlottie.a",
    "//third-party/mtproto-engine:mtproto_engine_ffi_archive": "third-party/mtproto-engine/libmtproto_engine_ffi.a",
    "//third-party/wallet-engine:wallet_engine_archive": "third-party/wallet-engine/libwallet_engine.a",
    "//third-party/tinyasr:tinyasr_archive": "third-party/tinyasr/libtinyasr.a",
    "//third-party/tinylid:tinylid_archive": "third-party/tinylid/libtinylid.a",
}

warnings = []


def warn(msg):
    warnings.append(msg)
    print("gen.py: warning: " + msg, file=sys.stderr)


def xcrun(*args):
    return subprocess.check_output(["xcrun", *args], text=True).strip()


def ninja_esc(s):
    return s.replace("$", "$$").replace(" ", "$ ").replace(":", "$:")


def rsp_quote(tok):
    # clang/swiftc @file tokenization is GNU-shell-like; shlex.quote is compatible.
    return shlex.quote(tok)


def write_if_changed(path, content):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    try:
        with open(path, "r", encoding="utf-8") as f:
            if f.read() == content:
                return False
    except FileNotFoundError:
        pass
    with open(path, "w", encoding="utf-8") as f:
        f.write(content)
    return True


def ext_of(p):
    return os.path.splitext(p)[1]


# --------------------------------------------------------------------------------------
# select() evaluation
# --------------------------------------------------------------------------------------
class SelectEvaluator:
    def __init__(self, pkg_rel, pkg_dir, log, extra_globals):
        self.pkg_rel = pkg_rel
        self.pkg_dir = pkg_dir
        self.log = log
        self.extra = extra_globals

    def is_true(self, key):
        k = key
        if k.startswith(":"):
            k = "//%s%s" % (self.pkg_rel, k)
        if k in TRUE_CONDITIONS:
            return True
        name = k.rsplit(":", 1)[-1]
        if name in TRUE_CONDITION_NAMES and not k.startswith("@platforms"):
            return True
        return False

    def select(self, d, no_match_error=""):
        for k, v in d.items():
            if k == "//conditions:default":
                continue
            if self.is_true(k):
                self.log.append((k, "chosen"))
                return v
        if "//conditions:default" in d:
            self.log.append(("//conditions:default", "chosen"))
            return d["//conditions:default"]
        raise ValueError("select() without a matching branch: %s" % list(d))

    def glob(self, include, exclude=(), exclude_directories=1, allow_empty=True):
        res = set()
        for pat in include:
            for p in globmod.glob(os.path.join(self.pkg_dir, pat), recursive=True):
                if os.path.isfile(p):
                    res.add(os.path.relpath(p, self.pkg_dir))
        for pat in exclude:
            res = {r for r in res if not fnmatch.fnmatch(r, pat)}
        return sorted(res)

    def env(self):
        g = {"__builtins__": {"len": len, "str": str, "list": list, "dict": dict, "sorted": sorted,
                              "True": True, "False": False, "None": None},
             "select": self.select, "glob": self.glob, "package_name": lambda: self.pkg_rel}
        g.update(self.extra)
        return g

    def evaluate(self, entry):
        g = self.env()
        pending = dict(entry.get("referenced_variables") or {})
        progress = True
        while pending and progress:
            progress = False
            for name, expr in list(pending.items()):
                try:
                    g[name] = eval(expr.strip(), g)
                except NameError:
                    continue
                del pending[name]
                progress = True
        if pending:
            raise NameError("unresolved variables: %s" % sorted(pending))
        return eval(entry["raw"].strip(), g)


def norm_label(l, pkg_rel):
    if l.startswith(":"):
        return "//%s:%s" % (pkg_rel, l[1:])
    if l.startswith("//") or l.startswith("@"):
        head, sep, name = l.partition(":")
        if not sep:
            name = head.rsplit("/", 1)[-1]
            return head + ":" + name
        return l
    return l


def item_to_path(item, pkg_dir):
    if item.startswith("@"):
        return None
    if item.startswith("//"):
        pkg, _, name = item[2:].partition(":")
        if not name:
            name = pkg.rsplit("/", 1)[-1]
        return os.path.normpath(os.path.join(WS, pkg, name))
    if item.startswith(":"):
        return os.path.normpath(os.path.join(pkg_dir, item[1:]))
    return os.path.normpath(os.path.join(pkg_dir, item))


def load_targets(path):
    """targets.json with every path rewritten from the pristine checkout to this working copy."""
    with open(path, "r", encoding="utf-8") as f:
        T = json.load(f)
    # A graph generated in another checkout records absolute paths in each Bazel package.
    main = next((t for t in T if t["label"] == "//Telegram:Telegram"), None)
    graph_root = os.path.dirname(main["package_dir"]) if main else WS
    if graph_root == WS:
        return T

    def rw(p):
        if p == graph_root or p.startswith(graph_root + "/"):
            return WS + p[len(graph_root):]
        return p

    for t in T:
        for a in ("srcs", "hdrs", "textual_hdrs", "data", "resources", "includes", "non_arc_srcs"):
            if isinstance(t.get(a), list):
                t[a] = [rw(p) for p in t[a]]
        for a in ("package_dir", "build_file"):
            if t.get(a):
                t[a] = rw(t[a])
    return T


def rule_ref_entries(t, by_label, attr):
    """The labels of `t.<attr>` that stand for the OUTPUTS of a rule gen.py cannot build itself.

    build_targets.py expands filegroups and keeps the labels it could not turn into files in
    `<attr>_rule_refs` (the rules: lean_library, lean_bindings, _lean_shaker, lean_stdlib_c,
    apple_intent_library, ...) and the attribute's raw label list in `<attr>_labels`.  Returns
    [(label, [rule labels])] in attribute order, where `label` is the entry AS WRITTEN in the BUILD
    file: a filegroup with `output_group` is kept as the filegroup, because its default outputs are
    exactly that group (`bazel cquery <filegroup> --output=files`), while the rule's own default
    outputs would mix every group (SyncCoreBindings: .c + .h + .swift + .lean).  A rule reference that
    no label reaches (an alias chain targets.json does not carry) is returned under its own label.
    Resource bundles (handled through resources.json) are never returned.  Pure function of
    targets.json, shared with tools/rule-outputs.py so the two agree on what is cached.
    """
    refs = [r for r in (t.get(attr + "_rule_refs") or [])
            if (by_label.get(r) or {}).get("rule_class") not in RESOURCE_RULE_KINDS]
    if not refs:
        return []
    refset = set(refs)
    pkg_rel = os.path.relpath(t["package_dir"], WS)
    out, reached = [], set()
    for raw in t.get(attr + "_labels") or []:
        lab = norm_label(raw, pkg_rel)
        terms, stack, seen = [], [lab], set()
        while stack:
            l = stack.pop()
            if l in seen:
                continue
            seen.add(l)
            if l in refset:
                terms.append(l)
                continue
            rt = by_label.get(l)
            if rt and rt["rule_class"] in ("filegroup", "alias"):
                sub_rel = os.path.relpath(rt["package_dir"], WS)
                for k in reversed(rt.get("srcs_labels") or []):
                    stack.append(norm_label(k, sub_rel))
                for k in reversed(rt.get("srcs_rule_refs") or []):
                    stack.append(norm_label(k, sub_rel))
        if terms:
            out.append((lab, sorted(set(terms))))
            reached.update(terms)
    for r in refs:
        if r not in reached:
            out.append((r, [r]))
    return out


# --------------------------------------------------------------------------------------
# Generator
# --------------------------------------------------------------------------------------
class Node:
    """A buildable library node (swift/objc/cc library or a synthetic prebuilt/stub node)."""
    __slots__ = ("label", "kind", "t", "name", "module", "pkg_rel", "pkg_dir", "srcs", "hdrs",
                 "textual_hdrs", "deps", "copts", "cxxopts", "defines", "includes", "linkopts",
                 "sdk_frameworks", "weak_sdk_frameworks", "sdk_dylibs", "enable_modules",
                 "alwayslink", "generates_header", "prebuilt", "modulemap", "lib", "objs",
                 "swiftmodule", "missing_inputs", "closure", "phony", "hdrs_phony", "notes",
                 "gen_hdr_dirs", "gen_private_hdr_dirs", "data_rule_outputs")

    def __init__(self):
        for s in self.__slots__:
            setattr(self, s, None)
        self.srcs = []
        self.hdrs = []
        self.textual_hdrs = []
        self.deps = []
        self.copts = []
        self.cxxopts = []
        self.defines = []
        self.includes = []
        self.linkopts = []
        self.sdk_frameworks = []
        self.weak_sdk_frameworks = []
        self.sdk_dylibs = []
        self.prebuilt = []
        self.objs = []
        self.missing_inputs = []
        self.notes = []
        self.gen_hdr_dirs = []           # directories of generated public headers (rule outputs): -I, transitive
        self.gen_private_hdr_dirs = []   # directories of generated private headers (rule outputs in srcs): own -I
        self.data_rule_outputs = {}      # data rule-ref label -> [bazel-bin-relative outputs] (resources.json)


class Generator:
    def __init__(self, args):
        self.args = args
        self.BIN = os.path.realpath(args.bin)
        self.strict = args.strict
        self.select_log = collections.Counter()
        self.select_choices = {}
        self.missing_edges = {}        # path -> message
        self.synth_files = {}          # path -> content (trivial genrule outputs)
        self.nodes = {}                # label -> Node
        self.by_label = {}
        self.targets = []
        self.app = None
        self.ninja = []
        self.rsp_files = {}            # path -> content
        self.modulemap_files = {}      # path -> content
        self.names_used = {}
        self.bundle_id = None
        self.rule_outputs = {}         # label -> [bazel-bin-relative paths] (rule-outputs.json)
        self.rule_outputs_used = {}    # label -> (rule labels, [(consumer label, attr)], kept, ignored)
        self.rule_outputs_missing = [] # (consumer label, attr, label, rule labels) with no cached entry

    # ---------------- loading ----------------
    def load(self):
        T = load_targets(self.args.targets)
        self.targets = T
        if os.path.exists(self.args.rule_outputs):
            with open(self.args.rule_outputs, "r", encoding="utf-8") as f:
                ro = json.load(f)
            if not isinstance(ro, dict) or not all(isinstance(v, list) for v in ro.values()):
                sys.exit("gen.py: %s is not a {label: [paths]} object; regenerate it with python3 %s"
                         % (self.args.rule_outputs, RULE_OUTPUTS_TOOL))
            self.rule_outputs = ro
        self.by_label = {t["label"]: t for t in T}
        # output label (e.g. //Telegram:TelegramEntitlements.entitlements) -> producing rule
        self.outputs_index = {}
        for t in T:
            for o in (t.get("outputs") or []) + (t.get("outs") or []):
                self.outputs_index.setdefault(o, t["label"])
        self.app = self.by_label.get("//Telegram:Telegram")
        self.bundle_id = (self.app or {}).get("bundle_id") or "ph.telegra.Telegraph"

    # ---------------- overlay ----------------
    def resolve_generated(self, relpath, want_lib=False):
        """Return (path, exists) for a bazel-bin-relative generated file."""
        cand = [os.path.join(NATIVE, relpath)]
        if not want_lib and not relpath.endswith((".a", ".o", ".dylib")):
            cand.append(os.path.join(self.BIN, relpath))
        for c in cand:
            if os.path.exists(c):
                return c, True
        return cand[0], False

    def ninja_input(self, path, why):
        """Register `path` as a ninja input; if it does not exist, add a failing check edge."""
        if os.path.exists(path) or path in self.synth_files:
            return path
        if path not in self.missing_edges:
            self.missing_edges[path] = why
        return path

    def rule_output_files(self, t, attr):
        """[(label, bazel-bin-relative path)] for every cached output of every rule reference in t.<attr>."""
        res = []
        for lab, rules in rule_ref_entries(t, self.by_label, attr):
            paths = self.rule_outputs.get(lab)
            if paths is None:
                self.rule_outputs_missing.append((t["label"], attr, lab, rules))
                continue
            u = self.rule_outputs_used.setdefault(lab, [rules, [], 0, 0])
            u[1].append((t["label"], attr))
            for rel in paths:
                res.append((lab, rel))
        return res

    def check_rule_outputs(self):
        if not self.rule_outputs_missing:
            return
        lines = ["gen.py: error: %d srcs/hdrs/data entries name a rule whose outputs are not in %s:"
                 % (len(self.rule_outputs_missing), self.args.rule_outputs)]
        for consumer, attr, lab, rules in self.rule_outputs_missing:
            lines.append("  %s.%s: %s (outputs of %s)" % (consumer, attr, lab, ", ".join(rules)))
        lines.append("Refresh the cache (one `bazel cquery --output=files` per label) with:")
        lines.append("  python3 %s" % RULE_OUTPUTS_TOOL)
        sys.exit("\n".join(lines))

    # ---------------- names ----------------
    def unique_name(self, label):
        pkg, _, name = label[2:].partition(":")
        if name in self.names_used and self.names_used[name] != label:
            name = re.sub(r"[^A-Za-z0-9_]+", "_", pkg + "_" + name)
        self.names_used[name] = label
        return name

    # ---------------- attribute resolution (select) ----------------
    def resolve_attr(self, t, attr):
        val = t.get(attr, [])
        sb = (t.get("select_branches") or {}).get(attr)
        if not sb:
            return list(val)
        pkg_rel = os.path.relpath(t["package_dir"], WS)
        log = []
        ev = SelectEvaluator(pkg_rel, t["package_dir"], log,
                             {"telegram_bundle_id": self.bundle_id})
        try:
            chosen = ev.evaluate(sb)
        except Exception as e:  # noqa
            warn("%s.%s: could not evaluate select(): %s -- using the flattened list" % (t["label"], attr, e))
            self.select_choices[(t["label"], attr)] = "FALLBACK (flattened union): %s" % e
            return list(val)
        if not isinstance(chosen, list):
            warn("%s.%s: select() evaluated to %r, using flattened list" % (t["label"], attr, type(chosen)))
            return list(val)
        for k, _ in log:
            self.select_log[k] += 1
        self.select_choices[(t["label"], attr)] = ", ".join(k for k, _ in log) or "(no select reached)"
        if attr in ("srcs", "hdrs", "textual_hdrs"):
            want = {item_to_path(i, t["package_dir"]) for i in chosen if isinstance(i, str)}
            kept = [s for s in val if s in want]
            dropped = [s for s in val if s not in want]
            if val and not kept:
                warn("%s.%s: select() result shares no files with the query list; using flattened list" % (t["label"], attr))
                return list(val)
            if dropped:
                self.select_choices[(t["label"], attr)] += "; dropped %d file(s): %s" % (
                    len(dropped), ", ".join(os.path.relpath(d, WS) for d in dropped[:6]) + (" ..." if len(dropped) > 6 else ""))
            return kept
        if attr == "deps":
            want = {norm_label(i, pkg_rel) for i in chosen if isinstance(i, str)}
            kept = [d for d in val if d in want]
            dropped = [d for d in val if d not in want]
            if dropped:
                self.select_choices[(t["label"], attr)] += "; dropped deps: %s" % ", ".join(dropped)
            return kept
        return [str(x) for x in chosen]

    # ---------------- node construction ----------------
    def build_nodes(self):
        for t in sorted(self.targets, key=lambda x: x["label"]):
            if t["kind"] in LIB_KINDS:
                self.nodes[t["label"]] = self.make_lib_node(t)
        self.check_rule_outputs()
        # synthetic nodes for non-library deps
        for n in list(self.nodes.values()):
            for d in n.deps:
                if d in self.nodes:
                    continue
                dt = self.by_label.get(d)
                cls = dt["rule_class"] if dt else "?"
                if cls == "rust_static_library":
                    self.nodes[d] = self.make_rust_node(d, dt)
                elif cls == "apple_static_xcframework_import":
                    self.nodes[d] = self.make_xcframework_node(d, dt)
                else:
                    warn("%s: dependency %s (%s) is not a library; ignored" % (n.label, d, cls))
        for n in self.nodes.values():
            n.deps = [d for d in n.deps if d in self.nodes]
        # transitive closures (deps only, post-order, deterministic)
        memo = {}

        def closure(label, stack=()):
            if label in memo:
                return memo[label]
            if label in stack:
                raise RuntimeError("dependency cycle: %s" % " -> ".join(stack + (label,)))
            res = []
            seen = set()
            for d in self.nodes[label].deps:
                for x in closure(d, stack + (label,)) + [d]:
                    if x not in seen:
                        seen.add(x)
                        res.append(x)
            memo[label] = res
            return res
        for lab in sorted(self.nodes):
            self.nodes[lab].closure = closure(lab)

    def make_lib_node(self, t):
        n = Node()
        n.label = t["label"]
        n.kind = t["kind"]
        n.t = t
        n.name = self.unique_name(t["label"])
        n.pkg_dir = t["package_dir"]
        n.pkg_rel = os.path.relpath(n.pkg_dir, WS)
        n.module = t.get("module_name") or t.get("module_name_derived") or re.sub(r"[^A-Za-z0-9_]+", "_", n.pkg_rel + "_" + t["label"].split(":")[1]).strip("_")
        n.deps = self.resolve_attr(t, "deps")
        n.copts = [tok for c in self.resolve_attr(t, "copts") for tok in shlex.split(c)]
        n.cxxopts = [tok for c in self.resolve_attr(t, "cxxopts") for tok in shlex.split(c)]
        n.linkopts = [tok for c in self.resolve_attr(t, "linkopts") for tok in shlex.split(c)]
        n.defines = self.resolve_attr(t, "defines")
        n.includes = [os.path.relpath(i, WS) for i in t.get("includes", [])]
        # cc_library(strip_include_prefix = P): the headers are reachable as their path under <package>/P (Bazel builds a
        # _virtual_includes tree of symlinks for it; the source directory serves the same purpose). A leading "/" makes P
        # repository-relative. include_prefix (re-rooting the headers under a new prefix) is not modelled.
        other = t.get("other_attrs") or {}
        sip = other.get("strip_include_prefix")
        if sip:
            rel = sip.lstrip("/") if sip.startswith("/") else os.path.normpath(os.path.join(n.pkg_rel, sip))
            if rel not in n.includes:
                n.includes.append(rel)
        if other.get("include_prefix"):
            n.notes.append("include_prefix=%r is not modelled: the headers are reachable at their source path only" % other.get("include_prefix"))
        n.sdk_frameworks = list(t.get("sdk_frameworks", []))
        n.weak_sdk_frameworks = list(t.get("weak_sdk_frameworks", []))
        n.sdk_dylibs = list(t.get("sdk_dylibs", []))
        n.enable_modules = bool(t.get("enable_modules"))
        n.alwayslink = bool(t.get("alwayslink"))
        n.generates_header = bool(t.get("generates_header"))
        # sources: real files (select-filtered) + generated (overlay) + rule refs
        srcs = []
        for s in self.resolve_attr(t, "srcs"):
            if not os.path.exists(s):
                warn("%s: source %s does not exist in the working copy" % (n.label, s))
            srcs.append(s)
        for g in t.get("srcs_generated", []) or []:
            rel = g["relpath"]
            if rel.endswith((".a", ".dylib")):
                p, ok = self.resolve_generated(rel, want_lib=True)
                n.prebuilt.append(p)
                if not ok:
                    self.ninja_input(p, "prebuilt library %s (genrule %s) has not been produced for Mac Catalyst yet; expected in catalyst-build/native/%s" % (rel, g["generating_rule"], rel))
                continue
            if g["generating_rule"] == "//Telegram:empty":
                p = os.path.join(GEN, rel)
                self.synth_files[p] = ""
                srcs.append(p)
                continue
            p, ok = self.resolve_generated(rel)
            if not ok:
                self.ninja_input(p, "generated source %s (genrule %s) not found in catalyst-build/native/ nor in the iOS bazel-bin" % (rel, g["generating_rule"]))
            srcs.append(p)
        # rule references (rule-outputs.json): compilable outputs are sources, header outputs are private
        # headers (their directory goes on this target's own -I), everything else (.lean, .txt, stamps) is ignored
        for lab, rel in self.rule_output_files(t, "srcs") + self.rule_output_files(t, "non_arc_srcs"):
            e = ext_of(rel)
            compilable = (e == ".swift") if n.kind == "swift_library" else (e in COMPILE_EXT)
            if compilable:
                p, ok = self.resolve_generated(rel)
                if not ok:
                    self.ninja_input(p, "generated source %s (output of %s) not found in catalyst-build/native/ nor in the iOS bazel-bin (its action's outputs were not materialised there; build the label with bazel or put a Mac Catalyst build under native/)" % (rel, lab))
                srcs.append(p)
                self.rule_outputs_used[lab][2] += 1
            elif e in HDR_EXT and e:
                p, _ = self.resolve_generated(rel)
                srcs.append(p)
                d = os.path.dirname(p)
                if d not in n.gen_private_hdr_dirs:
                    n.gen_private_hdr_dirs.append(d)
                self.rule_outputs_used[lab][2] += 1
            else:
                self.rule_outputs_used[lab][3] += 1
        n.srcs = srcs
        hdrs = list(self.resolve_attr(t, "hdrs"))
        for g in t.get("hdrs_generated", []) or []:
            p, ok = self.resolve_generated(g["relpath"])
            if not ok:
                n.notes.append("generated header missing: %s" % g["relpath"])
            hdrs.append(p)
        textual = list(self.resolve_attr(t, "textual_hdrs"))
        # rule references in hdrs / textual_hdrs: header outputs become public headers (module map entry,
        # their directory on the -I of this target and of everything that depends on it)
        for attr, dest in (("hdrs", hdrs), ("textual_hdrs", textual)):
            for lab, rel in self.rule_output_files(t, attr):
                e = ext_of(rel)
                if e in HDR_EXT and e:
                    p, ok = self.resolve_generated(rel)
                    if not ok:
                        n.notes.append("generated header missing: %s (output of %s)" % (rel, lab))
                    dest.append(p)
                    d = os.path.dirname(p)
                    if d not in n.gen_hdr_dirs:
                        n.gen_hdr_dirs.append(d)
                    self.rule_outputs_used[lab][2] += 1
                else:
                    self.rule_outputs_used[lab][3] += 1
        n.hdrs = hdrs
        n.textual_hdrs = textual
        for attr in ("data", "resources"):
            for lab, rel in self.rule_output_files(t, attr):
                n.data_rule_outputs.setdefault(lab, []).append(rel)
                self.rule_outputs_used[lab][2] += 1
        return n

    def make_rust_node(self, label, t):
        n = Node()
        n.label = label
        n.kind = "rust_static_library"
        n.t = t
        n.name = self.unique_name(label)
        n.pkg_dir = t["package_dir"]
        n.pkg_rel = os.path.relpath(n.pkg_dir, WS)
        n.module = None
        rel = RUST_ARCHIVES.get(label)
        if rel is None:
            crate = label.split(":")[1]
            rel = os.path.join(n.pkg_rel, "lib%s.a" % re.sub(r"_archive$", "", crate))
        p, ok = self.resolve_generated(rel, want_lib=True)
        n.prebuilt = [p]
        if not ok:
            self.ninja_input(p, "Rust static library %s (rust_static_library %s) has not been built for aarch64-apple-ios-macabi yet; expected at catalyst-build/native/%s" % (rel, label, rel))
        return n

    def make_xcframework_node(self, label, t):
        n = Node()
        n.label = label
        n.t = t
        n.name = self.unique_name(label)
        n.pkg_dir = t["package_dir"]
        n.pkg_rel = os.path.relpath(n.pkg_dir, WS)
        n.module = label.split(":")[1]
        if label == RECAPTCHA_LABEL and os.path.isdir(RECAPTCHA_STUB_DIR):
            # a SwiftPM-style stub: Sources/**/*.swift (Package.swift is a manifest, not a source)
            swifts = sorted(globmod.glob(os.path.join(RECAPTCHA_STUB_DIR, "Sources", "**", "*.swift"), recursive=True))
            if not swifts:
                swifts = sorted(p for p in globmod.glob(os.path.join(RECAPTCHA_STUB_DIR, "**", "*.swift"), recursive=True)
                                if os.path.basename(p) != "Package.swift" and "/Tests/" not in p)
            if swifts:
                n.kind = "swift_library"
                n.srcs = swifts
                n.notes.append("Catalyst stub module from %s" % os.path.relpath(RECAPTCHA_STUB_DIR, WS))
                return n
        n.kind = "xcframework_missing"
        n.notes.append("RecaptchaEnterprise.xcframework has no Mac Catalyst slice and no stub was found at %s" % RECAPTCHA_STUB_DIR)
        return n

    # ---------------- flags ----------------
    def include_dirs(self, rel, generated_hint):
        dirs = [os.path.join(WS, rel)]
        if generated_hint or not os.path.isdir(dirs[0]):
            dirs += [os.path.join(NATIVE, rel), os.path.join(self.BIN, rel)]
        return dirs

    def transitive(self, n):
        """(include dirs, defines, objc module maps, swift modules, header phonies) over deps."""
        incs, defs, maps, swiftmods, hphonies = [], [], [], [], []
        seen = set()
        for lab in n.closure:
            d = self.nodes[lab]
            if d.kind in LIB_KINDS or d.kind == "rust_static_library":
                gen_hint = bool((d.t or {}).get("hdrs_generated"))
                for rel in d.includes:
                    for p in self.include_dirs(rel, gen_hint):
                        if p not in seen:
                            seen.add(p)
                            incs.append(p)
                for p in d.gen_hdr_dirs:
                    if p not in seen:
                        seen.add(p)
                        incs.append(p)
                for df in d.defines:
                    if df not in defs:
                        defs.append(df)
            if d.modulemap:
                maps.append(d.modulemap)
                hphonies.append(d.hdrs_phony)
            if d.swiftmodule:
                swiftmods.append(d.swiftmodule)
        return incs, defs, maps, swiftmods, hphonies

    def fix_copt(self, tok):
        """Workspace-relative -I/-iquote/-isystem in copts are relative to the exec root."""
        for pre in ("-I", "-iquote", "-isystem"):
            if tok.startswith(pre) and len(tok) > len(pre) and not tok[len(pre):].startswith("/"):
                return pre + os.path.join(WS, tok[len(pre):])
        return tok

    def filter_warn_errors(self, toks):
        if self.strict:
            return toks
        return [t for t in toks if t not in ("-Werror", "-warnings-as-errors") and not t.startswith("-Werror=")]

    def own_flags(self, n):
        """Target-specific clang flags shared by all its sources (without language flags)."""
        flags = []
        gen_hint = bool((n.t or {}).get("hdrs_generated") or (n.t or {}).get("srcs_generated"))
        seen = set()
        for rel in n.includes:
            for p in self.include_dirs(rel, gen_hint):
                if p not in seen:
                    seen.add(p)
                    flags += ["-I" + p]
        for p in n.gen_hdr_dirs + n.gen_private_hdr_dirs:
            if p not in seen:
                seen.add(p)
                flags += ["-I" + p]
        if self.args.private_header_dirs:
            for s in n.srcs:
                if ext_of(s) in HDR_EXT:
                    d = os.path.dirname(s)
                    if d not in seen:
                        seen.add(d)
                        flags += ["-I" + d]
        for df in n.defines:
            flags += ["-D" + df]
        incs, defs, maps, _, _ = self.transitive(n)
        for p in incs:
            if p not in seen:
                seen.add(p)
                flags += ["-I" + p]
        for df in defs:
            if df not in n.defines:
                flags += ["-D" + df]
        if n.kind == "objc_library" and n.enable_modules:
            flags += ["-fmodules", "-fmodule-name=" + n.module, "-fmodules-cache-path=" + CLANG_CACHE]
            if n.modulemap:
                flags += ["-fmodule-map-file=" + n.modulemap]
            for m in maps:
                flags += ["-fmodule-map-file=" + m]
        return flags

    # ---------------- emission ----------------
    def emit(self):
        SDK = self.SDK
        IOSS = SDK + "/System/iOSSupport"
        clang_common = [
            "-target", TRIPLE, "-isysroot", SDK,
            "-iframework", IOSS + "/System/Library/Frameworks",
            "-isystem", IOSS + "/usr/include",
            "-g", "-O0", "-DDEBUG=1", "-D_FORTIFY_SOURCE=1", "-fstack-protector",
            "-fno-omit-frame-pointer", "-fno-color-diagnostics",
            "-Wall", "-Wthread-safety", "-Wself-assign",
            "-iquote", WS, "-iquote", NATIVE, "-iquote", self.BIN,
        ]
        swift_common = [
            "-target", TRIPLE, "-sdk", SDK,
            "-Fsystem", IOSS + "/System/Library/Frameworks",
            "-I", IOSS + "/usr/lib/swift",
            "-Xcc", "-isystem", "-Xcc", IOSS + "/usr/include",
            "-Xcc", "-iframework", "-Xcc", IOSS + "/System/Library/Frameworks",
            "-g", "-Onone", "-DDEBUG", "-enable-testing", "-static",
            "-swift-version", "5", "-enable-experimental-feature", "AccessLevelOnImport",
            "-enable-bare-slash-regex", "-Xfrontend", "-checked-async-objc-bridging=on",
            "-avoid-emit-module-source-info", "-no-color-diagnostics",
            "-Xcc", "-O0", "-Xcc", "-DDEBUG=1", "-Xcc", "-fno-color-diagnostics",
            "-module-cache-path", SWIFT_CACHE,
            "-Xcc", "-iquote", "-Xcc", WS, "-Xcc", "-iquote", "-Xcc", NATIVE, "-Xcc", "-iquote", "-Xcc", self.BIN,
            "-I", MODULES,
        ]
        if os.environ.get("CATALYST_IN_PROCESS_MACROS") == "1":
            developer_dir = os.environ.get("DEVELOPER_DIR") or subprocess.check_output(
                ["xcode-select", "-p"], text=True).strip()
            host = os.path.join(developer_dir, "Platforms/MacOSX.platform/Developer/usr/lib/swift/host")
            swift_common += ["-Xfrontend", "-in-process-plugin-server-path", "-Xfrontend",
                             os.path.join(host, "libSwiftInProcPluginServer.dylib")]
            for name in ("SwiftMacros", "SwiftUIMacros", "FoundationMacros", "ObservationMacros"):
                swift_common += ["-Xfrontend", "-load-plugin-library", "-Xfrontend",
                                 os.path.join(host, "plugins", "lib" + name + ".dylib")]
        w = self.ninja.append
        w("# Generated by catalyst-build/gen.py -- do not edit.  Regenerate with: python3 catalyst-build/gen.py")
        w("ninja_required_version = 1.8")
        w("builddir = .")
        w("clang = %s" % ninja_esc(self.CLANG))
        w("swiftc = %s" % ninja_esc(self.SWIFTC))
        w("libtool = %s" % ninja_esc(self.LIBTOOL))
        w("")
        w("rule cc")
        w("  command = \"$clang\" @\"$rsp\" $lang -MMD -MF $out.d -c $in -o $out")
        w("  depfile = $out.d")
        w("  deps = gcc")
        w("  description = CC $label $in")
        w("")
        w("rule as")
        w("  command = \"$clang\" @\"$rsp\" $lang -c $in -o $out")
        w("  description = AS $label $in")
        w("")
        w("rule swift")
        w("  command = \"$swiftc\" @\"$rsp\"")
        # swiftc preserves the timestamps of byte-identical outputs.
        w("  restat = 1")
        w("  description = SWIFT $label")
        w("")
        w("rule ar")
        w("  command = rm -f $out && \"$libtool\" -static -no_warning_for_no_symbols -o $out -filelist \"$filelist\"")
        w("  description = AR $out")
        w("")
        w("rule link")
        w("  command = \"$clang\" @\"$rsp\" -o $out")
        w("  description = LINK $out")
        w("")
        w("rule missing_input")
        w("  command = test -f $out || (echo \"error: $msg\" >&2; exit 1)")
        w("  description = CHECK $out")
        w("")
        w("rule fail")
        w("  command = echo \"error: $msg\" >&2; exit 1")
        w("  description = FAIL $out")
        w("")
        w("rule synth")
        w("  command = mkdir -p $$(dirname $out) && : > $out")
        w("  description = GEN $out")
        w("")

        # module maps and swiftmodule paths first (needed by dependents)
        for lab in sorted(self.nodes):
            n = self.nodes[lab]
            if n.kind == "objc_library" and (n.hdrs or n.textual_hdrs):
                n.modulemap = os.path.join(MODULEMAPS, n.module, "module.modulemap")
                lines = ['module "%s" {' % n.module, "    export *", ""]
                for h in n.hdrs:
                    lines.append('    header "%s"' % h)
                for h in n.textual_hdrs:
                    lines.append('    textual header "%s"' % h)
                lines += ["}", ""]
                self.modulemap_files[n.modulemap] = "\n".join(lines)
                n.hdrs_phony = "hdrs_" + n.name
            if n.kind == "swift_library":
                n.swiftmodule = os.path.join(MODULES, n.module + ".swiftmodule")
                if n.generates_header:
                    hdr = os.path.join(MODULEMAPS, n.module, n.module + "-Swift.h")
                    mm = os.path.join(MODULEMAPS, n.module, "module.modulemap")
                    self.modulemap_files[mm] = 'module "%s.Swift" {\n    header "%s"\n    requires objc\n}\n' % (n.module, hdr)

        for p, c in sorted(self.synth_files.items()):
            w("build %s: synth" % ninja_esc(p))
        w("")

        all_phonies = []
        app_libs = []       # (lib path, alwayslink)
        app_prebuilt = []
        app_frameworks, app_weak, app_dylibs, app_linkopts = [], [], [], []
        app_closure = set()
        for root in ("//Telegram:Main", "//Telegram:Lib"):
            if root in self.nodes:
                app_closure.add(root)
                app_closure.update(self.nodes[root].closure)
        self.app_closure = app_closure   # resources.json lists it: the assembler takes `data` of these libraries only

        for lab in sorted(self.nodes):
            n = self.nodes[lab]
            w("# %s (%s)" % (lab, n.kind))
            for note in n.notes:
                w("#   note: %s" % note)
            phony_deps = []
            if n.hdrs_phony:
                ins = [self.ninja_input(h, "public header of %s not found" % lab) for h in n.hdrs + n.textual_hdrs]
                w("build %s: phony %s" % (n.hdrs_phony, " ".join(ninja_esc(i) for i in ins)))
            if n.kind == "xcframework_missing":
                stamp = os.path.join(LIB, n.name + ".missing")
                w("build %s: fail" % ninja_esc(stamp))
                w("  msg = %s: RecaptchaEnterprise.xcframework has no Mac Catalyst slice. Put a Swift stub module (sources defining module RecaptchaEnterprise) in third-party/recaptcha/catalyst-stub/ and re-run gen.py." % lab)
                w("build %s: phony %s" % (n.name, ninja_esc(stamp)))
                w("")
                all_phonies.append(n.name)
                n.phony = n.name
                continue
            if n.kind == "swift_library":
                self.emit_swift(n, swift_common, w)
            elif n.kind in ("objc_library", "cc_library"):
                self.emit_clang(n, clang_common, w)
            # archive
            if n.objs:
                n.lib = os.path.join(LIB, n.name + ".a")
                fl = os.path.join(PARAMS, n.name + ".objs")
                self.rsp_files[fl] = "\n".join(n.objs) + "\n"
                w("build %s: ar %s | %s" % (ninja_esc(n.lib), " ".join(ninja_esc(o) for o in n.objs), ninja_esc(fl)))
                w("  filelist = %s" % ninja_esc(fl))
                phony_deps.append(n.lib)
            for p in n.prebuilt:
                phony_deps.append(p)
            for d in n.deps:
                phony_deps.append(self.nodes[d].name)
            w("build %s: phony %s" % (n.name, " ".join(ninja_esc(p) for p in phony_deps)))
            w("")
            n.phony = n.name
            all_phonies.append(n.name)
            if lab in app_closure:
                if n.lib:
                    app_libs.append((n.lib, n.alwayslink))
                app_prebuilt += n.prebuilt
                app_frameworks += n.sdk_frameworks
                app_weak += n.weak_sdk_frameworks
                app_dylibs += n.sdk_dylibs
                app_linkopts += n.linkopts

        for p, msg in sorted(self.missing_edges.items()):
            w("build %s: missing_input" % ninja_esc(p))
            w("  msg = %s" % msg.replace("$", "$$").replace('"', "'"))
        w("")
        w("build all: phony %s" % " ".join(sorted(all_phonies)))
        w("build app: phony %s" % " ".join(sorted(self.nodes[l].name for l in app_closure)))
        w("default all")
        w("")
        self.emit_link(app_libs, app_prebuilt, app_frameworks, app_weak, app_dylibs, app_linkopts, app_closure, w)

    def obj_path(self, n, src, used):
        for root in (n.pkg_dir, WS, NATIVE, self.BIN, GEN):
            if src.startswith(root + "/"):
                rel = src[len(root) + 1:]
                break
        else:
            rel = os.path.basename(src)
        base = re.sub(r"[^A-Za-z0-9_.+-]", "_", rel.replace("/", "_"))
        cand = base + ".o"
        i = 1
        while cand in used:
            i += 1
            cand = "%s.%d.o" % (base, i)
        used.add(cand)
        return os.path.join(OBJ, n.name, cand)

    def emit_clang(self, n, clang_common, w):
        own = self.own_flags(n)
        copts = [self.fix_copt(t) for t in self.filter_warn_errors(n.copts)]
        cxxopts = [self.fix_copt(t) for t in self.filter_warn_errors(n.cxxopts)]
        c_copts = [t for t in copts if not re.match(r"^-std=(c|gnu)\+\+", t)]
        asm_copts = [t for t in copts if t.startswith(("-D", "-U", "-I", "-Wa,", "-f", "-iquote", "-isystem", "-include")) and not t.startswith("-std")]
        base = clang_common + own
        rsp_c = os.path.join(PARAMS, n.name + ".c.rsp")
        rsp_cxx = os.path.join(PARAMS, n.name + ".cxx.rsp")
        rsp_asm = os.path.join(PARAMS, n.name + ".asm.rsp")
        self.rsp_files[rsp_c] = "\n".join(rsp_quote(t) for t in base + c_copts) + "\n"
        self.rsp_files[rsp_cxx] = "\n".join(rsp_quote(t) for t in base + copts + cxxopts) + "\n"
        self.rsp_files[rsp_asm] = "\n".join(rsp_quote(t) for t in [t for t in clang_common if not t.startswith("-W")] + own + asm_copts) + "\n"
        is_objc = n.kind == "objc_library"
        arc = "-fno-objc-arc" not in n.copts
        objc_flags = ["-DOS_IOS", "-fno-autolink"] + (["-fobjc-arc"] if arc else [])
        # apple_support puts "-stdlib=libc++ -std=gnu++17" before copts for ObjC++ so that a target's
        # own -std= wins; the per-edge $lang flags come after @rsp here, so drop the default instead.
        explicit_std = any(t.startswith("-std=") for t in copts + cxxopts)
        objcxx_std = [] if explicit_std else ["-std=gnu++17"]
        used = set()
        label = ninja_esc(n.label)
        for src in n.srcs:
            e = ext_of(src)
            if e not in COMPILE_EXT:
                continue  # headers in srcs: private, resolved via -iquote <ws> / same directory
            if e in OBJC_EXT:
                rule, rsp, lang = "cc", rsp_c, ["-x", "objective-c"] + objc_flags
            elif e in OBJCXX_EXT:
                rule, rsp, lang = "cc", rsp_cxx, ["-x", "objective-c++", "-stdlib=libc++"] + objcxx_std + objc_flags
            elif e in C_EXT:
                rule, rsp, lang = "cc", rsp_c, ["-x", "c"]
            elif e in CXX_EXT:
                rule, rsp, lang = "cc", rsp_cxx, ["-x", "c++"]
            else:
                # .S and .s: both through the preprocessor (wamr's invokeNative_aarch64.s uses #ifndef
                # BH_PLATFORM_DARWIN and only assembles with -D from copts, as it does under Bazel)
                rule, rsp, lang = "cc", rsp_asm, ["-x", "assembler-with-cpp"]
            if not is_objc:
                lang = [t for t in lang if t not in ("-DOS_IOS", "-fno-autolink", "-fobjc-arc")]
            obj = self.obj_path(n, src, used)
            n.objs.append(obj)
            inp = self.ninja_input(src, "source of %s" % n.label)
            w("build %s: %s %s | %s" % (ninja_esc(obj), rule, ninja_esc(inp), ninja_esc(rsp)))
            w("  rsp = %s" % ninja_esc(rsp))
            w("  lang = %s" % " ".join(lang))
            w("  label = %s" % label)

    def emit_swift(self, n, swift_common, w):
        incs, defs, maps, swiftmods, hphonies = self.transitive(n)
        flags = list(swift_common)
        flags += ["-module-name", n.module, "-parse-as-library", "-emit-module",
                  "-emit-module-path", n.swiftmodule, "-emit-object", "-wmo",
                  "-num-threads", str(self.args.swift_threads)]
        ofm = os.path.join(PARAMS, n.name + ".ofm.json")
        flags += ["-output-file-map", ofm]
        if n.generates_header:
            flags += ["-emit-objc-header-path", os.path.join(MODULEMAPS, n.module, n.module + "-Swift.h")]
        for p in incs:
            flags += ["-Xcc", "-I" + p]
        for d in defs:
            flags += ["-Xcc", "-D" + d]
        for m in maps:
            flags += ["-Xcc", "-fmodule-map-file=" + m]
        flags += self.filter_warn_errors([self.fix_copt(t) for t in n.copts])
        used = set()
        ofm_map = {}
        srcs_in = []
        for src in n.srcs:
            if ext_of(src) != ".swift":
                continue
            obj = self.obj_path(n, src, used)
            n.objs.append(obj)
            ofm_map[src] = {"object": obj}
            srcs_in.append(self.ninja_input(src, "source of %s" % n.label))
        flags += list(ofm_map.keys())
        rsp = os.path.join(PARAMS, n.name + ".swift.rsp")
        self.rsp_files[rsp] = "\n".join(rsp_quote(t) for t in flags) + "\n"
        self.rsp_files[ofm] = json.dumps(ofm_map, indent=1, sort_keys=True) + "\n"
        implicit = [rsp, ofm] + swiftmods + maps + hphonies
        outs = n.objs + [n.swiftmodule]
        if not n.objs:
            w("build %s: fail" % ninja_esc(n.swiftmodule))
            w("  msg = %s has no Swift sources" % n.label)
            return
        w("build %s: swift %s | %s" % (" ".join(ninja_esc(o) for o in outs),
                                        " ".join(ninja_esc(s) for s in srcs_in),
                                        " ".join(ninja_esc(i) for i in implicit)))
        w("  rsp = %s" % ninja_esc(rsp))
        w("  label = %s" % ninja_esc(n.label))

    def emit_link(self, libs, prebuilt, frameworks, weak, dylibs, linkopts, closure, w):
        SDK = self.SDK
        IOSS = SDK + "/System/iOSSupport"
        exe = os.path.join(OUT, "Telegram")
        args = ["-target", TRIPLE, "-isysroot", SDK,
                "-iframework", IOSS + "/System/Library/Frameworks",
                "-F", IOSS + "/System/Library/Frameworks",
                # Match swiftc's macabi link search order. The macOS toolchain directory
                # contains the Swift compatibility archives; iOSSupport has the Catalyst overlays.
                "-L", self.SWIFT_LIB, "-L", os.path.join(os.path.dirname(self.SWIFT_LIB), "macosx"),
                "-L", IOSS + "/usr/lib/swift", "-L", SDK + "/usr/lib/swift",
                "-Xlinker", "-rpath", "-Xlinker", "/usr/lib/swift",
                "-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks",
                "-fobjc-link-runtime", "-ObjC", "-lc++", "-lz", "-liconv", "-lbz2", "-lresolv"]
        for lib, always in sorted(set(libs)):
            args += (["-Wl,-force_load", lib] if always else [lib])
        for p in sorted(set(prebuilt)):
            args.append(p)
        # frameworks: union of sdk_frameworks, deduplicated case-insensitively (LegacyComponents
        # spells "UIKIt"); the spelling that exists in the SDK wins.
        on_disk = set()
        for d in (IOSS + "/System/Library/Frameworks", SDK + "/System/Library/Frameworks"):
            try:
                on_disk.update(x[:-len(".framework")] for x in os.listdir(d) if x.endswith(".framework"))
            except OSError:
                pass
        by_lower = {}
        for f in sorted(set(frameworks)):
            # The iOS intro and video targets use GLKit only outside Catalyst.
            if f == "GLKit":
                continue
            cur = by_lower.get(f.lower())
            if cur is None or (f in on_disk and cur not in on_disk):
                by_lower[f.lower()] = f
        fw = sorted(by_lower.values())
        lower = set(by_lower)
        for f in fw:
            args += ["-framework", f]
        for f in sorted(set(weak)):
            if f.lower() not in lower:
                lower.add(f.lower())
                args += ["-weak_framework", f]
        seen = set(["-lc++", "-lz", "-liconv", "-lbz2", "-lresolv"])
        for d in sorted(set(dylibs)):
            tok = "-l" + (d[3:] if d.startswith("lib") else d)
            if tok not in seen:
                seen.add(tok)
                args.append(tok)
        # linkopts carry "-framework X" pairs; keep the ones not already listed
        i = 0
        while i < len(linkopts):
            tok = linkopts[i]
            if tok in ("-framework", "-weak_framework") and i + 1 < len(linkopts):
                name = linkopts[i + 1]
                if name.lower() not in lower:
                    lower.add(name.lower())
                    args += [tok, name]
                i += 2
                continue
            if tok.startswith("-defaultlib:") or tok == "-pthread":
                i += 1
                continue
            if tok not in seen:
                seen.add(tok)
                args.append(tok)
            i += 1
        rsp = os.path.join(PARAMS, "link.rsp")
        self.rsp_files[rsp] = "\n".join(rsp_quote(t) for t in args) + "\n"
        deps = [l for l, _ in libs] + list(prebuilt) + [rsp]
        w("# optional: link the app closure (Main + Lib) into a Mach-O executable (platform 6)")
        w("build %s: link | %s" % (ninja_esc(exe), " ".join(ninja_esc(d) for d in sorted(set(deps)))))
        w("  rsp = %s" % ninja_esc(rsp))
        w("build link: phony %s" % ninja_esc(exe))
        w("")

    # ---------------- resources.json ----------------
    def resolve_label_files(self, label):
        """Files behind a label: source file, filegroup (already expanded), genrule output."""
        t = self.by_label.get(label)
        if t is None and label in self.outputs_index:
            rule = self.outputs_index[label]
            d = self.resolve_label_files(rule)
            d["output_label"] = label
            d["producing_rule"] = rule
            rel = label[2:].replace(":", "/")
            d["generated"] = [self.gen_desc({"relpath": rel, "generating_rule": rule})]
            return d
        if t is None:
            # source file label //pkg:path
            pkg, _, name = label[2:].partition(":")
            p = os.path.join(WS, pkg, name)
            return {"label": label, "kind": "file", "files": [p], "exists": os.path.exists(p)}
        if t["rule_class"] in ("filegroup", "alias"):
            d = {"label": label, "kind": t["rule_class"], "files": list(t.get("srcs", []))}
            if t.get("srcs_generated"):
                d["generated"] = [self.gen_desc(g) for g in t["srcs_generated"]]
            return d
        if t["rule_class"] == "genrule":
            return {"label": label, "kind": "genrule", "generated": [self.gen_desc({"relpath": r, "generating_rule": label}) for r in t.get("outs_relpaths", [])], "cmd": (t.get("cmd") or "")[:400]}
        if t["rule_class"] == "plist_fragment":
            return {"label": label, "kind": "plist_fragment", "template": (t.get("other_attrs") or {}).get("template", "")}
        if t["rule_class"] == "apple_resource_bundle":
            return {"label": label, "kind": "apple_resource_bundle"}
        return {"label": label, "kind": t["rule_class"]}

    def gen_desc(self, g):
        p, ok = self.resolve_generated(g["relpath"])
        return {"relpath": g["relpath"], "generating_rule": g.get("generating_rule"), "path": p, "exists": ok}

    def write_resources(self):
        res = {"workspace": WS, "native_overlay": NATIVE, "bazel_bin_overlay": self.BIN, "bundles": [], "data": [], "app": None}
        bundle_users = collections.defaultdict(list)
        for t in self.targets:
            if t["kind"] in LIB_KINDS:
                for r in (t.get("data_rule_refs") or []):
                    bundle_users[r].append(t["label"])
        for t in sorted(self.targets, key=lambda x: x["label"]):
            if t["rule_class"] == "apple_resource_bundle":
                other = t.get("other_attrs") or {}
                # structured_resources keep their path under the bundle (minus strip_structured_resources_prefixes);
                # `resources` are flattened to the bundle root like rules_apple does.
                structured = []
                for l in other.get("structured_resources") or []:
                    structured += (self.resolve_label_files(l).get("files") or [])
                res["bundles"].append({
                    "label": t["label"], "name": t["label"].split(":")[1], "package": os.path.relpath(t["package_dir"], WS),
                    "bundle_name": other.get("bundle_name") or t["label"].split(":")[1],
                    "structured_resources": structured,
                    "strip_structured_resources_prefixes": other.get("strip_structured_resources_prefixes") or [],
                    "resources": t.get("resources", []),
                    "resources_generated": [self.gen_desc(g) for g in (t.get("resources_generated") or [])],
                    "infoplists": [self.resolve_label_files(l) for l in t.get("infoplists", [])],
                    "used_by": sorted(bundle_users.get(t["label"], [])),
                    "metal_sources": [p for p in t.get("resources", []) if p.endswith(".metal")],
                })
            if t["kind"] in LIB_KINDS and (t.get("data") or t.get("data_generated") or t.get("data_rule_refs") or t.get("resources")):
                res["data"].append({
                    "label": t["label"], "data": t.get("data", []), "resources": t.get("resources", []),
                    "data_generated": [self.gen_desc(g) for g in (t.get("data_generated") or [])],
                    "data_rule_refs": t.get("data_rule_refs", []), "data_labels": t.get("data_labels", []),
                    "data_rule_outputs": {lab: [self.gen_desc({"relpath": r, "generating_rule": lab}) for r in rels]
                                          for lab, rels in sorted(self.nodes[t["label"]].data_rule_outputs.items())},
                })
        app = self.app
        if app:
            a = {"label": app["label"], "bundle_id": app.get("bundle_id"), "minimum_os_version": app.get("minimum_os_version"),
                 "families": app.get("families"), "deps": app.get("deps")}
            for attr in ("infoplists", "app_icons", "alternate_icons", "strings", "resources", "frameworks", "extensions"):
                a[attr] = [self.resolve_label_files(l) for l in (app.get(attr) or [])]
            ent = app.get("entitlements")
            a["entitlements"] = self.resolve_label_files(ent) if ent else None
            a["select_branches"] = app.get("select_branches")
            a["closure"] = sorted(getattr(self, "app_closure", set()))
            for fw in a["frameworks"]:
                ft = self.by_label.get(fw["label"])
                if ft:
                    fw["deps"] = ft.get("deps")
                    fw["frameworks"] = ft.get("frameworks")
                    fw["infoplists"] = ft.get("infoplists")
                    fw["bundle_id"] = ft.get("bundle_id")
            for ex in a["extensions"]:
                et = self.by_label.get(ex["label"])
                if et:
                    ex["deps"] = et.get("deps")
                    ex["bundle_id"] = et.get("bundle_id")
                    ex["infoplists"] = et.get("infoplists")
                    ex["entitlements"] = et.get("entitlements")
            res["app"] = a
        write_if_changed(os.path.join(OUT, "resources.json"), json.dumps(res, indent=1, sort_keys=True) + "\n")

    # ---------------- driver ----------------
    def run(self):
        self.SDK = xcrun("--sdk", "macosx", "--show-sdk-path")
        self.CLANG = xcrun("-f", "clang")
        self.SWIFTC = xcrun("-f", "swiftc")
        self.LIBTOOL = xcrun("-f", "libtool")
        self.SWIFT_LIB = os.path.normpath(os.path.join(os.path.dirname(xcrun("--toolchain", "default", "-f", "swift")), "..", "lib", "swift", "maccatalyst"))
        self.load()
        self.build_nodes()
        self.emit()
        changed = 0
        for p, c in self.modulemap_files.items():
            changed += write_if_changed(p, c)
        for p, c in self.rsp_files.items():
            changed += write_if_changed(p, c)
        for p, c in self.synth_files.items():
            if not os.path.exists(p):
                write_if_changed(p, c)
        for d in (OBJ, LIB, MODULES, CLANG_CACHE, SWIFT_CACHE, os.path.join(OUT, "logs")):
            os.makedirs(d, exist_ok=True)
        write_if_changed(os.path.join(OUT, "build.ninja"), "\n".join(self.ninja) + "\n")
        self.write_resources()
        self.write_report()
        kinds = collections.Counter(n.kind for n in self.nodes.values())
        print("gen.py: %d nodes (%s); %d module maps; %d response files; %d missing-input edges; %d warnings"
              % (len(self.nodes), ", ".join("%s=%d" % kv for kv in sorted(kinds.items())),
                 len(self.modulemap_files), len(self.rsp_files), len(self.missing_edges), len(warnings)))

    def write_report(self):
        lines = ["# gen.py run report (machine written; see README.md)", ""]
        lines.append("## select() branches chosen")
        for k, c in sorted(self.select_log.items()):
            lines.append("- `%s`: %d time(s)" % (k, c))
        lines.append("")
        lines.append("## per-target select() resolution")
        for (lab, attr), v in sorted(self.select_choices.items()):
            lines.append("- `%s` `%s`: %s" % (lab, attr, v))
        lines.append("")
        lines.append("## missing inputs (edges that fail until produced)")
        for p, m in sorted(self.missing_edges.items()):
            lines.append("- `%s`: %s" % (os.path.relpath(p, OUT) if p.startswith(OUT) else p, m))
        lines.append("")
        lines.append("## warnings")
        for m in warnings:
            lines.append("- " + m)
        lines.append("")
        lines.append("## rule outputs (srcs/hdrs/data entries that name a rule; cache: %s, written by %s)"
                     % (os.path.relpath(self.args.rule_outputs, OUT), RULE_OUTPUTS_TOOL))
        for lab in sorted(self.rule_outputs_used):
            rules, users, kept, ignored = self.rule_outputs_used[lab]
            paths = self.rule_outputs.get(lab) or []
            lines.append("- `%s` (outputs of %s): %d cached file(s), %d used, %d ignored (not compilable); used by %s" % (
                lab, ", ".join("`%s`" % r for r in rules), len(paths), kept, ignored,
                ", ".join("`%s`.%s" % u for u in users)))
        unused = sorted(set(self.rule_outputs) - set(self.rule_outputs_used))
        if unused:
            lines.append("- cached but referenced by no library: %s" % ", ".join("`%s`" % u for u in unused))
        lines.append("")
        lines.append("## nodes")
        for lab in sorted(self.nodes):
            n = self.nodes[lab]
            lines.append("- `%s` kind=%s name=%s module=%s srcs=%d hdrs=%d deps=%d modulemap=%s%s" % (
                lab, n.kind, n.name, n.module, len(n.srcs), len(n.hdrs), len(n.deps),
                "yes" if n.modulemap else "no", (" notes: " + "; ".join(n.notes)) if n.notes else ""))
        write_if_changed(os.path.join(OUT, "gen-report.md"), "\n".join(lines) + "\n")


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--targets", default=TARGETS_DEFAULT, help="targets.json (default: catalyst-build/targets.json)")
    ap.add_argument("--bin", default=BIN_DEFAULT, help="iOS device bazel-bin used as overlay (2) for platform-neutral generated files")
    ap.add_argument("--rule-outputs", default=RULE_OUTPUTS_DEFAULT,
                    help="cache of `bazel cquery --output=files` per rule-referencing srcs/hdrs/data label, written by %s (default: catalyst-build/rule-outputs.json)" % RULE_OUTPUTS_TOOL)
    ap.add_argument("--strict", action="store_true", help="keep -Werror / -warnings-as-errors (default: stripped)")
    ap.add_argument("--swift-threads", type=int, default=4, help="-num-threads for swiftc -wmo (default 4)")
    ap.add_argument("--private-header-dirs", action="store_true",
                    help="also add the directories of headers listed in srcs to the target's own -I (Bazel does not; it relies on -iquote <workspace>)")
    args = ap.parse_args()
    if not os.path.exists(args.targets):
        sys.exit("gen.py: %s not found (run catalyst-build/tools/prepare-ios.py or pass --targets)" % args.targets)
    Generator(args).run()


if __name__ == "__main__":
    main()
