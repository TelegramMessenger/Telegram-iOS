#!/usr/bin/env python3
"""Keeps QuickJS inside the message-widget runtime's QuickJS backend, and JavaScriptCore inside its JSC backend.

The widget runtime talks to its JavaScript engine through an engine-neutral layer
(docs/superpowers/specs/2026-11-16-message-widgets-replaceable-js-engine-design.md). Only the QuickJS backend
(WidgetRuntime/Sources/Engine/QuickJS/) and its tests (WidgetRuntime/Tests/QuickJS/) may reference QuickJS: include its
headers or name its API (JS_* identifiers, JSValue, JSContext, JSRuntime, JSAtom, js_malloc, ...), the backend's
headers included, and its escape hatches (qjs::) count too. There are no exceptions: any other file that references
QuickJS fails. Comments and string literals do not count; an #include does.

In scope: C, C++, Objective-C and Swift sources under submodules/TelegramUI/Components/MessageWidget/.

Likewise only the JSC backend (WidgetRuntime/Sources/Engine/JSC/) and its tests
(WidgetRuntime/Tests/JSC/) may import it or name its API (spec §8).

Make.py runs this before `build` and `test`. To run it alone:
    python3 build-system/Make/QuickJSImportCheck.py [repository root]
"""

import os
import re
import subprocess
import sys

SCAN_ROOT = 'submodules/TelegramUI/Components/MessageWidget/'

EXEMPT_PREFIXES = (
    SCAN_ROOT + 'WidgetRuntime/Sources/Engine/QuickJS/',
    SCAN_ROOT + 'WidgetRuntime/Tests/QuickJS/',
)

JSC_EXEMPT_PREFIXES = (
    SCAN_ROOT + 'WidgetRuntime/Sources/Engine/JSC/',
    SCAN_ROOT + 'WidgetRuntime/Tests/JSC/',
)

EXTENSIONS = ('.h', '.hpp', '.c', '.cc', '.cpp', '.mm', '.m', '.swift')

# JavaScriptCore: an import of the framework (C, Objective-C, Swift), or its C API's names. QuickJS's JSValue, JSContext
# and JSRuntime never match: every JavaScriptCore name here has a suffix QuickJS does not use.
_JSC_INCLUDE_RE = re.compile(
    r'^[ \t]*(?:#[ \t]*(?:include|import)[ \t]*<JavaScriptCore/|@import[ \t]+JavaScriptCore\b|import[ \t]+JavaScriptCore\b)',
    re.MULTILINE)
_JSC_API_RE = re.compile(
    r'\bJS(?:Value|Object|String|Context|GlobalContext|Class|PropertyNameArray|PropertyNameAccumulator|ContextGroup)Ref\b'
    r'|\bJS(?:Value|Object|String|GlobalContext|Class|PropertyNameArray|PropertyNameAccumulator|ContextGroup)'
    r'(?:Make|Is|To|Get|Set|Has|Delete|Call|Create|Release|Retain|Protect|Unprotect|Equals|Copy|Add|Clear)[A-Za-z]*\b'
    r'|\bJSContext(?:GetGlobalObject|GetGroup|GetGlobalContext|Group[A-Za-z]*)\b'
    r'|\bJS(?:EvaluateScript|CheckScriptSyntax|GarbageCollect|ReportExtraMemoryCost|SynchronousGarbageCollectForDebugging)\b'
    r'|\bJS(?:VirtualMachine|ManagedValue|Export)\b')

# An #include or #import of a QuickJS header, on a line whose comments are already blanked.
_INCLUDE_RE = re.compile(r'^[ \t]*#[ \t]*(?:include|import)[ \t]*[<"][^>"\n]*quickjs[^>"\n]*[>"]', re.MULTILINE | re.IGNORECASE)
# QuickJS's API, in code whose comments and string literals are blanked. JSC's names (JSValueRef, JSContextRef,
# JSObjectMake, ...) never match: they have no `JS_` prefix and no word boundary after the shared stem.
_API_RE = re.compile(
    r'\bJS_[A-Za-z0-9_]+'
    r'|\bqjs::'  # the backend's escape hatches (Sources/Engine/QuickJS/QuickJSCx.h)
    r'|\b(?:JSValue|JSValueConst|JSContext|JSRuntime|JSAtom|JSClassID|JSCFunction|JSStringView'
    r'|js_malloc|js_free|js_malloc_rt|js_free_rt)\b'
)

_STOPS = re.compile(r'//|/\*|"|\'')
_NOT_NEWLINE = re.compile(r'[^\n]')


def _blank(text):
    return _NOT_NEWLINE.sub(' ', text)


def strip(text, strings=True):
    """`text` with comments (and, when `strings`, string and character literals) blanked, newlines kept."""
    out = []
    i = 0
    n = len(text)
    while i < n:
        match = _STOPS.search(text, i)
        if match is None:
            out.append(text[i:])
            break
        out.append(text[i:match.start()])
        i = match.start()
        stop = match.group(0)
        if stop == '//':
            j = text.find('\n', i)
            j = n if j < 0 else j
            out.append(' ' * (j - i))
            i = j
        elif stop == '/*':
            j = text.find('*/', i + 2)
            j = n if j < 0 else j + 2
            out.append(_blank(text[i:j]))
            i = j
        else:
            j = i + 1
            while j < n and text[j] != stop and text[j] != '\n':
                j += 2 if text[j] == '\\' else 1
            j = min(j + 1, n) if j < n and text[j] == stop else j
            out.append(_blank(text[i:j]) if strings else text[i:j])
            i = j
    return ''.join(out)


