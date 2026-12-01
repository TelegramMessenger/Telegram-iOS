# TGIOS -> Android

A **Kotlin + Jetpack Compose** port of the Telegram iOS app in this repository: chats, calls,
chat, contacts and settings. The design is not re-invented - every colour, radius, font size
and inset is read out of the Swift sources, and the icons are the iOS vector assets themselves.

```
android/
|-- app/src/main/java/org/telegram/android/
|   |-- MainActivity.kt              edge-to-edge activity, system bar styles per theme
|   |-- theme/                       TelegramColors (day + dark), TelegramTheme, TelegramText
|   |-- ui/icons/                    TelegramIcon (ImageVector from PDF paths) + TelegramIcons
|   |-- ui/navigation/               TabBar + TabBarLayout (iOS 27 floating capsule)
|   |-- ui/components/               Avatar, badges, grouped sections, MessageBubbleShape
|   |-- ui/screens/                  ChatList, Chat, CallList, Contacts, Settings
|   \-- data/DemoData.kt             sample content so each screen can be inspected
|-- app/src/test/                    TabBarLayoutTest, mirroring the iOS layout tests
|-- tools/extract_icons.py           iOS PDF assets -> TelegramIcons.kt
|-- tools/make_launcher_icon.py      iOS app icon -> mipmap PNGs
|-- tools/generate_preview.py        renders preview/index.html straight from the Kotlin
\-- preview/index.html               the design check (open it in a browser)
```

## Where the design comes from

| iOS source | What the port takes from it |
| --- | --- |
| `submodules/TelegramPresentationData/Sources/DefaultDayPresentationTheme.swift` | the whole day palette |
| `submodules/TelegramPresentationData/Sources/DefaultDarkPresentationTheme.swift` | the whole dark palette, including the outgoing bubble gradient `0x61BCF9 -> 0x0088FF` |
| `.../Resources/PresentationResourcesSettings.swift` | the 30 pt gradient tiles in Settings |
| `submodules/TelegramUI/Components/TabBarLayout/Sources/TabBarItemsLayout.swift` | the iOS 27 tab bar's item frames |
| `submodules/TelegramUI/Components/TabBarComponent/Sources/TabBarComponent.swift` | 62 pt capsule, icon 20 pt below its top, 10 pt title 7 pt above its bottom, badge 5 pt into the icon |
| `submodules/TelegramUI/Components/GlassBackgroundComponent/Sources/GlassBackgroundComponent.swift` | the capsule's fill and hairline |
| `submodules/LiquidLens/Sources/LiquidLensView.swift` | the selection pill (black 7.5% on day, white 10% at night) |
| `submodules/ChatListUI/Sources/Node/ChatListItem.swift` | 76 pt rows, 60 pt avatar at a 16 pt edge, 16/15/14 pt text, separator at 100 pt |
| `submodules/TelegramPresentationData/Sources/ChatMessageBubbleImages.swift` | the bubble outline: 16 pt main radius, 8 pt merged radius, the 6x8.5 pt tail |
| `submodules/TelegramUI/Components/Chat/ChatMessageItemCommon/Sources/ChatMessageItemCommon.swift` | bubble insets 6/11, 3 pt edge inset, 2 pt spacing |
| `submodules/TelegramUI/Images.xcassets/**/*.pdf` | the icon geometry |

### Icons are the iOS assets, not look-alikes

Tab bar, navigation and list glyphs are vector PDFs in the iOS asset catalogue. `tools/extract_icons.py`
parses each PDF's content stream, keeps the filled paths (dropping the clip rectangles) and writes
`TelegramIcons.kt`, 37 icons whose viewport is the PDF's own `MediaBox` - so drawing them at
`spec.size` reproduces the artwork exactly. Re-run it if the assets change. `Chat List/PeerPinnedIcon`
ships only as a raster, so its outline is traced in the generator.

The launcher icon is likewise the real thing: `tools/make_launcher_icon.py` decodes
`AppIcons.xcassets/BlueIcon` and writes the `mipmap-*` PNGs and the adaptive-icon foreground.

## Running it

```bash
cd android
./gradlew :app:assembleDebug      # build
./gradlew :app:testDebugUnitTest  # the tab bar layout tests
./gradlew :app:installDebug       # install on a device
```

Needs JDK 17 and Android SDK Platform 34. In Android Studio, just open the `android` folder.

### Windows

Run the setup script once - it finds the SDK, checks that platform 34 and the build tools are
installed, and writes `local.properties` in the encoding Gradle expects:

```powershell
powershell -ExecutionPolicy Bypass -File C:\TGIOS\android\setup-sdk.ps1
cd C:\TGIOS\android
.\gradlew.bat :app:assembleDebug
```

Two PowerShell traps this avoids:

* `gradlew.bat` needs the `.\` prefix: PowerShell does not run commands from the current
  directory otherwise.
* Never create `local.properties` with `echo ... > file`. PowerShell 5.1 writes UTF-16 and
  Gradle cannot read it. Java also reads `.properties` files as ISO-8859-1, so a non-ASCII
  user name in the SDK path has to be written as `\uXXXX` escapes - which is what the script
  does, leaving the file pure ASCII.

If the SDK lives somewhere unusual, pass it: `-SdkPath "D:\android-sdk"`.

To see what Gradle is reading:

```powershell
Get-Content -Encoding Byte C:\TGIOS\android\local.properties | Select-Object -First 8
```

A file that starts with `255 254` is UTF-16 and must be rewritten; `115 100 107` (`sdk`) is
correct.

## Design check

`preview/index.html` is generated **from the Kotlin sources**: `tools/generate_preview.py` parses
the palettes in `TelegramTheme.kt`, the path data in `TelegramIcons.kt` and the rows in
`DemoData.kt`, and draws seven screens - chats (day/night), chat (day/night), settings, calls and
contacts. The tab bar in it uses the same layout function as the app. Regenerate after a change:

```bash
python3 tools/generate_preview.py && open preview/index.html
```

## Verified so far

- every Kotlin and Gradle file parses (tree-sitter) with no syntax errors;
- every `palette.*` field read exists in both palettes, and every `TelegramIcons.*` name exists;
- `TabBarLayout` reproduces UIKit's recorded frames (`TabBarItemsLayoutTests.swift`) exactly -
  the same seven cases run as JUnit tests in `app/src/test`.

**Not yet verified:** no Android build has been run (no JDK/SDK in the authoring environment),
so Compose API signatures and dependency resolution are unchecked.

## Status

This is the design layer: theme, icons, root navigation, tab bar and the main screens, driven by
demo data. Next: the `TelegramCore` engine, the real chat list (folders, archive, search) and the
message list (media, replies, reactions, input panel extensions).
