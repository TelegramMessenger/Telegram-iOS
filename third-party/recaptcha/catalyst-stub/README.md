# RecaptchaEnterprise - Mac Catalyst stand-in (catalyst-stub)

**Catalyst-only. Must never ship on iOS or visionOS.** This directory is a
source-only replacement for Google's `RecaptchaEnterprise.xcframework`
(`../RecaptchaEnterprise.xcframework`), whose `Info.plist` lists only
`ios-arm64_arm64e`, `ios-arm64_x86_64-simulator`, `xros-arm64` and
`xros-arm64-simulator` slices. A Mac Catalyst (`arm64-apple-ios15.0-macabi`)
build therefore has nothing to link, and `submodules/TelegramUI/BUILD` depends on
`//third-party/recaptcha:RecaptchaEnterprise` with `import RecaptchaEnterprise`
in `submodules/TelegramUI/Sources/AppDelegate.swift`.

The stub defines a Swift module named `RecaptchaEnterprise` with the same public
API surface as the real framework's `ios-arm64_arm64e` Swift interface
(`Modules/RecaptchaEnterprise.swiftmodule/arm64.swiftinterface`, Swift 6.2.3,
iphoneos26.2 SDK), so the app compiles unchanged. It performs **no
verification**: nothing ever contacts Google, and every entry point fails with a
`RecaptchaError` (`errorCode == .errorCodeInternalError`, raw 100, domain
`com.google.RecaptchaEnterprise.CatalystStub`, `NSLocalizedDescription` naming
the stub). On iOS this would silently break reCAPTCHA-gated signups, which is why
it must stay out of every iOS / visionOS build graph.

## Layout

```
catalyst-stub/
  Package.swift                                  SwiftPM manifest (platforms: macCatalyst 15), optional
  Sources/RecaptchaEnterprise/RecaptchaEnterprise.swift   the whole module
  README.md                                      this file
```

No Bazel target is defined here (out of scope for this agent). To use it in a
Catalyst build, compile `Sources/RecaptchaEnterprise/*.swift` as module
`RecaptchaEnterprise` for macabi and point TelegramUI's `-I` at the resulting
`.swiftmodule` instead of the xcframework (see "Verified" below for the exact
`swiftc` invocation), or add a Catalyst-only `swift_library` / `select()` in
`third-party/recaptcha/BUILD` that replaces the `apple_static_xcframework_import`
for the macabi configuration only.

## API covered

Everything in the real swiftinterface, with the same names, labels, attributes
and deprecations:

| Type | Members |
|---|---|
| `RecaptchaConstant` | `clientVersion` (`"0.0.0-catalyst-stub"`), `defaultTimeoutExecute`, `defaultTimeoutInit`, `init()` |
| `Recaptcha` | `fetchClient(withSiteKey:completion:)`, `fetchClient(withSiteKey:) async throws`, deprecated `getClient(withSiteKey:withTimeout:completion:)`, `getClient(withSiteKey:completion:)`, `getClient(siteKey:completionHandler:)` |
| `RecaptchaAction` (final, Sendable) | `login`, `signup`, `custom(_:)`, `init(customAction:)`, deprecated `init(action:)`; extra stub-only `actionName` |
| `RecaptchaActionType` (deprecated enum) | `login`, `signup`, `other` |
| `RecaptchaClient` (final, Sendable) | `execute(withAction:withTimeout:completion:)`, `execute(withAction:withTimeout:) async throws`, `execute(withAction:completion:)`, `execute(_:completion:)`, deprecated `execute(_:completionHandler:)` |
| `RecaptchaErrorCode` | same cases and raw values (0-7, 100) |
| `RecaptchaError: NSError` | `errorCode`, `errorMessage`, `init(errorCode:errorMessage:)` |
| `RecaptchaToken` (deprecated) | `recaptchaToken`, `init(_:)` |

Not reproduced: the real module's `extension UserDefaults: @unchecked Sendable`
(irrelevant to the app) and its transitive imports (CryptoKit, DeviceCheck,
WebKit, ...): the stub imports only Foundation.

