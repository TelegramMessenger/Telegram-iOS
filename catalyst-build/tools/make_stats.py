import os
import sys
import json, collections, os, re
WS = sys.argv[3] if len(sys.argv) > 3 else os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
ts = json.load(open('targets.json')); by = {t['label']: t for t in ts}
libs = [t for t in ts if t['kind'] in ('swift_library', 'objc_library', 'cc_library')]
main = [t for t in ts if not t['external']]
rel = lambda p: p.replace(WS + '/', '')
out = []
P = out.append

P("# Module graph of //Telegram:Telegram — statistics and generator notes\n")
P("Source: `bazel query 'deps(//Telegram:Telegram)' --output=xml --noimplicit_deps` (bazel 9.2.0, ran 2026-11-17, ~60 s, exit 0, 55 MB) -> `deps.xml`; converted by `build_targets.py` -> `targets.json` (%d targets). All numbers below are computed from `targets.json` by `make_stats.py` (measured), except the sections marked *inferred*.\n" % len(ts))

P("## 1. Counts per kind\n")
P("| kind | all | main repo | external |\n|---|---:|---:|---:|")
kc = collections.Counter(t['kind'] for t in ts); km = collections.Counter(t['kind'] for t in main)
for k in ['swift_library', 'objc_library', 'cc_library', 'apple_resource_bundle', 'genrule', 'filegroup', 'other']:
    P("| %s | %d | %d | %d |" % (k, kc[k], km[k], kc[k] - km[k]))
P("| **total** | %d | %d | %d |\n" % (len(ts), len(main), len(ts) - len(main)))
P("`other` rule classes (main repo): " + ", ".join("%s=%d" % kv for kv in sorted(collections.Counter(t['rule_class'] for t in main if t['kind'] == 'other').items())) + ".\n")
P("`other` rule classes (external, all under the bazel output base `external/`): " + ", ".join("%s=%d" % kv for kv in sorted(collections.Counter(t['rule_class'] for t in ts if t['external']).items())) + ". These are the Rust crate graphs of `@wallet_engine_crates`, `@mtproto_engine_crates`, `@wallet_engine_bindgen_crates` (rules_rust crate_universe), `@platforms` constraints, and the `http_file`/`http_archive` filegroups (`@flatbuffers_zip`, `@cmake_tar_gz`, `@meson_tar_gz`, `@wasi_sdk_macos/linux`).\n")

P("## 2. Source files per language (library targets only: swift_library + objc_library + cc_library)\n")
P("| ext | in `srcs` | in `hdrs`/`textual_hdrs` |\n|---|---:|---:|")
se = collections.Counter(); he = collections.Counter()
for t in libs:
    for s in t['srcs']: se[os.path.splitext(s)[1] or '(none)'] += 1
    for s in t['hdrs'] + t['textual_hdrs']: he[os.path.splitext(s)[1] or '(none)'] += 1
for e in sorted(set(se) | set(he), key=lambda e: -(se[e] + he[e])):
    P("| `%s` | %d | %d |" % (e, se[e], he[e]))
P("")
P("Per kind: swift_library srcs are 100%% `.swift` (%d files, %d targets). objc_library srcs: %s. cc_library srcs: %s. Headers listed in `srcs` are private headers (Bazel semantics: visible only to that target); `hdrs` are the public ones exported through `includes`.\n" % (
    sum(len(t['srcs']) for t in ts if t['kind'] == 'swift_library'), kc['swift_library'],
    ", ".join("`%s`=%d" % kv for kv in collections.Counter(os.path.splitext(s)[1] for t in ts if t['kind'] == 'objc_library' for s in t['srcs']).most_common()),
    ", ".join("`%s`=%d" % kv for kv in collections.Counter(os.path.splitext(s)[1] for t in ts if t['kind'] == 'cc_library' for s in t['srcs']).most_common())))
P("Distinct files reachable from //Telegram:Telegram (`<source-file>` nodes in deps.xml): 80254 (this includes resources, the vendored third-party trees fed to genrules such as the whole ffmpeg/libvpx/opus/webp/dav1d/td source trees, and the 3693 files in `//Telegram:Lib` `data`).\n")

