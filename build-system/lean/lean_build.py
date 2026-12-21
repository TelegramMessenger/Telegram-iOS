#!/usr/bin/env python3
"""The build driver for the Lean sync core, shared by Bazel's actions (lean.bzl) and SwiftPM's generation script
(submodules/TelegramCore/SyncCore/generate-swiftpm.sh), so both produce the same C.

Subcommands:
  compile-module  one module of a package: .olean, .ilean and (optionally) its C, after checking its imports.
  stdlib-module   one standard-library module's C, with its `_init_` functions made callable for the shaker.
  closure         the import closure of standard-library modules (closure.py).
"""

import argparse
import os
import re
import subprocess
import sys

import closure as closure_module
from closure import header_imports

# v4.34.1 prints "declaration uses `sorry`"; older versions quoted it with 'sorry'.
SORRY_WARNING = re.compile(r"declaration uses [`']sorry[`']")


def uses_sorry(output):
    return SORRY_WARNING.search(output) is not None


def is_allowed(module, prefixes):
    return any(module == p or module.startswith(p + '.') for p in prefixes)


def disallowed_imports(text, prefixes):
    """The imports of `text` that no prefix in `prefixes` allows; a prefix allows itself and its submodules."""
    return [m for m in header_imports(text) if not is_allowed(m, prefixes)]


def later_imports(text, later_modules):
    """The imports of `text` that name a module of `later_modules`: its own library's modules listed after it in
    `srcs`. A library compiles its sources in that order, each with only the earlier modules' .oleans as inputs, so such
    an import builds only on an older build's .olean left in the output tree, and fails on a clean one."""
    later = set(later_modules)
    return [m for m in header_imports(text) if m in later]


def init_function_name(module):
    """The C name of a module's initializer (`initialize_Std_Data_HashMap`); standard-library module names have no
    characters the emitter would escape."""
    return 'initialize_' + module.replace('.', '_')


def rewrite_stdlib_init_calls(text, stdlib_modules):
    """In a package module's C, every call to (and declaration of) a standard-library module's initializer goes to
    `lean_sync_core_stdlib_init` instead, the shaker's one initializer of exactly the reachable constants. Returns the
    text and the number of calls rewritten."""
    names = {init_function_name(m) for m in stdlib_modules}
    count = 0
    lines = []
    for line in text.split('\n'):
        match = re.match(r'^res = (initialize_\w+)\(builtin\);$', line)
        if match and match.group(1) in names:
            lines.append('res = lean_sync_core_stdlib_init(builtin);')
            count += 1
            continue
        match = re.match(r'^lean_object\* (initialize_\w+)\(uint8_t builtin\);$', line)
        if match and match.group(1) in names:
            lines.append('lean_object* lean_sync_core_stdlib_init(uint8_t builtin);')
            continue
        lines.append(line)
    return '\n'.join(lines), count


def compile_module(args):
    with open(args.src, encoding='utf-8') as f:
        text = f.read()
    if args.allowed_imports:
        bad = disallowed_imports(text, args.allowed_imports.split(','))
        if bad:
            sys.stderr.write('%s: imports outside %s: %s\n' % (args.src, args.allowed_imports, ', '.join(bad)))
            return 1
    if args.later_modules:
        later = later_imports(text, args.later_modules.split(','))
        if later:
            sys.stderr.write('%s: imports %s, listed after it in its library\'s srcs: move it before\n'
                             % (args.src, ', '.join(later)))
            return 1
    for out in (args.olean, args.ilean, args.c):
        if out:
            os.makedirs(os.path.dirname(out) or '.', exist_ok=True)
    command = [args.lean, '--root=' + args.root, '-o', args.olean, '-i', args.ilean]
    if args.c:
        command += ['-c', args.c]
    command.append(args.src)
    env = dict(os.environ)
    env['LEAN_PATH'] = args.lean_path
    result = subprocess.run(command, env=env, capture_output=True, text=True)
    sys.stdout.write(result.stdout)
    sys.stderr.write(result.stderr)
    if result.returncode != 0:
        return result.returncode
    if args.c and uses_sorry(result.stdout + result.stderr):
        sys.stderr.write('%s: a linked module may not use sorry\n' % args.src)
        return 1
    if args.c and args.stdlib_modules:
        with open(args.stdlib_modules) as f:
            stdlib = [line.strip() for line in f if line.strip()]
        with open(args.c, encoding='utf-8') as f:
            text, _ = rewrite_stdlib_init_calls(f.read(), stdlib)
        left = [name for name in re.findall(r'(initialize_\w+)\(builtin\)', text)
                if name in {init_function_name(m) for m in stdlib}]
        if left:
            sys.stderr.write('%s: standard-library initializer calls left: %s\n' % (args.src, ', '.join(left)))
            return 1
        with open(args.c, 'w', encoding='utf-8') as f:
            f.write(text)
    return 0


