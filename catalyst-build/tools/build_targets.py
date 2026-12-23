import os
import sys
#!/usr/bin/env python3
"""Convert `bazel query deps(//Telegram:Telegram) --output=xml --noimplicit_deps` into targets.json.

Notes on the XML (verified on this repo's output):
  * glob() is already expanded: srcs/hdrs/data are explicit label lists.
  * select() is FLATTENED: every branch's values are unioned into one list. We therefore
    recover the raw select() text per attribute by parsing the BUILD file with Python's ast
    (Starlark BUILD syntax is a Python subset) at the rule's `location` line.
  * Only explicitly-set attributes appear; defaults are absent.
"""
import ast, json, os, re, sys, collections
import xml.etree.ElementTree as ET

WS = sys.argv[3] if len(sys.argv) > 3 else os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
XML = sys.argv[1]
OUT_JSON = sys.argv[2]

KIND_MAP = {"swift_library", "objc_library", "cc_library", "apple_resource_bundle", "genrule", "filegroup"}
LIST_ATTRS = ["srcs", "hdrs", "textual_hdrs", "deps", "copts", "cxxopts", "swiftc_opts", "defines", "includes",
              "sdk_frameworks", "weak_sdk_frameworks", "sdk_dylibs", "linkopts", "data", "resources", "features",
              "tags", "outs", "tools", "infoplists", "frameworks", "private_deps", "swiftc_inputs", "plugins",
              "exported_symbols_lists", "additional_linker_inputs", "crate_features", "rustc_flags",
              "proc_macro_deps", "compile_data", "xcframework_imports", "families"]
STR_ATTRS = ["module_name", "cmd", "cmd_bash", "generator_name", "generator_function", "generator_location",
             "crate_name", "crate_root", "edition", "minimum_os_version", "bundle_id", "extension_safe",
             "actual", "src", "language", "executable", "version"]
BOOL_ATTRS = ["alwayslink", "enable_modules", "generates_header", "testonly", "linkstatic", "extension_safe"]

root = ET.parse(XML).getroot()

source_files = {}      # label -> absolute path
generated_files = {}   # label -> generating rule label
rules = {}             # label -> element
for el in root:
    if el.tag == "source-file":
        loc = el.get("location")
        source_files[el.get("name")] = re.sub(r":\d+:\d+$", "", loc)
    elif el.tag == "generated-file":
        generated_files[el.get("name")] = el.get("generating-rule")
    elif el.tag == "rule":
        rules[el.get("name")] = el

def rule_location(el):
    loc = el.get("location")
    m = re.match(r"^(.*):(\d+):(\d+)$", loc)
    return m.group(1), int(m.group(2)), int(m.group(3))

def label_to_relpath(label):
    # //pkg:path -> pkg/path ; @@repo//pkg:path -> repo-relative
    repo, _, rest = label.partition("//")
    pkg, _, name = rest.partition(":")
    return repo, (pkg + "/" + name) if pkg else name

def attr_value(ch):
    tag = ch.tag
    if tag == "list":
        return [attr_value(c) for c in ch]
    if tag in ("string", "label"):
        return ch.get("value")
    if tag == "boolean":
        return ch.get("value") == "true"
    if tag == "int":
        return int(ch.get("value"))
    if tag == "dict":
        d = {}
        for pair in ch:
            k = pair.get("key")
            vals = [attr_value(c) for c in pair]
            d[k] = vals[0] if len(vals) == 1 else vals
        return d
    if tag == "tristate":
        return ch.get("value")
    if tag == "output":
        return ch.get("value")
    return ch.get("value")

def raw_attrs(el):
    d = {}
    outputs = []
    inputs = []
    for ch in el:
        if ch.tag == "rule-input":
            inputs.append(ch.get("name")); continue
        if ch.tag == "rule-output":
            outputs.append(ch.get("name")); continue
        if ch.tag == "visibility-label":
            continue
        d[ch.get("name")] = attr_value(ch)
    return d, inputs, outputs