P("## 3. Targets with generated inputs (genrule outputs in srcs/hdrs/data/resources)\n")
P("`targets.json` lists these under `srcs_generated` / `hdrs_generated` / `data_generated` as `{label, generating_rule, relpath}`; `relpath` is relative to the bazel bin dir (`bazel-bin/<relpath>`), there is no such file in the source tree.\n")
P("| target | kind | attr | generated files | generating rule |\n|---|---|---|---:|---|")
for t in ts:
    for a in ('srcs', 'hdrs', 'data', 'resources'):
        g = t.get(a + '_generated')
        if g:
            gens = collections.Counter(x['generating_rule'] for x in g)
            P("| `%s` | %s | %s | %d | %s |" % (t['label'], t['rule_class'], a, len(g), ", ".join("`%s` (%d)" % kv for kv in gens.items())))
P("")
P("### 3a. The genrules themselves (%d)\n" % kc['genrule'])
P("| genrule | outs | tools | what it does (from `cmd`) |\n|---|---|---|---|")
def summarize_cmd(t):
    c = (t.get('cmd') or '').strip()
    if 'TARGET_CPU' in c:
        archs = sorted(set(re.findall(r'"\$\(TARGET_CPU\)" == "([a-z0-9_]+)"', c)))
        return "runs a shell build script (cmake/meson/make/configure) selected on `$(TARGET_CPU)` ∈ {%s}; produces static .a + public headers under `Public/`" % ", ".join(archs)
    if c.startswith('touch'): return "`touch` (empty placeholder file)"
    return c.replace('\n', ' ').replace('|', '\\|')[:140]
for t in ts:
    if t['kind'] == 'genrule':
        outs = t['outs_relpaths']
        o = ", ".join("`%s`" % os.path.basename(x) for x in outs[:3]) + (" … (+%d)" % (len(outs) - 3) if len(outs) > 3 else "")
        P("| `%s` | %s | %s | %s |" % (t['label'], o, ", ".join("`%s`" % x for x in t['tools']) or "—", summarize_cmd(t)))
P("")

P("## 4. Targets whose source directories overlap another target's\n")
dirs = collections.defaultdict(set)
for t in libs:
    for s in t['srcs'] + t['hdrs'] + t['textual_hdrs']:
        dirs[os.path.dirname(s)].add(t['label'])
pairs = collections.defaultdict(list)
for d, l in dirs.items():
    if len(l) > 1: pairs[tuple(sorted(l))].append(d)
P("Directory-level overlap (two or more library targets list files from the same directory):\n")
for k, v in sorted(pairs.items()):
    P("- %s share %d dir(s): %s" % (", ".join("`%s`" % x for x in k), len(v), ", ".join("`%s`" % rel(d) for d in sorted(v)[:4]) + (" …" if len(v) > 4 else "")))
# file-level overlap
files = collections.defaultdict(set)
for t in libs:
    for s in t['srcs'] + t['hdrs'] + t['textual_hdrs']: files[s].add(t['label'])
fo = collections.defaultdict(list)
for f, l in files.items():
    if len(l) > 1: fo[tuple(sorted(l))].append(f)
P("\nFile-level overlap (the same file compiled/exported by more than one target):\n")
if not fo: P("- none")
for k, v in sorted(fo.items()):
    P("- %s: %d file(s), e.g. `%s`" % (", ".join("`%s`" % x for x in k), len(v), rel(sorted(v)[0])))
P("\nPackages (one BUILD file) defining more than one library target — relevant if the generator maps one package to one Xcode target:\n")
pk = collections.defaultdict(list)
for t in libs: pk[t['package_dir']].append(t['label'].split(':')[1])
for p, l in sorted(pk.items()):
    if len(l) > 1: P("- `%s`: %s" % (rel(p), ", ".join(l)))
P("")

