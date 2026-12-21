"""Bazel rules for the Lean sync core (submodules/TelegramCore/SyncCore).

The pinned toolchain (MODULE.bazel, `lean_toolchain`) runs inside the actions through `lean_build.py`, the driver
SwiftPM's generation script shares, so both produce the same C.
"""

# Copts of all Lean-generated C, as `leanc` compiles it, optimized in every configuration.
LEAN_C_COPTS = [
    "-O3",
    "-DNDEBUG",
    "-fstack-clash-protection",
    "-ffp-contract=off",
    "-fdata-sections",
    "-ffunction-sections",
    "-w",
]

LeanInfo = provider(
    doc = "A compiled Lean package.",
    fields = {
        "modules": "The package's module names, in compile order.",
        "oleans": "Depset of the .olean files of this package and its dependencies.",
        "olean_roots": "Depset of the directories to put on LEAN_PATH (this package's and its dependencies').",
        "c_files": "Depset of this package's generated C files (empty for proof modules).",
        "all_modules": "Depset of the module names of this package and its dependencies.",
    },
)

_TOOLCHAIN_ATTRS = {
    "_lean": attr.label(default = "@lean_toolchain//:bin/lean", allow_single_file = True, cfg = "exec"),
    "_runtime_libs": attr.label(default = "@lean_toolchain//:runtime_libs", cfg = "exec"),
    "_stdlib_oleans": attr.label(default = "@lean_toolchain//:stdlib_oleans", cfg = "exec"),
    "_driver": attr.label(default = "//build-system/lean:lean_build.py", allow_single_file = True),
    "_closure": attr.label(default = "//build-system/lean:closure.py", allow_single_file = True),
}

def _package_root(ctx):
    if ctx.attr.root == ".":
        return ctx.label.package
    return ctx.label.package + "/" + ctx.attr.root

def _module_path(src, root):
    """`SyncCore/Sequence` for `<root>/SyncCore/Sequence.lean`."""
    if not src.short_path.startswith(root + "/") or not src.basename.endswith(".lean"):
        fail("%s is not a .lean file under %s" % (src.short_path, root))
    return src.short_path[len(root) + 1:-len(".lean")]

def _toolchain_inputs(ctx):
    return [ctx.file._lean, ctx.file._driver, ctx.file._closure] + ctx.files._runtime_libs + ctx.files._stdlib_oleans

def _compile(ctx, emit_c, allowed_imports, stdlib_modules = None, extra_inputs = []):
    root = _package_root(ctx)
    out_dir = ctx.attr.name + ".lean"
    olean_root = "%s/%s/%s" % (ctx.bin_dir.path, ctx.label.package, out_dir)
    dep_infos = [dep[LeanInfo] for dep in ctx.attr.deps]
    dep_oleans = depset(transitive = [info.oleans for info in dep_infos])
    olean_roots = depset([olean_root], transitive = [info.olean_roots for info in dep_infos])
    lean_path = ":".join(olean_roots.to_list())

    modules = []
    own_oleans = []
    c_files = []
    # Every module's name, so each compile can refuse an import of a module listed after it: it would build only on an
    # older build's .olean left in the output tree (lean_build.py's `later_imports`).
    all_modules = [_module_path(src, root).replace("/", ".") for src in ctx.files.srcs]
    for index, src in enumerate(ctx.files.srcs):
        module_path = _module_path(src, root)
        # A generated source (the bindings' module) lives under the output tree: lean's --root must be there too.
        lean_root = src.root.path + "/" + root if src.root.path else root
        modules.append(module_path.replace("/", "."))
        olean = ctx.actions.declare_file("%s/%s.olean" % (out_dir, module_path))
        ilean = ctx.actions.declare_file("%s/%s.ilean" % (out_dir, module_path))
        outputs = [olean, ilean]
        arguments = [
            ctx.file._driver.path,
            "compile-module",
            "--lean", ctx.file._lean.path,
            "--root", lean_root,
            "--src", src.path,
            "--olean", olean.path,
            "--ilean", ilean.path,
            "--lean-path", lean_path,
        ]
        if emit_c:
            c_file = ctx.actions.declare_file("%s/%s.c" % (out_dir, module_path))
            outputs.append(c_file)
            c_files.append(c_file)
            arguments += ["--c", c_file.path]
        if allowed_imports:
            arguments += ["--allowed-imports", ",".join(allowed_imports)]
        if index + 1 < len(all_modules):
            arguments += ["--later-modules", ",".join(all_modules[index + 1:])]
        if emit_c and stdlib_modules:
            arguments += ["--stdlib-modules", stdlib_modules.path]
        ctx.actions.run_shell(
            command = 'exec python3 "$@"',
            arguments = arguments,
            inputs = depset(
                [src] + own_oleans + extra_inputs + ([stdlib_modules] if stdlib_modules else []) + _toolchain_inputs(ctx),
                transitive = [dep_oleans],
            ),
            outputs = outputs,
            mnemonic = "LeanCompile",
            progress_message = "Compiling Lean module %s" % modules[-1],
            use_default_shell_env = True,
        )
        own_oleans.append(olean)

    return LeanInfo(
        modules = modules,
        oleans = depset(own_oleans, transitive = [dep_oleans]),
        olean_roots = olean_roots,
        c_files = depset(c_files),
        all_modules = depset(modules, transitive = [info.all_modules for info in dep_infos]),
    )

