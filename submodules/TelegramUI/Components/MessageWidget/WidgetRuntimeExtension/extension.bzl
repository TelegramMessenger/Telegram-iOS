"""The message widget runtime extension for one host app (design 2026-11-12, M1)."""

load("@build_bazel_rules_apple//apple:ios.bzl", "ios_extension")
load("@build_bazel_rules_apple//apple:resources.bzl", "apple_resource_group")
load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library")
load("//build-system/bazel-utils:plist_fragment.bzl", "plist_fragment")

_PACKAGE = "//submodules/TelegramUI/Components/MessageWidget/WidgetRuntimeExtension"

def widget_runtime_extension(name, host_bundle_id, host_executable, display_name = "WidgetRuntime", version_infoplists = None, provisioning_profile = None, frameworks = [], tags = None, visibility = None):
    """The Enhanced Security extension `<host_bundle_id>.WidgetRuntime` and the host's extension point.

    Makes `name` (the ios_extension, ExtensionKit), `name + "_Main"` (its entry point, bound to the host) and
    `name + "_ExtensionPoint"` (the host's `Extensions/<host_executable>.appexpt`, a resource of the host app).
    `display_name` is its CFBundleDisplayName, which App Store validation requires (Telegram's: the app's name, as
    its other extensions have). `version_infoplists` carry CFBundleVersion and CFBundleShortVersionString, which must
    be the host's; without them the extension is version 1.0 (1). `frameworks` are the host's frameworks the extension
    links instead of its own copy of what they contain (Telegram: TelegramUIFramework, which holds the runtime;
    rules_apple leaves out every library a framework already has). `tags` go on every target (Telegram's are `manual`:
    built only when the app embeds them).
    """
    extension_point = host_bundle_id + ".widgetRuntime"
    bundle_id = host_bundle_id + ".WidgetRuntime"

    native.genrule(
        name = name + "_Identity",
        tags = tags,
        outs = [name + "_Identity/WidgetRuntimeExtensionIdentity.swift"],
        cmd = "printf '%s\\n' 'let widgetRuntimeHostBundleId: StaticString = \"" + host_bundle_id + "\"' > $@",
    )

    swift_library(
        name = name + "_Main",
        tags = tags,
        module_name = name + "Main",
        srcs = [
            _PACKAGE + ":Main/WidgetRuntimeExtensionMain.swift",
            ":" + name + "_Identity",
        ],
        deps = [
            _PACKAGE + ":WidgetRuntimeExtensionLib",
            "//submodules/TelegramUI/Components/MessageWidget/WidgetExtensionProtocol",
        ],
    )

    # App Store validation refuses a bundle without a CFBundleDisplayName, and one with a 64-bit slice whose Info.plist
    # lacks `UIRequiredDeviceCapabilities` with `arm64` (Telegram's other bundles take them from `:AppNameInfoPlist` and
    # `:RequiredDeviceCapabilitiesPlist`).
    plist_fragment(
        name = name + "_InfoPlist",
        tags = tags,
        extension = "plist",
        template = """
<key>CFBundleIdentifier</key>
<string>""" + bundle_id + """</string>
<key>CFBundleDevelopmentRegion</key>
<string>en</string>
<key>CFBundleDisplayName</key>
<string>""" + display_name + """</string>
<key>CFBundleName</key>
<string>WidgetRuntime</string>
<key>CFBundlePackageType</key>
<string>XPC!</string>
<key>EXAppExtensionAttributes</key>
<dict>
    <key>EXExtensionPointIdentifier</key>
    <string>""" + extension_point + """</string>
</dict>
<key>UIRequiredDeviceCapabilities</key>
<array>
    <string>arm64</string>
</array>
""",
    )

    if version_infoplists == None:
        plist_fragment(
            name = name + "_VersionPlist",
            tags = tags,
            extension = "plist",
            template = """
<key>CFBundleShortVersionString</key>
<string>1.0</string>
<key>CFBundleVersion</key>
<string>1</string>
""",
        )
        version_infoplists = [":" + name + "_VersionPlist"]

    # Enhanced Security, with memory tagging enforced (no soft mode: it only reports).
    plist_fragment(
        # Not `<name>_Entitlements`: rules_apple writes `<name>_entitlements.entitlements`, the same file on APFS.
        name = name + "_HardenedProcess",
        tags = tags,
        extension = "entitlements",
        template = """
<key>com.apple.security.hardened-process</key>
<true/>
<key>com.apple.security.hardened-process.dyld-ro</key>
<true/>
<key>com.apple.security.hardened-process.enhanced-security-version-string</key>
<string>1</string>
<key>com.apple.security.hardened-process.hardened-heap</key>
<true/>
<key>com.apple.security.hardened-process.checked-allocations</key>
<true/>
<key>com.apple.security.hardened-process.platform-restrictions-string</key>
<string>2</string>
""",
    )

    ios_extension(
        name = name,
        tags = tags,
        bundle_id = bundle_id,
        bundle_name = "WidgetRuntime",
        extensionkit_extension = True,
        families = ["iphone", "ipad"],
        minimum_os_version = "26.0",
        infoplists = [":" + name + "_InfoPlist"] + version_infoplists,
        entitlements = ":" + name + "_HardenedProcess.entitlements",
        provisioning_profile = provisioning_profile,
        deps = [":" + name + "_Main"],
        frameworks = frameworks,
        visibility = visibility,
    )

    # What Xcode writes for an app's extension point (exutil extract-extension-points), as a static file. A structured
    # resource keeps its package-relative path, so it lands at Extensions/<host_executable>.appexpt in the app.
    native.genrule(
        name = name + "_ExtensionPointFile",
        tags = tags,
        outs = ["Extensions/" + host_executable + ".appexpt"],
        cmd = """cat > $@.xml <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>EXVersion</key>
    <integer>2</integer>
    <key>""" + extension_point + """</key>
    <dict>
        <key>EXExtensionPointName</key>
        <string>widgetRuntime</string>
        <key>EXPresentsUserInterface</key>
        <false/>
        <key>EXRequiresEnhancedSecurity</key>
        <true/>
    </dict>
</dict>
</plist>
PLIST
/usr/bin/plutil -convert binary1 -o $@ $@.xml && rm $@.xml""",
    )

    apple_resource_group(
        name = name + "_ExtensionPoint",
        tags = tags,
        structured_resources = [":" + name + "_ExtensionPointFile"],
        visibility = visibility,
    )