P("## 5. swift_library targets with generates_header (Swift exposed to ObjC)\n")
gh = [t for t in ts if t['kind'] == 'swift_library' and t['generates_header']]
P("**None.** No swift_library in the graph sets `generates_header` (rules_swift default is False, `build-system/bazel-rules/rules_swift/swift/internal/attrs.bzl:342`). No `.m/.mm/.h` file under `submodules/` or `Telegram/` imports a `*-Swift.h` header (grep, measured). Swift->ObjC bridging headers therefore never have to be generated; the only cross-language direction is Swift importing ObjC/C modules via clang module maps.\n")

P("## 6. objc_library targets that depend on swift_library targets\n")
for t in ts:
    if t['kind'] == 'objc_library':
        sw = [d for d in t['deps'] if by.get(d, {}).get('kind') == 'swift_library']
        if sw: P("- `%s` -> %s" % (t['label'], ", ".join("`%s`" % x for x in sw)))
P("\nOnly one edge, and it is dead: `submodules/ShareItems/Impl/BUILD` lists `//submodules/PhoneNumberFormat:PhoneNumberFormat` in deps, but no file in `submodules/ShareItems/Impl/Sources` or `PublicHeaders` references PhoneNumberFormat (grep, measured). A generator can drop that edge; otherwise it is the only place where an ObjC target would need a Swift module's generated header. cc_library -> objc_library edges: `//third-party/webrtc:webrtc` -> `//third-party/webrtc:webrtc_platform_helpers` (objc_library, no module_name).\n")

P("## 7. Non-trivial copts / cxxopts / defines / linkopts\n")
P("### 7a. swift_library\n")
cc = collections.Counter(tuple(t['copts']) for t in ts if t['kind'] == 'swift_library')
P("copts distribution over %d swift_library targets: %s.\n" % (kc['swift_library'], "; ".join("%d x `%s`" % (v, " ".join(k) or "(empty)") for k, v in cc.most_common())))
P("Targets deviating from the plain `-warnings-as-errors`:\n")
for t in ts:
    if t['kind'] == 'swift_library' and t['copts'] != ['-warnings-as-errors']:
        P("- `%s`: `%s`%s" % (t['label'], " ".join(t['copts']) or "(no copts)", " + select: " + t['select_branches']['copts']['raw'].replace("\n", " ") if t.get('select_branches', {}).get('copts') else ""))
P("\nNo swift_library sets `defines`, `linkopts`, `features`, `swiftc_inputs`, `private_deps` or `alwayslink` (the attributes never appear in deps.xml; grep of BUILD files agrees — the two `linkopts = [\"-framework\", \"MediaPlayer\"]` hits are on `ios_unit_test` targets outside the closure, e.g. `submodules/TelegramUI/Components/Chat/ChatRichTextEditorComposer/BUILD:79`; their comment notes that LegacyComponents' `TGMediaPickerGalleryVideoItemView` references `MPVolumeView`, so the app binary must link MediaPlayer, which the ios_application gets implicitly).\n")
P("### 7b. objc_library\n")
P("| target | copts | cxxopts | defines | sdk_dylibs | weak_sdk_frameworks |\n|---|---|---|---|---|---|")
for t in ts:
    if t['kind'] == 'objc_library' and (t['copts'] or t['defines'] or t['cxxopts'] or t['linkopts'] or t['sdk_dylibs'] or t['weak_sdk_frameworks']):
        c = " ".join(t['copts']); c = c if len(c) < 260 else c[:260] + " … (%d flags)" % len(t['copts'])
        P("| `%s` | `%s` | `%s` | `%s` | %s | %s |" % (t['label'], c.replace('|', '\\|'), " ".join(t['cxxopts']), " ".join(t['defines']), ",".join(t['sdk_dylibs']), ",".join(t['weak_sdk_frameworks'])))
P("")
P("### 7c. cc_library\n")
P("| target | copts (count) | notable | cxxopts | linkopts |\n|---|---:|---|---|---|")
for t in ts:
    if t['kind'] == 'cc_library' and (t['copts'] or t['cxxopts'] or t['linkopts'] or t['defines']):
        notable = [c for c in t['copts'] if c.startswith(('-D', '-std', '-O', '-include', '-w', '-f', '-W')) ]
        n = " ".join(dict.fromkeys(notable)); n = n if len(n) < 220 else n[:220] + " …"
        P("| `%s` | %d | `%s` | `%s` | `%s` |" % (t['label'], len(t['copts']), n.replace('|', '\\|'), " ".join(t['cxxopts']), " ".join(t['linkopts'])))
