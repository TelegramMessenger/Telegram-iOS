#!/usr/bin/env python3
"""Keeps QuickJS inside the message-widget runtime's QuickJS backend.

The widget runtime talks to its JavaScript engine through an engine-neutral layer
(docs/superpowers/specs/2026-11-16-message-widgets-replaceable-js-engine-design.md). Only the QuickJS backend
(WidgetRuntime/Sources/Engine/QuickJS/) and its tests (WidgetRuntime/Tests/QuickJS/) may reference QuickJS: include its
headers or name its API (JS_* identifiers, JSValue, JSContext, JSRuntime, JSAtom, js_malloc, ...), the backend's
headers included, and its escape hatches (qjs::) count too.

While the runtime moves off QuickJS, a file that still references it must be listed in
submodules/TelegramUI/Components/MessageWidget/WidgetRuntime/QuickJSAllowed.txt, and every listed file must still
reference it, so the list only shrinks. Comments and string literals do not count; an #include does.

In scope: C, C++, Objective-C and Swift sources under submodules/TelegramUI/Components/MessageWidget/.

Make.py runs this before `build` and `test`. To run it alone:
    python3 build-system/Make/QuickJSImportCheck.py [repository root]
"""

import os
import re
import subprocess
import sys

SCAN_ROOT = 'submodules/TelegramUI/Components/MessageWidget/'

ALLOWLIST_PATH = SCAN_ROOT + 'WidgetRuntime/QuickJSAllowed.txt'

EXEMPT_PREFIXES = (
    SCAN_ROOT + 'WidgetRuntime/Sources/Engine/QuickJS/',
    SCAN_ROOT + 'WidgetRuntime/Tests/QuickJS/',
)

EXTENSIONS = ('.h', '.hpp', '.c', '.cc', '.cpp', '.mm', '.m', '.swift')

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


def is_in_scope(path):
    return path.startswith(SCAN_ROOT) and path.endswith(EXTENSIONS) and not path.startswith(EXEMPT_PREFIXES)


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


def references(base_path, use_git=None):
    """{path: line of its first QuickJS reference} for every in-scope file that references QuickJS."""
    if use_git is None:
        use_git = os.path.exists(os.path.join(base_path, '.git'))
    paths = _git_paths(base_path) if use_git else None
    if paths is None:
        paths = _walked_paths(base_path)
    found = {}
    for path in sorted(set(paths)):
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


UNLISTED = ('{path}:{line}: references QuickJS outside its backend. Use the engine layer (Sources/Engine/: Cx, '
            'Value, Held, String, Atom) instead; QuickJS belongs in WidgetRuntime/Sources/Engine/QuickJS/. To allow '
            'it deliberately while the runtime moves off QuickJS, add the path to {list}.')
STALE = '{where}: {path} no longer references QuickJS; delete this line.'


def read_list(base_path):
    entries = []
    with open(os.path.join(base_path, ALLOWLIST_PATH), encoding='utf-8') as f:
        for number, line in enumerate(f, start=1):
            entry = line.strip()
            if entry and not entry.startswith('#'):
                entries.append((number, entry))
    return entries


def check(base_path, use_git=None):
    """Every problem found, one printable line each. An empty list means the check passed."""
    found = references(base_path, use_git=use_git)
    try:
        entries = read_list(base_path)
    except FileNotFoundError:
        return ['{} is missing.'.format(ALLOWLIST_PATH)]
    errors = []
    listed = {}
    previous = None
    for number, path in entries:
        where = '{}:{}'.format(ALLOWLIST_PATH, number)
        if path in listed:
            errors.append('{}: {} is listed twice; delete this line.'.format(where, path))
            continue
        listed[path] = number
        if previous is not None and path < previous:
            errors.append('{}: {} is out of order; keep the entries sorted.'.format(where, path))
        previous = path
    for path in sorted(found):
        if path not in listed:
            errors.append(UNLISTED.format(path=path, line=found[path], list=ALLOWLIST_PATH))
    for path, number in sorted(listed.items(), key=lambda item: item[1]):
        if path in found:
            continue
        where = '{}:{}'.format(ALLOWLIST_PATH, number)
        if os.path.isfile(os.path.join(base_path, path)):
            errors.append(STALE.format(where=where, path=path))
        else:
            errors.append('{}: {} no longer exists; delete this line.'.format(where, path))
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