# An init function returns the constant's C type: `lean_object*`, or a scalar (`uint8_t`, `uint32_t`, `double`, ...).
STATIC_INIT = re.compile(r'^static ([A-Za-z_][A-Za-z_0-9]*\*?) _init_l_', re.M)
INIT_ASSIGNMENT = re.compile(r'^(l_\w+) = _init_(l_\w+)\(\);$', re.M)


def make_init_functions_callable(text):
    """Makes every `static <type> _init_l_…` function of a module's C callable from another file (the shaker's
    initializer calls them), closed-term ones included. Returns the text and the initializer assignments
    `l_X = _init_l_X();` whose init function is not defined as a callable `<type> _init_l_X(void)` here."""
    text = STATIC_INIT.sub(r'\1 _init_l_', text)
    problems = []
    for variable, init in INIT_ASSIGNMENT.findall(text):
        if not re.search(r'^[A-Za-z_][A-Za-z_0-9]*\*? _init_' + re.escape(init) + r'\(void\)', text, re.M):
            problems.append('%s = _init_%s(): no callable _init_%s' % (variable, init, init))
    return text, problems


def stdlib_module(args):
    source_root = os.path.join(args.sysroot, 'src', 'lean')
    source = os.path.join(source_root, *args.module.split('.')) + '.lean'
    os.makedirs(os.path.dirname(args.c) or '.', exist_ok=True)
    result = subprocess.run([args.lean, '--root=' + source_root, '-c', args.c, source], capture_output=True, text=True)
    if result.returncode != 0:
        sys.stdout.write(result.stdout)
        sys.stderr.write(result.stderr)
        return result.returncode
    with open(args.c, encoding='utf-8') as f:
        text, problems = make_init_functions_callable(f.read())
    if problems:
        sys.stderr.write('%s: %s\n' % (args.module, '; '.join(problems)))
        return 1
    with open(args.c, 'w', encoding='utf-8') as f:
        f.write(text)
    return 0


def closure_command(args):
    return closure_module.main(['--sysroot', args.sysroot, '--roots', args.roots])


def main(argv):
    parser = argparse.ArgumentParser(prog='lean_build.py')
    commands = parser.add_subparsers(dest='command', required=True)

    module = commands.add_parser('compile-module')
    module.add_argument('--lean', required=True)
    module.add_argument('--root', required=True)
    module.add_argument('--src', required=True)
    module.add_argument('--olean', required=True)
    module.add_argument('--ilean', required=True)
    module.add_argument('--c')
    module.add_argument('--lean-path', default='')
    module.add_argument('--allowed-imports', default='')
    module.add_argument('--later-modules', default='', help='its library\'s modules listed after it, comma-separated')
    module.add_argument('--stdlib-modules')
    module.set_defaults(run=compile_module)

    stdlib = commands.add_parser('stdlib-module')
    stdlib.add_argument('--lean', required=True)
    stdlib.add_argument('--sysroot', required=True)
    stdlib.add_argument('--module', required=True)
    stdlib.add_argument('--c', required=True)
    stdlib.set_defaults(run=stdlib_module)

    closure_parser = commands.add_parser('closure')
    closure_parser.add_argument('--sysroot', required=True)
    closure_parser.add_argument('--roots', required=True)
    closure_parser.set_defaults(run=closure_command)

    args = parser.parse_args(argv)
    return args.run(args)


if __name__ == '__main__':
    sys.exit(main(sys.argv[1:]))