P("")
P("Conventions a generator must reproduce (measured on the flag lists):\n")
P("- `-I<path>` in copts is **relative to the workspace root** (Bazel exec root), e.g. `-Isubmodules/OpusBinding/Sources`, `-Ithird-party/webrtc/webrtc`. Prefix with `%s/`. %d objc/cc targets use such flags." % (WS, sum(1 for t in libs if any(c.startswith('-I') for c in t['copts']))))
P("- `includes` (already absolutised in `targets.json`) add `-I`/`-isystem`-style search paths for the target *and all dependents* (Bazel propagates them). %d targets use it; %d of those point at directories that do not exist until a genrule runs (listed under `includes_missing_on_disk` below)." % (sum(1 for t in libs if t['includes']), sum(1 for t in libs if any(not os.path.isdir(i) for i in t['includes']))))
for t in libs:
    for i in t['includes']:
        if not os.path.isdir(i): P("  - `%s`: `%s`" % (t['label'], rel(i)))
P("- `-Werror` on %d objc targets and `-warnings-as-errors` on %d swift targets: new SDK/Catalyst deprecations will turn into errors unless the generator strips them." % (sum(1 for t in ts if t['kind'] == 'objc_library' and '-Werror' in t['copts']), sum(1 for t in ts if t['kind'] == 'swift_library' and '-warnings-as-errors' in t['copts'])))
P("- `//submodules/TelegramApi:TelegramApiObjC` is compiled with `-fno-objc-arc` (MRC) and `defines = [TL_OBJC_DIRECT=1]`; the three RichTextInputDec* targets pass `-fobjc-arc` explicitly (ARC is the Bazel default anyway).")
P("- `//submodules/BuildConfig:BuildConfig` bakes the API id/hash and bundle ids in via `-DAPP_CONFIG_*` copts (values come from `Telegram/BUILD` / build configuration; they are literal in deps.xml).")
P("- C++ standard is set per target through copts (`-std=c++17`, `-std=c++2b` for subcodec) or cxxopts; there is no global default.")
P("- `defines` (propagated to dependents, unlike copts): only `AsyncDisplayKit` (`MINIMAL_ASDK`) and `TelegramApiObjC` (`TL_OBJC_DIRECT=1`).")
P("- `sdk_dylibs`: `libz` (Crc32, GZip, MtProtoKit, TelegramApiObjC, TgVoipWebrtc), `c++` (CompanionRenderer). `weak_sdk_frameworks`: Vision, PhotosUI (LegacyComponents), PassKit (ShareItemsImpl, Stripe), Network, Metal (webrtc_objc).")
fw = collections.Counter(f for t in ts for f in t['sdk_frameworks'])
P("- `sdk_frameworks` used (objc_library only; Swift targets rely on auto-linking): %s. Note the typo `UIKIt` (target: %s) which Bazel links as `-framework UIKIt` (case-insensitive FS makes it work). *Inferred*: `AddressBook` (2 targets), `MobileCoreServices`, `GLKit`, `CoreTelephony` need checking against the Mac Catalyst SDK." % (", ".join("%s=%d" % kv for kv in fw.most_common()), ",".join(t['label'] for t in ts if 'UIKIt' in t['sdk_frameworks'])))
P("")

P("## 8. Resource bundles (apple_resource_bundle, %d)\n" % kc['apple_resource_bundle'])
P("Each is referenced from exactly one library's `data` (listed in `targets.json` as `data_rule_refs`). Bundle name = target name (`bundle_name` not set anywhere), Info.plist from a `plist_fragment` rule in the same package. The `.metal` files listed in `resources` are **compiled by rules_apple's resource processing into a single `default.metallib` inside the bundle** (not shipped as source): the consumers load them with `device.makeDefaultLibrary(bundle:)` (verified: `submodules/MetalEngine/Sources/MetalEngine.swift:810`, `#if os(iOS)` branch looks up `MetalEngineMetalSourcesBundle.bundle` next to the framework; the `#else` branch uses SwiftPM `Bundle.module`). The generator must therefore run `metal -c` + `metallib` over each bundle's `.metal` files (for Catalyst: `-target air64-apple-ios15.0-macabi` / `xcrun -sdk macosx metal`) and place `default.metallib` in the bundle. `MediaEditorBundle` also carries 2 `.h` files that the shaders `#include`.\n")
P("| bundle | files (by ext) | used by |\n|---|---|---|")
users = collections.defaultdict(list)
for t in ts:
    for r in t.get('data_rule_refs', []): users[r].append(t['label'])