def _lean_library_impl(ctx):
    info = _compile(ctx, emit_c = ctx.attr.emit_c, allowed_imports = ctx.attr.allowed_imports,
                    stdlib_modules = ctx.file.stdlib_modules,
                    extra_inputs = ctx.files._compiler_oleans if ctx.attr.uses_compiler else [])
    # A library that emits no C (a build tool, tests) builds its .oleans by default, so a `build_test` of it
    # elaborates its modules (and their `#guard`s).
    own = depset([f for f in info.oleans.to_list() if f.owner == ctx.label])
    return [info, DefaultInfo(files = info.c_files if ctx.attr.emit_c else own)]

lean_library = rule(
    doc = "Lean modules compiled to .olean and C, one action per module, in `srcs` order (a module may import " +
          "the ones before it and `deps`; an import of one listed after it fails its compile).",
    implementation = _lean_library_impl,
    attrs = dict({
        "srcs": attr.label_list(allow_files = [".lean"], mandatory = True),
        "deps": attr.label_list(providers = [LeanInfo]),
        "root": attr.string(default = ".", doc = "The package-relative directory module names are relative to."),
        "allowed_imports": attr.string_list(doc = "Module prefixes the modules may import; empty allows any."),
        "stdlib_modules": attr.label(
            allow_single_file = True,
            doc = "When set, the generated C calls `lean_sync_core_stdlib_init` (the shaker's initializer) in place " +
                  "of these standard-library modules' initializers.",
        ),
        "emit_c": attr.bool(default = True, doc = "False for modules that are never linked (build tools)."),
        "uses_compiler": attr.bool(default = False, doc = "The modules import `Lean` (the compiler as a library)."),
        "_compiler_oleans": attr.label(default = "@lean_toolchain//:compiler_oleans", cfg = "exec"),
    }, **_TOOLCHAIN_ATTRS),
)

def _lean_proof_check_impl(ctx):
    info = _compile(ctx, emit_c = False, allowed_imports = [])
    stamp = ctx.actions.declare_file(ctx.attr.name + ".stamp")
    sysroot = ctx.file._lean.dirname.rsplit("/", 1)[0]
    ctx.actions.run_shell(
        command = 'LEAN_PATH="$1"; shift; export LEAN_PATH; exec "$@"',
        arguments = [":".join(info.olean_roots.to_list()), ctx.file._lean.path, "--run", ctx.file.checker.path,
                     "--sysroot", sysroot, "--trailing", ctx.file.trailing.path, "--out", stamp.path] + info.modules,
        inputs = depset(
            [ctx.file.checker, ctx.file.trailing] + _toolchain_inputs(ctx) + ctx.files._compiler_oleans,
            transitive = [info.oleans],
        ),
        outputs = [stamp],
        mnemonic = "LeanProofCheck",
        progress_message = "Checking the axioms of %s" % ", ".join(info.modules),
    )
    return [DefaultInfo(files = depset([stamp]))]

lean_proof_check = rule(
    doc = "Elaborates proof modules (which checks the proofs) and fails unless every theorem in them uses only " +
          "Lean's standard axioms, or is listed in `trailing`. Its output, a stamp, is an input of the C the app " +
          "links, so no build succeeds with a failing proof.",
    implementation = _lean_proof_check_impl,
    attrs = dict({
        "srcs": attr.label_list(allow_files = [".lean"], mandatory = True),
        "deps": attr.label_list(providers = [LeanInfo]),
        "root": attr.string(default = "."),
        "checker": attr.label(allow_single_file = [".lean"], mandatory = True),
        "trailing": attr.label(allow_single_file = True, mandatory = True),
        "_compiler_oleans": attr.label(default = "@lean_toolchain//:compiler_oleans", cfg = "exec"),
    }, **_TOOLCHAIN_ATTRS),
)

