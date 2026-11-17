#!/usr/bin/env python3
"""Keeps the JSC backend's JavaScriptCore imports to what each build may carry.

The message-widget runtime's JSC backend (WidgetRuntime/Sources/Engine/JSC/) is behind a compile-time switch,
`--define=wr_engine_jsc=1` (docs/superpowers/specs/2026-11-16-message-widgets-replaceable-js-engine-design.md, D11).
Make.py sets it for every configuration (SWITCH_CONFIGURATIONS), the uploaded release builds included: JSC ships in the
app (the user, 2026-11-17), and widgets run it when the server's `ios_widgets_engine` says so.

This check reads every Mach-O binary of the built .ipa with `xcrun dyld_info -imports`:
- without the switch (a build outside Make.py's configurations), any symbol bound to JavaScriptCore fails: nothing else
  in the app uses it;
- with it, each private function the backend declares (JSCPrivate.h) must be a weak import, or the app would not launch
  on a system without it;
- a release build (what CI uploads) must not import the debug-only ones (DEBUG_ONLY_PRIVATE_FUNCTIONS): fewer private
  functions for App Review.

Make.py runs it after `build`, on bazel-bin/Telegram/Telegram.ipa. To run it alone:
    python3 build-system/Make/JSCImportCheck.py <configuration> <.ipa, .app or Mach-O binary> ...
"""

import re
import subprocess
import sys

import ICUImportCheck

# The configurations that set the switch: every one Make.py builds (JSC ships; the user, 2026-11-17).
SWITCH_CONFIGURATIONS = ('debug_arm64', 'debug_sim_arm64', 'release_arm64', 'release_sim_arm64')
SWITCH_DEFINE = '--define=wr_engine_jsc=1'

PRIVATE_HEADER = 'submodules/TelegramUI/Components/MessageWidget/WidgetRuntime/Sources/Engine/JSC/JSCPrivate.h'
PRIVATE_FUNCTIONS = (
    'JSContextGroupSetExecutionTimeLimit',
    'JSGlobalContextSetUnhandledRejectionCallback',
    'JSSynchronousGarbageCollectForDebugging',
)

# Called only by tests (Cx::collectGarbage): compiled out of release builds (JSCPrivate.h, under NDEBUG).
DEBUG_ONLY_PRIVATE_FUNCTIONS = ('JSSynchronousGarbageCollectForDebugging',)

IMPORT_LINE = re.compile(r'^\s*0x[0-9A-Fa-f]+\s+_?(\S+?)((?:\s+\[[^\]]*\])*)\s+\(from JavaScriptCore\)\s*$')


def switch_set(configuration):
    return configuration in SWITCH_CONFIGURATIONS


def declared_private_functions(header_text):
    """The functions a header declares `__attribute__((weak_import))`."""
    return set(re.findall(r'__attribute__\(\(weak_import\)\)\s+[\w\s\*]+?\b(\w+)\s*\(', header_text))


def jsc_imports(dyld_info_output):
    """{symbol: whether it is a weak import} for every symbol `dyld_info -imports` lists as bound to JavaScriptCore."""
    found = {}
    for line in dyld_info_output.splitlines():
        match = IMPORT_LINE.match(line)
        if match:
            found[match.group(1)] = 'weak-import' in match.group(2)
    return found


def is_release(configuration):
    return configuration.startswith('release')


def problems(imports_by_binary, switch_set, release=False):
    """One printable line per binary that breaks the rule, given {binary: jsc_imports(...)}."""
    out = []
    for name in sorted(imports_by_binary):
        imports = imports_by_binary[name]
        if not switch_set:
            if imports:
                out.append('{} imports JavaScriptCore in a build without the JSC switch (spec D11: uploaded builds leave '
                           'it out until M3): {}'.format(name, ', '.join(sorted(imports))))
            continue
        strong = sorted(symbol for symbol in PRIVATE_FUNCTIONS if imports.get(symbol) is False)
        if strong:
            out.append('{} imports private JavaScriptCore functions strongly (JSCPrivate.h declares them weak_import, '
                       'so a system without them still launches): {}'.format(name, ', '.join(strong)))
        debug_only = sorted(symbol for symbol in DEBUG_ONLY_PRIVATE_FUNCTIONS if symbol in imports)
        if release and debug_only:
            out.append('{} imports debug-only private JavaScriptCore functions in a release build (JSCPrivate.h compiles '
                       'them out under NDEBUG): {}'.format(name, ', '.join(debug_only)))
    return out


def binary_imports(path):
    output = subprocess.run(['xcrun', 'dyld_info', '-imports', path], capture_output=True, text=True, check=True).stdout
    return jsc_imports(output)


def run(configuration, paths):
    imports = {}
    for name, binary in ICUImportCheck.each_binary(paths):
        imports[name] = binary_imports(binary)
    found = problems(imports, switch_set(configuration), release=is_release(configuration))
    for line in found:
        print('JSCImportCheck: ' + line)
    return 1 if found else 0


if __name__ == '__main__':
    if len(sys.argv) < 3:
        print(__doc__)
        sys.exit(2)
    sys.exit(run(sys.argv[1], sys.argv[2:]))