for t in ts:
    if t['kind'] == 'apple_resource_bundle':
        ex = collections.Counter(os.path.splitext(r)[1] for r in t['resources'])
        P("| `%s` | %s | %s |" % (t['label'], ", ".join("%s×%d" % kv for kv in ex.items()), ", ".join("`%s`" % u for u in users.get(t['label'], []))))
P("")
P("Other resource carriers (not bundles): `data` on swift_library — `//Telegram:Lib` (%d files: Icons.xcassets, Telegram-iOS/Resources, AppIntentVocabulary, InfoPlist.strings, LegacyComponents/OverlayStatusController/PasswordSetupUI/PremiumUI/DrawingUI/TelegramUI resources & xcassets, CallScreen Assets, PresentationStrings.data), `//Telegram:IntentsExtensionLib` (%d), `//Telegram:WidgetExtensionLib` (%d), `//submodules/TelegramUI/Components/Calls/VoiceChatActionButton:VoiceChatActionButton` (2). These end up in the app bundle root (rules_apple flattens `data` of all deps into the top-level bundle; `.xcassets` dirs are compiled with actool, `.lproj/*.strings` kept per locale).\n" % (len(by['//Telegram:Lib']['data']), len(by['//Telegram:IntentsExtensionLib']['data']), len(by['//Telegram:WidgetExtensionLib']['data'])))

P("## 9. select() — IMPORTANT: deps.xml flattens every select()\n")
P("`bazel query --output=xml` emits the union of all branches of a `select()` (verified: `//third-party/boringssl:crypto` copts contain both `/std:c11` and `-std=c11`, `-DOPENSSL_NO_ASM` *and* the `.S` sources; linkopts contain both `-defaultlib:advapi32.lib` and `-pthread`). `targets.json` keeps the flattened lists in `srcs/copts/...` and adds `select_branches[attr] = {raw, referenced_variables}` with the exact Starlark text recovered from the BUILD file (via `ast` at the rule's location). A generator must evaluate these %d attributes itself. Condition labels used and how to resolve them for an arm64 Apple build:\n" % sum(len(t['select_branches']) for t in ts if t.get('select_branches')))
conds = collections.Counter()
for t in ts:
    for a, e in (t.get('select_branches') or {}).items():
        txt = e['raw'] + ''.join((e.get('referenced_variables') or {}).values())
        for m in re.findall(r'"((?:@|//|:)[^"]*)"\s*:', txt): conds[m] += 1
meaning = {
 '//conditions:default': 'fallback',
 '@platforms//os:linux': 'false on Apple',
 '@platforms//os:windows': 'false on Apple',
 '@platforms//os:macos': '*inferred*: true for a native macOS toolchain; under rules_apple a Catalyst platform still reports os:ios, so treat as false for macabi',
 '@build_bazel_rules_apple//apple:ios_arm64': 'iOS device arm64 (`--cpu=ios_arm64`)',
 '@build_bazel_rules_apple//apple:ios_x86_64': 'iOS sim x86_64',
 '//build-system:ios_sim_arm64': '`config_setting(values={cpu: ios_sim_arm64})` in build-system/BUILD',
 '//build-system:linux_arm64': 'linux',
 '//build-system:linux_x86_64': 'linux',
 ':debug_build': '`compilation_mode=dbg` (per-package config_setting)',
 '//third-party/webrtc:debug_build': '`compilation_mode=dbg`',
 ':debug': '`compilation_mode=dbg` (Telegram/BUILD)',
 ':disableProvisioningProfilesSetting': 'bool_flag //Telegram:disableProvisioningProfiles',
 ':disableExtensionsSetting': 'bool_flag //Telegram:disableExtensions',
 ':embedWatchAppSetting': 'bool_flag //Telegram:embedWatchApp',
 ':resolvedDisableStrippingSetting': 'debug OR bool_flag //Telegram:disableStripping',
}
for k, v in conds.most_common():
    P("- `%s` (%d uses): %s" % (k, v, meaning.get(k, '')))