# ---------- select() recovery from BUILD source ----------
_build_cache = {}
def parse_build(path):
    if path in _build_cache:
        return _build_cache[path]
    try:
        src = open(path, encoding="utf-8").read()
        tree = ast.parse(src)
    except Exception as e:
        _build_cache[path] = (None, None, str(e))
        return _build_cache[path]
    # module-level names bound to expressions containing select()
    select_names = {}
    for node in tree.body:
        if isinstance(node, ast.Assign):
            if contains_select(node.value, {}):
                for t in node.targets:
                    if isinstance(t, ast.Name):
                        select_names[t.id] = ast.get_source_segment(src, node.value)
    # second pass: names referencing select names transitively
    changed = True
    while changed:
        changed = False
        for node in tree.body:
            if isinstance(node, ast.Assign):
                if contains_select(node.value, select_names):
                    for t in node.targets:
                        if isinstance(t, ast.Name) and t.id not in select_names:
                            select_names[t.id] = ast.get_source_segment(src, node.value)
                            changed = True
    assigns = {}
    for node in tree.body:
        if isinstance(node, ast.Assign):
            for t in node.targets:
                if isinstance(t, ast.Name):
                    assigns[t.id] = node.value
    calls = {}
    for node in ast.walk(tree):
        if isinstance(node, ast.Call):
            calls.setdefault(node.lineno, []).append(node)
    _build_cache[path] = (src, (calls, select_names, assigns), None)
    return _build_cache[path]

def contains_select(node, select_names):
    for n in ast.walk(node):
        if isinstance(n, ast.Call) and isinstance(n.func, ast.Name) and n.func.id == "select":
            return True
        if isinstance(n, ast.Name) and n.id in select_names:
            return True
    return False

def select_branches_for(el):
    path, line, col = rule_location(el)
    src, info, err = parse_build(path)
    if src is None:
        return {"_error": "could not parse BUILD: %s" % err}
    calls, select_names, assigns = info
    cands = calls.get(line, [])
    # choose the outermost call on that line whose func name matches the rule class or a macro
    if not cands:
        return {}
    call = max(cands, key=lambda c: (c.end_lineno - c.lineno, -c.col_offset))
    result = {}
    for kw in call.keywords:
        if kw.arg and contains_select(kw.value, select_names):
            seg = ast.get_source_segment(src, kw.value)
            entry = {"raw": seg}
            # every module-level variable the expression refers to, transitively
            refs = {}
            todo = [n.id for n in ast.walk(kw.value) if isinstance(n, ast.Name) and n.id in assigns]
            while todo:
                r = todo.pop()
                if r in refs: continue
                refs[r] = ast.get_source_segment(src, assigns[r])
                todo += [n.id for n in ast.walk(assigns[r]) if isinstance(n, ast.Name) and n.id in assigns]
            if refs:
                entry["referenced_variables"] = refs
            result[kw.arg] = entry
    return result

# ---------- file resolution ----------
def resolve_files(labels, visited=None):
    """Expand labels to (source_paths, generated, unresolved)."""
    srcs, gens, unres = [], [], []
    if visited is None: visited = set()
    for lab in labels:
        if lab in source_files:
            srcs.append(source_files[lab])
        elif lab in generated_files:
            repo, rel = label_to_relpath(lab)
            gens.append({"label": lab, "generating_rule": generated_files[lab], "relpath": rel})
        elif lab in rules:
            if lab in visited:
                continue
            visited.add(lab)
            r = rules[lab]
            cls = r.get("class")
            d, inputs, outputs = raw_attrs(r)
            if cls == "filegroup":
                s, g, u = resolve_files(d.get("srcs", []), visited)
                srcs += s; gens += g; unres += u
            elif cls == "alias":
                s, g, u = resolve_files([d.get("actual")], visited)
                srcs += s; gens += g; unres += u
            elif outputs:
                for o in outputs:
                    repo, rel = label_to_relpath(o)
                    gens.append({"label": o, "generating_rule": lab, "relpath": rel})
            else:
                unres.append(lab)
        else:
            unres.append(lab)
    return srcs, gens, unres

def package_dir(el):
    path, _, _ = rule_location(el)
    return os.path.dirname(path)