def find_reference_line(text):
    """The 1-based line of the first QuickJS reference in a source text, or None."""
    lines = []
    include = _INCLUDE_RE.search(strip(text, strings=False))
    if include:
        lines.append(text.count('\n', 0, include.start()) + 1)
    api = _API_RE.search(strip(text))
    if api:
        lines.append(text.count('\n', 0, api.start()) + 1)
    return min(lines) if lines else None


def find_jsc_line(text):
    """The 1-based line of the first JavaScriptCore reference in a source text, or None."""
    lines = []
    include = _JSC_INCLUDE_RE.search(strip(text, strings=False))
    if include:
        lines.append(text.count('\n', 0, include.start()) + 1)
    api = _JSC_API_RE.search(strip(text))
    if api:
        lines.append(text.count('\n', 0, api.start()) + 1)
    return min(lines) if lines else None


def is_in_scope(path):
    return path.startswith(SCAN_ROOT) and path.endswith(EXTENSIONS) and not path.startswith(EXEMPT_PREFIXES)


def is_in_jsc_scope(path):
    return path.startswith(SCAN_ROOT) and path.endswith(EXTENSIONS) and not path.startswith(JSC_EXEMPT_PREFIXES)


def _git_paths(base_path):
    try:
        completed = subprocess.run(
            ['git', 'ls-files', '-z', '--cached', '--others', '--exclude-standard', '--', SCAN_ROOT],
            cwd=base_path, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, check=True,
        )
    except (OSError, subprocess.CalledProcessError):
        return None
    return [path for path in completed.stdout.decode('utf-8', 'surrogateescape').split('\0') if path]


def _walked_paths(base_path):
    paths = []
    for directory, subdirectories, filenames in os.walk(os.path.join(base_path, SCAN_ROOT)):
        subdirectories[:] = sorted(name for name in subdirectories if not name.startswith('bazel-'))
        for name in filenames:
            paths.append(os.path.relpath(os.path.join(directory, name), base_path).replace(os.sep, '/'))
    return paths


def _paths(base_path, use_git):
    if use_git is None:
        use_git = os.path.exists(os.path.join(base_path, '.git'))
    paths = _git_paths(base_path) if use_git else None
    if paths is None:
        paths = _walked_paths(base_path)
    return sorted(set(paths))


def jsc_references(base_path, use_git=None):
    """{path: line of its first JavaScriptCore reference} for every file outside the JSC backend that has one."""
    found = {}
    for path in _paths(base_path, use_git):
        full = os.path.join(base_path, path)
        if not is_in_jsc_scope(path) or not os.path.isfile(full):
            continue
        with open(full, 'rb') as f:
            data = f.read()
        if b'JS' not in data and b'JavaScriptCore' not in data:
            continue
        line = find_jsc_line(data.decode('utf-8', 'replace'))
        if line is not None:
            found[path] = line
    return found


def references(base_path, use_git=None):
    """{path: line of its first QuickJS reference} for every in-scope file that references QuickJS."""
    found = {}
    for path in _paths(base_path, use_git):
        full = os.path.join(base_path, path)
        if not is_in_scope(path) or not os.path.isfile(full):
            continue
        with open(full, 'rb') as f:
            data = f.read()
        if b'JS' not in data and b'js_' not in data and b'quickjs' not in data.lower() and b'qjs::' not in data:
            continue
        line = find_reference_line(data.decode('utf-8', 'replace'))
        if line is not None:
            found[path] = line
    return found


OUTSIDE = ('{path}:{line}: references QuickJS outside its backend. Use the engine layer (Sources/Engine/: Cx, '
           'Value, Held, String, Atom) instead; QuickJS belongs in WidgetRuntime/Sources/Engine/QuickJS/ and its tests '
           'in WidgetRuntime/Tests/QuickJS/.')
JSC_OUTSIDE = ('{path}:{line}: references JavaScriptCore outside its backend. Use the engine layer (Sources/Engine/); '
               'JavaScriptCore belongs in WidgetRuntime/Sources/Engine/JSC/.')


def check(base_path, use_git=None):
    """Every problem found, one printable line each. An empty list means the check passed."""
    found = references(base_path, use_git=use_git)
    errors = [OUTSIDE.format(path=path, line=found[path]) for path in sorted(found)]
    jsc = jsc_references(base_path, use_git=use_git)
    errors += [JSC_OUTSIDE.format(path=path, line=jsc[path]) for path in sorted(jsc)]
    return errors


def _emit(line):
    encoding = getattr(sys.stderr, 'encoding', None) or 'ascii'
    sys.stderr.write(line.encode(encoding, 'backslashreplace').decode(encoding) + '\n')


def run(base_path):
    """Print any problems to stderr and return the exit status (0 means the check passed)."""
    errors = check(base_path)
    if not errors:
        return 0
    _emit('QuickJSImportCheck: {} problem(s):'.format(len(errors)))
    for error in errors:
        _emit('  ' + error)
    return 1


if __name__ == '__main__':
    arguments = sys.argv[1:]
    if arguments and arguments[0] == '--list':
        for path in sorted(references(arguments[1] if len(arguments) > 1 else os.getcwd())):
            print(path)
        sys.exit(0)
    sys.exit(run(arguments[0] if arguments else os.getcwd()))