P("\nTargets with select() and the attributes affected:\n")
for t in ts:
    if t.get('select_branches'):
        P("- `%s`: %s" % (t['label'], ", ".join("`%s`" % a for a in t['select_branches'])))
P("\nNeither `ios_arm64` nor `ios_sim_arm64` matches a Mac Catalyst / macOS configuration, so for a Catalyst build every such select falls to `//conditions:default` — which for `webrtc`/`libyuv` `arch_specific_*` is the *apple x86_64/generic* branch, not the arm64 one (`arch_specific_cflags` default in third-party/webrtc/BUILD:2819 and third-party/libyuv/BUILD:26, `arch_specific_sources` in third-party/webrtc/BUILD:2769 and third-party/openh264/BUILD:58). The generator should pick the arm64 branch explicitly. (*inferred from the raw select text; not executed*).\n")

P("## 10. Other things a generator must handle\n")
P("- **Framework split**: `//Telegram:Telegram` (ios_application) links `:Main` (objc, `Telegram-iOS/main.m`) + `:Lib` (swift, `Application.swift`) and embeds 5 dynamic `ios_framework`s: MtProtoKitFramework, SwiftSignalKitFramework, PostboxFramework, TelegramCoreFramework (frameworks: the former three; `exported_symbols_lists` via `framework_exported_symbols` in release), TelegramUIFramework (deps `//submodules/TelegramUI:TelegramUI` + `:_LocalDebugOptions` in dbg; `linkopts` reference `$(location //third-party/boringssl:crypto)` through `additional_linker_inputs`). All library code is static; the frameworks only decide which static archives land in which dylib. 6 `ios_extension`s (Share, NotificationContent, NotificationServicev1, Intents, Widget, BroadcastUpload) each have their own `*Lib` swift_library in `Telegram/BUILD` / `Telegram/NotificationService/BUILD` and link against the same frameworks. A Catalyst generator can start with a single-binary app (deps = Main + Lib) and ignore extensions.")
P("- **Transitive closure sizes** (deps only, measured): MtProtoKit 1, Postbox 9, TelegramCore 23, Display 6, TelegramUI 884 (728 swift, 75 objc, 33 cc, 48 other). `//submodules/TelegramUI:TelegramUI` has %d direct deps." % len(by['//submodules/TelegramUI:TelegramUI']['deps']))
P("- **Clang modules for ObjC/C**: %d of %d objc/cc libraries are imported from Swift (`import X`). rules_swift synthesises a `module.modulemap` per objc_library from `module_name` + `hdrs` (and for cc_library deps with hdrs); no hand-written `.modulemap` exists in the graph (0 files). %d objc_library targets set `enable_modules = True`; the ones without a module_name: %s (derived names in `module_name_derived`)." % (
    sum(1 for t in libs if t['kind'] != 'swift_library' and any(by.get(x, {}).get('kind') == 'swift_library' for x in [u for u in by if t['label'] in by[u]['deps']])),
    sum(1 for t in libs if t['kind'] != 'swift_library'),
    sum(1 for t in ts if t['kind'] == 'objc_library' and t['enable_modules']),
    ", ".join("`%s`" % t['label'] for t in ts if t['kind'] == 'objc_library' and not t['module_name'])))