def _lean_stdlib_c_impl(ctx):
    sysroot = ctx.file._lean.dirname.rsplit("/", 1)[0]
    outputs = []
    for module in ctx.attr.modules:
        c_file = ctx.actions.declare_file("%s/%s.c" % (ctx.attr.name, module))
        ctx.actions.run_shell(
            command = 'exec python3 "$@"',
            arguments = [ctx.file._driver.path, "stdlib-module", "--lean", ctx.file._lean.path, "--sysroot", sysroot,
                         "--module", module, "--c", c_file.path],
            inputs = depset(_toolchain_inputs(ctx) + ctx.files._stdlib_sources),
            outputs = [c_file],
            mnemonic = "LeanStdlibC",
            progress_message = "Generating C for Lean's %s" % module,
            use_default_shell_env = True,
        )
        outputs.append(c_file)
    return [DefaultInfo(files = depset(outputs))]

lean_stdlib_c = rule(
    doc = "The C of standard-library modules, one action per module, with their `_init_` functions made callable " +
          "(lean_build.py stdlib-module), for the shaker's initializer.",
    implementation = _lean_stdlib_c_impl,
    attrs = dict({
        "modules": attr.string_list(mandatory = True),
        "_stdlib_sources": attr.label(default = "@lean_toolchain//:stdlib_sources", cfg = "exec"),
    }, **_TOOLCHAIN_ATTRS),
)

def _shaker_inputs(ctx):
    info = ctx.attr.lib[LeanInfo]
    return depset(
        [ctx.file.shaker, ctx.file.runtime_exports] + _toolchain_inputs(ctx) + ctx.files._compiler_oleans +
        ctx.files._stdlib_c,
        transitive = [info.oleans],
    )

def _shaker_command(ctx, mode_arguments):
    info = ctx.attr.lib[LeanInfo]
    sysroot = ctx.file._lean.dirname.rsplit("/", 1)[0]
    stdlib_c_dir = ctx.files._stdlib_c[0].dirname
    return [":".join(info.olean_roots.to_list()), ctx.file._lean.path, "--run", ctx.file.shaker.path,
            "--sysroot", sysroot, "--modules", ",".join(info.all_modules.to_list()),
            "--runtime-exports", ctx.file.runtime_exports.path, "--stdlib-c", stdlib_c_dir] + mode_arguments

def _lean_shaker_impl(ctx):
    init_c = ctx.actions.declare_file(ctx.attr.name + "/lean_sync_core_stdlib_init.c")
    eager = ctx.actions.declare_file(ctx.attr.name + "/eager_globals.txt")
    ctx.actions.run_shell(
        command = 'LEAN_PATH="$1"; shift; export LEAN_PATH; exec "$@"',
        arguments = _shaker_command(ctx, ["--out-c", init_c.path, "--out-list", eager.path]),
        inputs = _shaker_inputs(ctx),
        outputs = [init_c, eager],
        mnemonic = "LeanShake",
        progress_message = "Shaking the standard library's initializers for %{label}",
    )
    return [DefaultInfo(files = depset([init_c, eager])), OutputGroupInfo(init_c = depset([init_c]),
                                                                           eager_globals = depset([eager]))]

def _lean_shaker_names_impl(ctx):
    names = ctx.actions.declare_file(ctx.attr.name + ".txt")
    ctx.actions.run_shell(
        command = 'LEAN_PATH="$1"; shift; export LEAN_PATH; exec "$@"',
        arguments = _shaker_command(ctx, ["--extra-imports", ",".join(ctx.attr.stdlib_roots), "--check-names",
                                          names.path]),
        inputs = _shaker_inputs(ctx),
        outputs = [names],
        mnemonic = "LeanShakeCheck",
        progress_message = "Checking the shaker's names for %{label}",
    )
    return [DefaultInfo(files = depset([names]))]