targets = []
for label, el in rules.items():
    cls = el.get("class")
    d, inputs, outputs = raw_attrs(el)
    pkg = package_dir(el)
    kind = cls if cls in KIND_MAP else "other"
    t = collections.OrderedDict()
    t["label"] = label
    t["kind"] = kind
    t["rule_class"] = cls
    t["external"] = label.startswith("@")
    t["package_dir"] = pkg
    t["build_file"] = rule_location(el)[0]
    t["build_line"] = rule_location(el)[1]
    t["module_name"] = d.get("module_name")
    if cls in ("objc_library", "swift_library") and t["module_name"] is None:
        # derived name (rules_swift derive_swift_module_name / Bazel objc_library default):
        # package + name, non-identifier runs -> '_'
        repo, rel = label_to_relpath(label)
        t["module_name_derived"] = re.sub(r"[^A-Za-z0-9_]+", "_", rel).strip("_")
    for a in ("srcs", "hdrs", "textual_hdrs", "data", "resources", "non_arc_srcs"):
        if a in d:
            s, g, u = resolve_files(d[a])
            t[a] = s
            if g: t[a + "_generated"] = g
            if u: t[a + "_rule_refs"] = u
            if g or u: t[a + "_labels"] = d[a]
        else:
            t[a] = []
    t["deps"] = d.get("deps", [])
    for a in ("private_deps", "plugins"):
        if a in d: t[a] = d[a]
    t["copts"] = d.get("copts", [])
    t["cxxopts"] = d.get("cxxopts", [])
    t["swiftc_opts"] = d.get("copts", []) if cls == "swift_library" else []
    t["defines"] = d.get("defines", [])
    t["includes"] = [os.path.normpath(os.path.join(pkg, i)) for i in d.get("includes", [])]
    t["includes_raw"] = d.get("includes", [])
    t["sdk_frameworks"] = d.get("sdk_frameworks", [])
    t["weak_sdk_frameworks"] = d.get("weak_sdk_frameworks", [])
    t["sdk_dylibs"] = d.get("sdk_dylibs", [])
    t["linkopts"] = d.get("linkopts", [])
    # rules_swift attrs.bzl: generates_header = attr.bool(default = False); no target in this repo sets it
    t["generates_header"] = d.get("generates_header", False) if cls == "swift_library" else None
    t["generated_header_name"] = d.get("generated_header_name", None)
    t["alwayslink"] = d.get("alwayslink", False)
    t["enable_modules"] = d.get("enable_modules", False) if cls == "objc_library" else None
    t["features"] = d.get("features", [])
    t["tags"] = d.get("tags", [])
    t["testonly"] = d.get("testonly", False)
    if cls == "genrule":
        t["outs"] = outputs
        t["outs_relpaths"] = [label_to_relpath(o)[1] for o in outputs]
        t["cmd"] = d.get("cmd", d.get("cmd_bash"))
        t["tools"] = d.get("tools", [])
        t["executable"] = d.get("executable", False)
    if outputs and cls != "genrule":
        t["outputs"] = outputs
    if cls == "apple_resource_bundle":
        t["infoplists"] = d.get("infoplists", [])
    if cls in ("ios_framework", "ios_extension", "ios_application"):
        for a in ("bundle_id", "minimum_os_version", "infoplists", "frameworks", "extension_safe",
                  "exported_symbols_lists", "linkopts", "additional_linker_inputs", "families", "extensions", "resources", "strings", "app_icons", "alternate_icons", "entitlements", "provisioning_profile", "watch_application"):
            if a in d: t[a] = d[a]
    if cls == "alias":
        t["actual"] = d.get("actual")
    if cls.startswith("rust_") or cls.startswith("cargo_"):
        for a in ("crate_name", "crate_root", "edition", "crate_features", "rustc_flags", "proc_macro_deps", "compile_data", "version", "rustc_env_files", "build_script_env", "crate_type"):
            if a in d: t[a] = d[a]
    if cls == "apple_static_xcframework_import":
        t["xcframework_imports"] = d.get("xcframework_imports", [])
    # keep any attribute we did not explicitly map
    known = set(t.keys()) | {"name", "visibility", "generator_name", "generator_function", "generator_location", "copts", "module_name", "deps", "srcs", "hdrs", "includes", "data", "resources", "cmd", "cmd_bash", "outs", "tools", "executable", "infoplists", "textual_hdrs", "linkstatic"}
    extra = {k: v for k, v in d.items() if k not in known}
    if extra: t["other_attrs"] = extra
    if d.get("generator_function"):
        t["generator"] = {"function": d.get("generator_function"), "name": d.get("generator_name"), "location": d.get("generator_location")}
    if not t["external"]:
        sb = select_branches_for(el)
        if sb: t["select_branches"] = sb
    targets.append(t)

targets.sort(key=lambda t: (t["external"], t["label"]))
with open(OUT_JSON, "w") as f:
    json.dump(targets, f, indent=1)
print("targets:", len(targets), "source files:", len(source_files), "generated files:", len(generated_files))