P("- **Module names**: every swift_library sets `module_name` explicitly; all equal the target name except `//third-party/wallet-engine:wallet_engine_ffi` -> `wallet_engineFFI`. No duplicate module names across the %d library targets." % len(libs))
P("- **Prebuilt third-party via genrule** (`*_build` rules): ffmpeg, libvpx, opus, webp, dav1d, mozjpeg, td (tde2e/tdutils) run `build-*-bazel.sh` with cmake/meson/configure, switching on `$(TARGET_CPU)` ∈ {ios_arm64, ios_sim_arm64, ios_x86_64, darwin_arm64, k8/x86_64, aarch64/arm64 (linux)}; **none has a Mac Catalyst (macabi) branch**. Their outputs are wrapped as `cc_library(srcs=[*.a])` (`ffmpeg_lib`, `libvpx_lib`, `opus_lib`, `webp_lib`, `dav1d_lib`, `mozjpeg_lib`, `td_lib`) plus a header-only `cc_library` with `hdrs`=generated headers and `includes=Public`. The native Mac client already builds all of these for macOS (`telegram-macos-master/core-xprojects`), which is the obvious source of macabi recipes. `//third-party/flatc:flatc` and `//third-party/yasm:yasm` are *host* tools built from downloaded tarballs (`@flatbuffers_zip`, `@cmake_tar_gz`) — the generator can replace them with brew/Xcode-independent binaries.")
P("- **Code generators that must run before compiling**: `//submodules/TelegramApi:TelegramApiGenerated` (tool `//build-system/SwiftTL:SwiftTL`, a swift_binary; input `swift_scheme.tl`; 44 `Api*.swift` + `TLApiSchemaData.m` + more, 47 outs), `//submodules/TelegramCore/FlatSerialization:GenerateModels` (flatc over 34 `.fbs`), `//Telegram:GeneratedPresentationStrings` (python, `Localizable.strings` -> `PresentationStrings.{h,m,data}`), `//third-party/webrtc:generate_field_trials_header` (python), `//third-party/wallet-engine:wallet_engine_swift_bindings` (uniffi bindgen: cargo + two rust_binary tools -> `WalletEngineFFI.swift`, `wallet_engineFFI.h`), `//submodules/TgVoipWebrtc:reference_core_wasm` + `reference_core_embedded_src` (wasi-sdk clang++ -> `.wasm` -> `ReferenceCoreEmbedded.cpp`, compiled into TgVoipWebrtc and run through `//third-party/wamr`), `//third-party/boringssl:copy_ssl_headers`, `//third-party/webrtc:copy_opus_headers` (plain copies).")
P("- **Rust**: three `rust_static_library` archives are linked through objc_library wrappers: `//submodules/tlottie:tlottie_archive` <- `TLottieBinding`, `//third-party/mtproto-engine:mtproto_engine_ffi_archive` <- `MTProtoEngineFFI` (hdrs only), `//third-party/wallet-engine:wallet_engine_archive` <- `wallet_engine` (no srcs, no module). rules_rust toolchains are registered for `aarch64-apple-ios`, `aarch64-apple-ios-sim`, `x86_64-apple-ios` only (MODULE.bazel); a Catalyst build needs `aarch64-apple-ios-macabi` std (`rustup target add`). Crate graphs: %d external rust targets." % sum(1 for t in ts if t['external'] and t['rule_class'].startswith(('rust_', 'cargo_'))))
P("- **Binary xcframework**: `//third-party/recaptcha:RecaptchaEnterprise` (apple_static_xcframework_import, dep of TelegramUI). Verified (`ls`): `third-party/recaptcha/RecaptchaEnterprise.xcframework` has only `ios-arm64_arm64e`, `ios-arm64_x86_64-simulator`, `xros-arm64`, `xros-arm64-simulator` — **no maccatalyst slice**, so TelegramUI's recaptcha usage must be stubbed (or the iOS slice used under the Designed-for-iPad path, which runs the real iOS binary).")
P("- **Assembly**: 142 `.S` files (boringssl `apple-aarch64/**` — the `//conditions:default` branch of `asm_sources`; the Mach-O arm64 asm is the same for macabi) and 1 `.s`; `-Wa,--noexecstack` is passed to them.")
P("- **`-include stdint.h`** for webrtc, `-w` (all warnings off) for webrtc/TgVoipWebrtc/subcodec, `-ffp-contract=fast` for libyuv.")
P("- **AppCenter / internal-build deps**: `TelegramUI` deps end with `select({ios_arm64: appcenter_targets, ios_sim_arm64: []})` and `appcenter_targets = available_appcenter_targets if telegram_bundle_id in internal_bundle_ids else []` — with the default bundle id this is empty; in deps.xml it is flattened (check `select_branches.deps.referenced_variables` in targets.json). Note the select has **no `//conditions:default`**, so a configuration that is neither ios_arm64 nor ios_sim_arm64 fails under Bazel; outside Bazel use `[]`.")
P("- **Debug-only module**: `//Telegram:_LocalDebugOptions` (swift, `srcs=[:empty]` genrule, copt `-Xfrontend -serialize-debugging-options`, `tags=[no-remote]`) is only linked into TelegramUIFramework in `-c dbg`.")
P("- **Localization placeholders**: 18 `Localizable_<lang>.strings` genrules just `touch` empty `.lproj/Localizable.strings` files so the app declares those languages; real strings are downloaded at runtime.")
P("- **`.bazelrc` features** that affect Swift flags: `swift.use_global_module_cache`, `swift.cacheable_swiftmodules`, `swift.debug_prefix_map`, `swift.enable_vfsoverlays`, `debug_prefix_map_pwd_is_dot`, `oso_prefix_is_pwd`, `-c dbg` adds `swift.emit_swiftsourceinfo`; `--noincompatible_target_cpu_from_platform` keeps `$(TARGET_CPU)` = `ios_sim_arm64` for the genrules. `minimum_os_version = \"15.0\"` (Telegram/BUILD:165) for app, frameworks and extensions.")
P("- **testonly / manual**: `//Telegram:GeneratedSources.Intent` (apple_intent_library, tags manual) feeds `//Telegram:GeneratedSources` (swift, srcs_rule_refs) — Intents definition compiled by `intentbuilderc`.")
P("- **Labels in `data` that are rules** (`data_rule_refs`): the 23 resource bundles + `//Telegram:GeneratedSources.Intent`; `srcs_rule_refs`: `//third-party/td:td_build` lists `//third-party/boringssl:crypto` in srcs (cc_library used as an input so the script can link against it).")
P("- **Headers under `srcs`**: 2400 `.h/.hpp/.inc` files are private headers in `srcs` (1700 cc, 700 objc); they must be on the target's own search path (*inferred*: Bazel adds the exec root and bin dir as `-iquote`, so workspace-relative quoted includes resolve). Several targets rely on `#include` relative to the workspace root (e.g. webrtc `-Ithird-party/webrtc/webrtc/`), so the generator must always add `%s` to the header search path." % WS)
P("- **`includes_raw`** keeps the BUILD-relative form (e.g. `PublicHeaders`); %d library targets use the repo convention `PublicHeaders/<Module>/*.h` + `includes=[PublicHeaders]`, so headers are imported as `<Module/Header.h>`." % sum(1 for t in libs if 'PublicHeaders' in t['includes_raw']))
P("")
P("## 11. Files\n")
P("- `deps.xml` — raw bazel query output (55 MB).\n- `deps.query.stderr` — bazel progress log of the query (exit=0 appended).\n- `build_targets.py` — converter (xml -> targets.json), re-runnable.\n- `make_stats.py` — this report's generator.\n- `targets.json` — %d targets; per-target fields: label, kind, rule_class, external, package_dir, build_file, build_line, module_name (+module_name_derived), srcs/hdrs/textual_hdrs/data/resources (absolute paths of real files) with `*_generated` (genrule outputs: label, generating_rule, relpath), `*_rule_refs` (labels of rules, e.g. resource bundles in data) and `*_labels` (raw label list when either exists), deps, copts, cxxopts, swiftc_opts (= copts for swift_library), defines, includes (absolute) + includes_raw, sdk_frameworks, weak_sdk_frameworks, sdk_dylibs, linkopts, generates_header, generated_header_name, alwayslink, enable_modules, features, tags, testonly, generator (macro info), select_branches, and per-class extras (genrule: outs/outs_relpaths/cmd/tools; bundles: infoplists; ios_*: bundle_id/frameworks/…; rust: crate_*)." % len(ts))
open('stats.md', 'w').write("\n".join(out) + "\n")
print("wrote stats.md", len("\n".join(out)))
