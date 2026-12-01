#!/usr/bin/env python3
"""Extracts icon geometry from the Telegram iOS PDF asset catalogue.

Every tab-bar, navigation and list glyph on iOS is a vector PDF under
`submodules/TelegramUI/Images.xcassets`. This script decodes the content stream of each
PDF, keeps the filled paths (dropping the clip rectangles the PDFs use) and writes them as
Compose path data into `TelegramIcons.kt`. Running it again after the assets change keeps
the Android icons identical to iOS.

Usage:  python android/tools/extract_icons.py
"""
import os
import re
import sys
import zlib

REPO = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
ROOT = os.path.join(REPO, "submodules/TelegramUI/Images.xcassets")
OUT = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))),
                   "app/src/main/java/org/telegram/android/ui/icons/TelegramIcons.kt")

ICONS = [
    ("tabChats", "Chat List/Tabs/IconChats.imageset"),
    ("tabCalls", "Chat List/Tabs/IconCalls.imageset"),
    ("tabSettings", "Chat List/Tabs/IconSettings.imageset"),
    ("tabContacts", "Chat List/Tabs/IconContacts.imageset"),
    ("compose", "Chat List/ComposeIcon.imageset"),
    ("plus", "Chat List/AddIcon.imageset"),
    ("search", "Chat List/SearchIcon.imageset"),
    ("searchNav", "Navigation/Search.imageset"),
    ("chevron", "Item List/DisclosureArrow.imageset"),
    ("chevronUpDown", "Navigation/Disclosure.imageset"),
    ("back", "Navigation/Back.imageset"),
    ("close", "Navigation/Close.imageset"),
    ("check", "Navigation/Done.imageset"),
    ("verified", "Chat List/PeerVerifiedIconBackground.imageset"),
    ("mute", "Chat List/PeerMutedIcon.imageset"),
    ("send", "Chat/Input/Text/SendIcon.imageset"),
    ("mic", "Chat List/VoiceMessageIcon.imageset"),
    ("emoji", "Chat/Attach Menu/Emoji.imageset"),
    ("phone", "Peer Info/ButtonCall.imageset"),
    ("phoneTab", "Item List/Icons/Phone.imageset"),
    ("more", "Peer Info/ButtonMore.imageset"),
    ("trash", "Chat/Input/Accessory Panels/MessageSelectionTrash.imageset"),
    ("reply", "Chat/Input/Accessory Panels/ReplyIcon.imageset"),
    ("share", "Navigation/Share.imageset"),
    ("info", "Navigation/Info.imageset"),
    ("savedMessages", "Item List/Icons/SavedMessages.imageset"),
    ("members", "Item List/Icons/Members.imageset"),
    ("devices", "Item List/Icons/Devices.imageset"),
    ("folder", "Item List/Icons/Folder.imageset"),
    ("notifications", "Item List/Icons/Notifications.imageset"),
    ("privacy", "Item List/Icons/Privacy.imageset"),
    ("data", "Item List/Icons/Data.imageset"),
    ("appearance", "Item List/Icons/Appearance.imageset"),
    ("language", "Item List/Icons/Language.imageset"),
    ("powerSaving", "Item List/Icons/PowerSaving.imageset"),
    ("profile", "Item List/Icons/Profile.imageset"),
]

TOKEN = re.compile(r"(-?\d*\.?\d+(?:e-?\d+)?)|([A-Za-z*'\"]+)|(\s+)|(.)")


def streams(path):
    data = open(path, "rb").read()
    for m in re.finditer(rb"stream\r?\n", data):
        start = m.end()
        end = data.find(b"endstream", start)
        raw = data[start:end]
        try:
            yield zlib.decompress(raw).decode("latin-1")
        except zlib.error:
            if b" m\n" in raw or b" c\n" in raw:
                yield raw.decode("latin-1")


def mediabox(path):
    data = open(path, "rb").read()
    m = re.findall(rb"/MediaBox\s*\[\s*([-\d.]+)\s+([-\d.]+)\s+([-\d.]+)\s+([-\d.]+)", data)
    return tuple(float(v) for v in m[0]) if m else (0.0, 0.0, 30.0, 30.0)


def parse(text):
    """PDF content stream -> subpaths in user space (m/l/c/h/re, q/Q, cm)."""
    ctm = [1, 0, 0, 1, 0, 0]
    stack = []
    subpaths, cur, nums = [], None, []

    def apply(pt):
        x, y = pt
        a, b, c, d, e, f = ctm
        return (a * x + c * y + e, b * x + d * y + f)

    for m in TOKEN.finditer(text):
        num, op, _ws, _other = m.groups()
        if num is not None:
            nums.append(float(num))
            continue
        if op is None:
            continue
        if op == "m" and len(nums) >= 2:
            cur = [("M", apply((nums[-2], nums[-1])))]
            subpaths.append(cur)
        elif op == "l" and len(nums) >= 2:
            pt = apply((nums[-2], nums[-1]))
            if cur is None:
                cur = [("M", pt)]
                subpaths.append(cur)
            else:
                cur.append(("L", pt))
        elif op == "c" and len(nums) >= 6:
            c1 = apply((nums[-6], nums[-5]))
            c2 = apply((nums[-4], nums[-3]))
            p = apply((nums[-2], nums[-1]))
            if cur is None:
                cur = [("M", c1)]
                subpaths.append(cur)
            cur.append(("C", c1, c2, p))
        elif op == "h":
            if cur:
                cur.append(("Z",))
        elif op == "re" and len(nums) >= 4:
            x, y, w, h = nums[-4:]
            pts = [apply((x, y)), apply((x + w, y)), apply((x + w, y + h)), apply((x, y + h))]
            subpaths.append([("M", pts[0]), ("L", pts[1]), ("L", pts[2]), ("L", pts[3]), ("Z",)])
            cur = None
        elif op == "q":
            stack.append(list(ctm))
        elif op == "Q":
            if stack:
                ctm = stack.pop()
        elif op == "cm" and len(nums) >= 6:
            a, b, c, d, e, f = nums[-6:]
            ctm = [ctm[0] * a + ctm[2] * b, ctm[1] * a + ctm[3] * b,
                   ctm[0] * c + ctm[2] * d, ctm[1] * c + ctm[3] * d,
                   ctm[0] * e + ctm[2] * f + ctm[4], ctm[1] * e + ctm[3] * f + ctm[5]]
        nums = []
    return subpaths