_SHAKER_ATTRS = dict({
    "lib": attr.label(providers = [LeanInfo], mandatory = True),
    "runtime_exports": attr.label(allow_single_file = True, mandatory = True),
    "shaker": attr.label(allow_single_file = [".lean"], mandatory = True),
    "_compiler_oleans": attr.label(default = "@lean_toolchain//:compiler_oleans", cfg = "exec"),
    "_stdlib_c": attr.label(default = "//build-system/lean:lean_stdlib_c"),
}, **_TOOLCHAIN_ATTRS)

_lean_shaker = rule(implementation = _lean_shaker_impl, attrs = _SHAKER_ATTRS)

_lean_shaker_names = rule(
    implementation = _lean_shaker_names_impl,
    attrs = dict({"stdlib_roots": attr.string_list(mandatory = True)}, **_SHAKER_ATTRS),
)

def lean_shaker(name, lib, runtime_exports, shaker, stdlib_roots = [], check_names = True, **kwargs):
    """`name`: the shaken initializer of the standard library for `lib` (`lean_sync_core_stdlib_init.c`, and
    `eager_globals.txt`, the constants it sets). `name + "_names"` (unless `check_names` is False): the check that
    every constant a standard-library initializer sets names an IR declaration, the join the shaker relies on (a file
    of problems, then `checked n`)."""
    _lean_shaker(name = name, lib = lib, runtime_exports = runtime_exports, shaker = shaker, **kwargs)
    if check_names:
        _lean_shaker_names(name = name + "_names", lib = lib, runtime_exports = runtime_exports, shaker = shaker,
                           stdlib_roots = stdlib_roots, **kwargs)

def _lean_bindings_impl(ctx):
    info = ctx.attr.lib[LeanInfo]
    sysroot = ctx.file._lean.dirname.rsplit("/", 1)[0]
    lean_out = ctx.actions.declare_file(ctx.attr.name + "/" + ctx.attr.export_module + ".lean")
    header = ctx.actions.declare_file(ctx.attr.name + "/" + ctx.attr.c_name + ".h")
    c_out = ctx.actions.declare_file(ctx.attr.name + "/" + ctx.attr.c_name + ".c")
    swift = ctx.actions.declare_file(ctx.attr.name + "/" + ctx.attr.c_name + ".swift")
    ctx.actions.run_shell(
        command = 'LEAN_PATH="$1"; shift; export LEAN_PATH; exec "$@"',
        arguments = [":".join(info.olean_roots.to_list()), ctx.file._lean.path, "--run", ctx.file.main.path,
                     "--sysroot", sysroot, "--spec-module", ctx.attr.spec_module, "--spec", ctx.attr.spec,
                     "--out-lean", lean_out.path, "--out-h", header.path, "--out-c", c_out.path,
                     "--out-swift", swift.path],
        inputs = depset(
            [ctx.file.main] + ctx.files.gates + _toolchain_inputs(ctx) + ctx.files._compiler_oleans,
            transitive = [info.oleans],
        ),
        outputs = [lean_out, header, c_out, swift],
        mnemonic = "LeanBindings",
        progress_message = "Generating the Swift bindings of %{label}",
    )
    return [
        DefaultInfo(files = depset([lean_out, header, c_out, swift])),
        OutputGroupInfo(lean = depset([lean_out]), header = depset([header]), c = depset([c_out]),
                        swift = depset([swift])),
    ]

lean_bindings = rule(
    doc = "Runs the bindings generator (`main`, with `lib`'s modules on LEAN_PATH) on the spec `spec` of " +
          "`spec_module`: the Lean export module, the C " +
          "wrappers, their header and the Swift wrappers (output groups `lean`, `c`, `header`, `swift`). `gates` " +
          "are inputs the generation waits for, such as the proof check's stamp.",
    implementation = _lean_bindings_impl,
    attrs = dict({
        "lib": attr.label(providers = [LeanInfo], mandatory = True),
        "main": attr.label(allow_single_file = [".lean"], mandatory = True),
        "gates": attr.label_list(allow_files = True),
        "spec_module": attr.string(default = "Bindings.Spec", doc = "The module that defines the spec."),
        "spec": attr.string(default = "Bindings.spec", doc = "The `Bindings.BindingSpec` constant to generate."),
        "export_module": attr.string(default = "SyncCoreExport"),
        "c_name": attr.string(default = "SyncCoreBindings"),
        "_compiler_oleans": attr.label(default = "@lean_toolchain//:compiler_oleans", cfg = "exec"),
    }, **_TOOLCHAIN_ATTRS),
)