## What the app uses and how it degrades

The only consumer in the app's own code is
`submodules/TelegramUI/Sources/AppDelegate.swift` (lines ~351 and ~624-690),
inside `NetworkInitializationArguments.externalRecaptchaRequestVerification`:

1. `Recaptcha.fetchClient(withSiteKey:completion:)` - the stub calls the
   completion asynchronously on the main queue with `(nil, RecaptchaError)`.
   AppDelegate logs `"RecaptchaClient creation error: ..."` and returns without
   fulfilling its `Promise<RecaptchaClient>`.
2. `RecaptchaAction.signup` / `RecaptchaClient.execute(withAction:completion:)`
   - never reached, because no client is produced. (If a client were created
   anyway, `execute` reports the same stub error with a `nil` token.)

Net effect, read from `submodules/MtProtoKit/Sources/MTRequestMessageService.m`
(the 400 `RECAPTCHA_CHECK_*` branch around line 1034 and the send loop around
line 596) and `submodules/MTProtoRustEngine/.../RustNetworkSession.swift`
(~line 999): the verification signal never emits, so the request that the server
gated on reCAPTCHA stays in "pending verification" and is not re-sent. The
login/signup request simply does not complete; nothing crashes, and every other
network request is unaffected. This is identical to what the real SDK does when
`fetchClient` fails on iOS. App extensions (`ShareExtensionContext`,
`NotificationContentContext`, `NotificationService`, `SiriIntents`) already pass
`{ _, _ in .never() }` and do not link this module at all.

Nothing outside this directory was changed by the agent that wrote it.

## Verified (2026-11-17, Xcode 27.1, Swift 6.4, MacOSX27.0 SDK)

`SDK=$(xcrun --sdk macosx --show-sdk-path)`, `IOSS="$SDK/System/iOSSupport"`,
`MACABI=(-target arm64-apple-ios15.0-macabi -sdk "$SDK" -F "$IOSS/System/Library/Frameworks" -I "$IOSS/usr/include" -Xcc -isystem -Xcc "$IOSS/usr/include")`.

1. `xcrun swiftc -typecheck "${MACABI[@]}" -swift-version 6 -warnings-as-errors -module-name RecaptchaEnterprise Sources/RecaptchaEnterprise/*.swift` - clean (also clean with `-swift-version 5`).
2. `xcrun swiftc "${MACABI[@]}" -swift-version 6 -parse-as-library -emit-library -static -emit-module -module-name RecaptchaEnterprise -emit-module-path .../modules/RecaptchaEnterprise.swiftmodule -emit-objc-header -emit-objc-header-path .../modules/RecaptchaEnterprise-Swift.h -o .../libRecaptchaEnterprise.a Sources/RecaptchaEnterprise/*.swift` - produced `libRecaptchaEnterprise.a`; `otool -l | grep -A4 LC_BUILD_VERSION` shows `platform 6`, `minos 15.0`, `sdk 27.0`.
3. Probe `catalyst-build/notes/recaptcha-probe/probe.swift` (copies the AppDelegate call shape: `@Sendable` fetchClient completion, hop to main, map `"signup"` to `RecaptchaAction.signup`, `execute(withAction:completion:)`; plus compile-only coverage of the other public shapes and the async throwing paths) compiled with `-swift-version 6 -warnings-as-errors -I modules -L . -lRecaptchaEnterprise`; the binary is `platform 6 / minos 15.0`.
4. Running the probe on this Mac printed the expected `RecaptchaClient creation error: ... Code=100 ...`, the async `fetchClient` threw `RecaptchaError` code 100, and it exited 0 with `PROBE RESULT: nil token, completed gracefully (expected)`.

Not verified: linking the stub into the full TelegramUI module (that module is
not yet building for macabi in this experiment), and any Bazel wiring. Note that
`client.execute(.login) { ... }` with a bare trailing closure is ambiguous
(`completion:` vs the deprecated `completionHandler:`) in the stub exactly as in
the real SDK; the app does not use that shape.
