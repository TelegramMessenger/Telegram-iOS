#!/usr/bin/env python3
"""Keeps the JSC backend's JavaScriptCore imports to what each build may carry.

The message-widget runtime's JSC backend (WidgetRuntime/Sources/Engine/JSC/) is behind a compile-time switch,
`--define=wr_engine_jsc=1` (docs/superpowers/specs/2026-11-16-message-widgets-replaceable-js-engine-design.md, D11).
Make.py sets it for every configuration (SWITCH_CONFIGURATIONS), the uploaded release builds included: JSC ships in the
app (the user, 2026-11-17), and widgets run it unless the server's `ios_widgets_engine` says otherwise.

Only what the SDK's JavaScriptCore headers declare is public API. App Store review rejects a build that imports any
other of its symbols ("Non-public API usage"), and nothing fails before then: the SDK's JavaScriptCore.tbd exports
them, so a function declared by hand links. This check reads every Mach-O binary of the built .ipa with
`xcrun dyld_info -imports`:
- without the switch (a build outside Make.py's configurations), any symbol bound to JavaScriptCore fails: nothing else
  in the app uses it;
- with it, each private function the backend declares (JSCPrivate.h, debug builds only) must be a weak import, or the
  app would not launch on a system without it;
- a release build (what CI uploads) may import only what the SDK's JavaScriptCore headers declare; a debug build also
  the backend's debug-only private functions (DEBUG_ONLY_PRIVATE_FUNCTIONS), never another.

Make.py runs it after `build`, on bazel-bin/Telegram/Telegram.ipa. To run it alone:
    python3 build-system/Make/JSCImportCheck.py <configuration> <.ipa, .app or Mach-O binary> ...
"""

import glob
import os
import re
import subprocess
import sys

import ICUImportCheck

# The configurations that set the switch: every one Make.py builds (JSC ships; the user, 2026-11-17).
SWITCH_CONFIGURATIONS = ('debug_arm64', 'debug_sim_arm64', 'release_arm64', 'release_sim_arm64')
SWITCH_DEFINE = '--define=wr_engine_jsc=1'

PRIVATE_HEADER = 'submodules/TelegramUI/Components/MessageWidget/WidgetRuntime/Sources/Engine/JSC/JSCPrivate.h'
# Called only by tests (Cx::collectGarbage): compiled out of release builds (JSCPrivate.h, under NDEBUG).
DEBUG_ONLY_PRIVATE_FUNCTIONS = ('JSSynchronousGarbageCollectForDebugging',)
PRIVATE_FUNCTIONS = DEBUG_ONLY_PRIVATE_FUNCTIONS

IMPORT_LINE = re.compile(r'^\s*0x[0-9A-Fa-f]+\s+_?(\S+?)((?:\s+\[[^\]]*\])*)\s+\(from JavaScriptCore\)\s*$')
# An Objective-C class's symbol names the class.
OBJC_CLASS_PREFIX = re.compile(r'^OBJC_(?:META)?CLASS_\$_')


def switch_set(configuration):
    return configuration in SWITCH_CONFIGURATIONS


def declared_private_functions(header_text):
    """The functions a header declares `__attribute__((weak_import))`."""
    return set(re.findall(r'__attribute__\(\(weak_import\)\)\s+[\w\s\*]+?\b(\w+)\s*\(', header_text))


def declared_names(header_texts):
    """Every name the code of `header_texts` mentions (comments left out): their functions, constants and classes."""
    names = set()
    for text in header_texts:
        text = re.sub(r'/\*.*?\*/', '', text, flags=re.S)
        text = re.sub(r'//[^\n]*', '', text)
        names.update(re.findall(r'\b[A-Za-z_]\w*\b', text))
    return names


def sdk_public_names():
    sdk = subprocess.run(['xcrun', '--sdk', 'iphoneos', '--show-sdk-path'], capture_output=True, text=True, check=True).stdout.strip()
    texts = []
    for path in sorted(glob.glob(os.path.join(sdk, 'System', 'Library', 'Frameworks', 'JavaScriptCore.framework', 'Headers', '*.h'))):
        with open(path, encoding='utf-8', errors='replace') as file:
            texts.append(file.read())
    if not texts:
        raise RuntimeError('no JavaScriptCore headers in the SDK at ' + sdk)
    return declared_names(texts)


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


def problems(imports_by_binary, switch_set, release=False, public_names=frozenset()):
    """One printable line per binary that breaks the rule, given {binary: jsc_imports(...)} and the names the SDK's
    JavaScriptCore headers declare (sdk_public_names())."""
    out = []
    for name in sorted(imports_by_binary):
        imports = imports_by_binary[name]
        if not switch_set:
            if imports:
                out.append('{} imports JavaScriptCore in a build without the JSC switch (spec D11): {}'.format(
                    name, ', '.join(sorted(imports))))
            continue
        strong = sorted(symbol for symbol in PRIVATE_FUNCTIONS if imports.get(symbol) is False)
        if strong:
            out.append('{} imports private JavaScriptCore functions strongly (JSCPrivate.h declares them weak_import, '
                       'so a system without them still launches): {}'.format(name, ', '.join(strong)))
        allowed = set(public_names) if release else set(public_names) | set(DEBUG_ONLY_PRIVATE_FUNCTIONS)
        private = sorted(symbol for symbol in imports if OBJC_CLASS_PREFIX.sub('', symbol) not in allowed)
        if private:
            out.append('{} imports JavaScriptCore functions no SDK header declares{} (App Store review rejects '
                       'non-public API; only what JavaScriptCore.framework/Headers declares may be called): {}'.format(
                           name, ' in a release build' if release else '', ', '.join(private)))
    return out


def binary_imports(path):
    output = subprocess.run(['xcrun', 'dyld_info', '-imports', path], capture_output=True, text=True, check=True).stdout
    return jsc_imports(output)


def run(configuration, paths):
    imports = {}
    for name, binary in ICUImportCheck.each_binary(paths):
        imports[name] = binary_imports(binary)
    switch = switch_set(configuration)
    public = sdk_public_names() if switch else frozenset()
    found = problems(imports, switch, release=is_release(configuration), public_names=public)
    for line in found:
        print('JSCImportCheck: ' + line)
    return 1 if found else 0


if __name__ == '__main__':
    if len(sys.argv) < 3:
        print(__doc__)
        sys.exit(2)
    sys.exit(run(sys.argv[1], sys.argv[2:]))