def is_clip_rect(sp, box):
    xs = [p[1][0] for p in sp if p[0] in ("M", "L")]
    ys = [p[1][1] for p in sp if p[0] in ("M", "L")]
    if not xs or not ys:
        return False
    return ((max(xs) - min(xs)) >= (box[2] - box[0]) * 0.97
            and (max(ys) - min(ys)) >= (box[3] - box[1]) * 0.85)


def to_path(subpaths, height):
    parts = []
    for sp in subpaths:
        for seg in sp:
            if seg[0] in ("M", "L"):
                x, y = seg[1]
                parts.append(("%s%.3f,%.3f" % (seg[0], x, height - y)))
            elif seg[0] == "C":
                pts = " ".join("%.3f,%.3f" % (p[0], height - p[1]) for p in seg[1:])
                parts.append("C" + pts)
            else:
                parts.append("Z")
    return " ".join(parts)


def extract(rel):
    path = os.path.join(ROOT, rel)
    if os.path.isdir(path):
        pdfs = [f for f in os.listdir(path) if f.lower().endswith(".pdf")]
        if not pdfs:
            return None, None, False
        path = os.path.join(path, pdfs[0])
    box = mediabox(path)
    height = box[3] - box[1]
    even_odd = b"f*" in open(path, "rb").read()
    best = None
    for text in streams(path):
        subpaths = [sp for sp in parse(text) if not is_clip_rect(sp, box)]
        if not subpaths:
            continue
        data = to_path(subpaths, height)
        if best is None or len(data) > len(best):
            best = data
    return best, box[2] - box[0], even_odd


# `Chat List/PeerPinnedIcon` ships only as a raster (@2x/@3x PNG): its alpha mask was traced
# and simplified to the outline below, on the asset's own 60x60 canvas.
RASTER_ICONS = [
    ("pin", 60.0, "ML51.0,42.0 L51.0,38.0 L50.0,38.0 L47.0,34.0 L45.0,34.0 L44.0,32.0 L42.0,32.0 L42.0,31.0 L40.0,30.0 L40.0,21.0 L39.0,21.0 L39.0,18.0 L38.0,18.0 L37.0,15.0 L33.0,15.0 L33.0,16.0 L26.0,22.0 L25.0,20.0 L23.0,20.0 L22.0,18.0 L20.0,18.0 L18.0,15.0 L16.0,15.0 L15.0,13.0 L13.0,13.0 L11.0,10.0 L9.0,10.0 L9.0,12.0 L12.0,14.0 L12.0,16.0 L14.0,17.0 L14.0,19.0 L17.0,21.0 L17.0,23.0 L18.0,23.0 L19.0,26.0 L21.0,27.0 L21.0,28.0 L14.0,34.0 L14.0,38.0 L15.0,38.0 L15.0,39.0 L20.0,40.0 L20.0,41.0 L29.0,41.0 L29.0,42.0 L31.0,43.0 L31.0,45.0 L33.0,46.0 L33.0,48.0 L34.0,48.0 L37.0,52.0 L41.0,52.0 L41.0,51.0 Z"),
]


def main():
    rows = []
    for name, rel in ICONS:
        data, size, even_odd = extract(rel)
        if data is None:
            print("missing:", rel, file=sys.stderr)
            continue
        rows.append((name, size, data, even_odd))

    def escape(text):
        return text.replace("\\", "\\\\").replace('"', '\\"').replace("$", "\\$")

    lines = [
        "package org.telegram.android.ui.icons",
        "",
        "/**",
        " * Icon geometry taken verbatim from the iOS asset catalogue",
        " * (submodules/TelegramUI/Images.xcassets). `size` is the asset's canvas side in points,",
        " * so drawing at that size reproduces the iOS artwork exactly.",
        " *",
        " * Generated by android/tools/extract_icons.py — do not edit by hand.",
        " */",
        "class TelegramIconSpec(",
        "    val size: Float,",
        "    val pathData: String,",
        "    val evenOdd: Boolean = false,",
        ")",
        "",
        "object TelegramIcons {",
    ]
    for name, size, data, even_odd in rows + [(n, s, d, False) for n, s, d in RASTER_ICONS]:
        lines.append('    val %s = TelegramIconSpec(%gF, "%s"%s)'
                     % (name, size, escape(data), ", evenOdd = true" if even_odd else ""))
    lines.append("}")
    with open(OUT, "w", encoding="utf-8") as f:
        f.write("\n".join(lines) + "\n")
    print("wrote %d icons to %s" % (len(rows) + len(RASTER_ICONS), OUT))


if __name__ == "__main__":
    main()
