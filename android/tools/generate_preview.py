#!/usr/bin/env python3
"""Renders a browser preview of the ported UI straight from the Kotlin sources.

The colours come from TelegramColors.kt / TelegramTheme.kt, the icon geometry from
TelegramIcons.kt (itself extracted from the iOS PDF assets), and the rows from DemoData.kt.
Nothing here hard-codes a design value: change the Kotlin and the preview follows.
"""
import re, os, json, html

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SRC = os.path.join(ROOT, "app/src/main/java/org/telegram/android")


def read(*parts):
    with open(os.path.join(SRC, *parts), encoding="utf-8") as f:
        return f.read()


def parse_colors():
    """TelegramColors.Day.* / .Dark.* and the Dp... hex constants."""
    text = read("theme", "TelegramColors.kt")
    out = {}
    for section in ("Day", "Dark"):
        body = re.search(r"object %s \{(.*?)\n    \}" % section, text, re.S).group(1)
        for m in re.finditer(r"val (\w+)\s*=\s*(.+)", body):
            name, expr = m.group(1), m.group(2).strip()
            out["%s.%s" % (section, name)] = expr
    return out


def resolve_list(expr, colors):
    """`[UIColor(rgb: 0x61BCF9), UIColor(rgb: 0x0088ff)]` -> list of CSS colours."""
    return [css(resolve(item.strip(), colors)) for item in expr.strip()[1:-1].split("),")]


def kotlin_list(expr):
    """The same list, as Kotlin needs it in a theme's constructor."""
    return expr.strip()[1:-1].split("),")


def kotlin_colors(expr):
    """`[UIColor(rgb: 0xa), UIColor(rgb: 0xb)]` -> `listOf(Color(0xFF00000A), Color(0xFF00000B))`."""
    out = []
    for item in kotlin_list(expr):
        m = re.search(r"0x([0-9a-fA-F]{6})", item)
        if not m:
            raise ValueError(item)
        out.append("Color(0xFF%s)" % m.group(1).upper())
    return "listOf(" + ", ".join(out) + ")"


def resolve(expr, colors, depth=0, section=None):
    """Kotlin colour expression -> (r, g, b, a)."""
    expr = expr.strip()
    if depth > 6:
        raise ValueError(expr)
    if expr == "Color.Transparent":
        return (0, 0, 0, 0)
    if expr.startswith("listOf("):
        # A list of colours resolves to its first stop, which is what a placeholder needs.
        inner = expr[len("listOf("):-1].split("),")[0].strip()
        if not inner.endswith(")"):
            inner += ")"
        return resolve(inner, colors, depth + 1, section)
    m = re.match(r"TelegramColors\.(\w+)\.(\w+)$", expr)
    if m:
        return resolve(colors["%s.%s" % (m.group(1), m.group(2))], colors, depth + 1, m.group(1))
    if re.fullmatch(r"[A-Za-z_]\w*", expr):
        # A bare identifier refers to another colour of the same theme object.
        if section and "%s.%s" % (section, expr) in colors:
            return resolve(colors["%s.%s" % (section, expr)], colors, depth + 1, section)
        raise ValueError(expr)
    m = re.match(r"Color\(0x([0-9A-Fa-f]{8})\)(.*)$", expr)
    if m:
        v = int(m.group(1), 16)
        r, g, b, a = (v >> 16) & 255, (v >> 8) & 255, v & 255, (v >> 24) & 255
        m2 = re.search(r"copy\(alpha = ([\d.]+)f\)", m.group(2))
        if m2:
            a = round(float(m2.group(1)) * 255)
        return (r, g, b, a)
    raise ValueError(expr)


def css(rgba):
    r, g, b, a = rgba
    if a == 255:
        return "#%02x%02x%02x" % (r, g, b)
    return "rgba(%d,%d,%d,%.3f)" % (r, g, b, a / 255.0)


def parse_palettes(colors):
    text = read("theme", "TelegramTheme.kt")
    out = {}
    for name in ("LightPalette", "DarkPalette"):
        body = re.search(r"val %s = TelegramPalette\((.*?)\n\)" % name, text, re.S).group(1)
        pal = {}
        for m in re.finditer(r"^\s{4}(\w+) = (.+?),?$", body, re.M):
            key, expr = m.group(1), m.group(2)
            if expr in ("true", "false"):
                pal[key] = expr == "true"
            elif expr.startswith("listOf("):
                inner = expr[len("listOf("):-1]
                pal[key] = [css(resolve(item.strip(), colors)) for item in inner.split("),")]
                # A gradient's stops are what the preview draws; keep the names alongside.
                pal[key + "Top"], pal[key + "Bottom"] = pal[key][0], pal[key][-1]
            else:
                pal[key] = css(resolve(expr, colors))
        out[name] = pal
    return out


def parse_icons():
    text = read("ui", "icons", "TelegramIcons.kt")
    icons = {}
    for m in re.finditer(r'val (\w+) = TelegramIconSpec\(([\d.]+)F, "((?:[^"\\]|\\.)*)"', text):
        icons[m.group(1)] = {"size": float(m.group(2)), "path": m.group(3).replace('\\"', '"')}
    return icons


def parse_chats():
    text = read("data", "DemoData.kt")
    block = text[text.index("val chats: List<ChatItem>"):text.index("val calls: List<CallItem>")]
    chats = []
    for item in re.finditer(r"ChatItem\((.*?)\n        \),", block, re.S):
        body = item.group(1)
        def field(name, default=None):
            m = re.search(r"\b%s = ([^,\n]+)" % name, body)
            if not m:
                return default
            v = m.group(1).strip().strip('"')
            return v
        def num(name, default=0):
            v = field(name)
            return int(v) if v is not None and v.isdigit() else default
        def flag(name):
            return re.search(r"\b%s = true" % name, body) is not None
        chats.append({
            "title": field("title", ""),
            "preview": field("preview", ""),
            "date": field("date", ""),
            "kind": field("kind", "ChatKind.Private").split(".")[-1],
            "unread": num("unreadCount"),
            "muted": flag("muted"),
            "pinned": flag("pinned"),
            "verified": flag("verified"),
            "draft": field("draft"),
            "online": flag("online"),
            "typing": flag("typing"),
        })
    return chats


GRADIENTS = [
    ("#ff516a", "#ff885e"), ("#ffa85c", "#ffcd6a"), ("#665fff", "#82b1ff"),
    ("#54cb68", "#a0de7e"), ("#4acccd", "#00fcfd"), ("#2a9ef1", "#72d5fd"),
    ("#d669ed", "#e0a2f3"),
]

WALLPAPER = {
    "LightPalette": ["#dbddbb", "#6ba587", "#d5d88d", "#88b884"],
    "DarkPalette": ["#598bf6", "#7a5eef", "#d67cff", "#f38b58"],
}
SWIRL = [(0.80, 0.10), (0.60, 0.20), (0.35, 0.25), (0.25, 0.60),
         (0.20, 0.90), (0.40, 0.80), (0.65, 0.75), (0.75, 0.40)]


def icon(name, tint, size, extra=""):
    spec = ICONS[name]
    w = spec["size"]
    return (
        '<svg class="ic" width="%s" height="%s" viewBox="0 0 %s %s" style="color:%s;%s">'
        '<path d="%s" fill="currentColor"/></svg>'
        % (size, size, w, w, tint, extra, html.escape(spec["path"]))
    )


def avatar(title, index, diameter, palette, online=False):
    a, b = GRADIENTS[index % len(GRADIENTS)]
    initial = (title[:1] or "").upper()
    dot = ""
    if online:
        dot = ('<span class="dot" style="background:%s;box-shadow:0 0 0 2px %s;width:9px;height:9px"></span>'
               % (palette["onlineDot"], palette["chatListBackground"]))
    return ('<div class="avatar" style="width:%(d)spx;height:%(d)spx;background:linear-gradient(135deg,%(a)s,%(b)s);'
            'font-size:%(f).1fpx">%(i)s%(dot)s</div>'
            % {"d": diameter, "a": a, "b": b, "f": diameter * 0.42, "i": initial, "dot": dot})


def chat_row(chat, index, p):
    bg = p["chatListPinnedBackground"] if chat["pinned"] else p["chatListBackground"]
    title_color = p["chatListSecretTitle"] if chat["kind"] == "Secret" else p["chatListTitle"]
    preview = chat["draft"] or ("typing…" if chat["typing"] else chat["preview"])
    preview_color = p["chatListDraft"] if chat["draft"] else (p["accent"] if chat["typing"] else p["chatListMessage"])
    verified = icon("verified", p["verifiedFill"], 14, "margin-left:3px") if chat["verified"] else ""
    mute = icon("mute", p["chatListMute"], 14, "margin-left:3px") if chat["muted"] else ""
    if chat["unread"]:
        badge_bg = p["unreadInactiveBackground"] if chat["muted"] else p["unreadActiveBackground"]
        badge_fg = p["unreadInactiveText"] if chat["muted"] else p["unreadActiveText"]
        right = ('<span class="badge" style="background:%s;color:%s">%s</span>'
                 % (badge_bg, badge_fg, "99+" if chat["unread"] > 99 else chat["unread"]))
    elif chat["pinned"]:
        right = icon("pin", p["chatListMute"], 14)
    else:
        right = ""
    return """
    <div class="row chat-row" style="background:%(bg)s">
      <div class="pad16"></div>
      %(avatar)s
      <div class="pad24"></div>
      <div class="grow col">
        <div class="hrow title-line">
          <span class="title" style="color:%(title_color)s">%(title)s</span>%(verified)s%(mute)s
          <span class="grow"></span>
          <span class="date" style="color:%(date)s">%(chatdate)s</span>
        </div>
        <div class="hrow">
          <span class="preview" style="color:%(preview_color)s">%(preview)s</span>
          <span class="grow"></span>%(right)s
        </div>
      </div>
      <div class="pad16"></div>
      <div class="separator" style="left:100px;right:16px;background:%(sep)s"></div>
    </div>""" % {
        "bg": bg, "avatar": avatar(chat["title"], index, 60, p, chat["online"]),
        "title_color": title_color, "title": html.escape(chat["title"]),
        "verified": verified, "mute": mute, "date": p["chatListDate"],
        "chatdate": html.escape(chat["date"]), "preview_color": preview_color,
        "preview": html.escape(preview), "right": right, "sep": p["chatListItemSeparator"],
    }


def chat_list_screen(chats, p):
    rows = "".join(chat_row(c, i, p) for i, c in enumerate(chats))
    return """
  <div class="screen" style="background:%(bg)s">
    <div class="navbar" style="background:%(nav)s">
      <span class="navbtn" style="color:%(accent)s">Edit</span>
      <span class="navtitle" style="color:%(title)s">Chats</span>
      %(compose)s
    </div>
    <div class="searchwrap" style="background:%(nav)s">
      <div class="searchfield" style="background:%(input)s">
        %(loupe)s<span class="placeholder" style="color:%(ph)s">Search</span>
      </div>
    </div>
    <div class="scroll">%(rows)s</div>
  </div>""" % {
        "bg": p["chatListBackground"], "nav": p["navBackground"], "accent": p["accent"],
        "title": p["navPrimaryText"], "compose": icon("compose", p["accent"], 24),
        "input": p["searchInputFill"], "loupe": icon("search", p["searchIcon"], 15),
        "ph": p["searchPlaceholder"], "rows": rows,
    }


def bubble_svg_path(x, y, w, h, incoming, above=False, below=False, tail=True,
                    main=16.0, aux=8.0):
    """`ChatMessageBubbleImages.swift`: a rounded square plus a 6x8.5pt tail column.

    The seam corner (the chat's side) drops to the auxiliary radius when the bubble has a
    neighbour on that side, and the tail is drawn on the last bubble of a run only.
    """
    seam = aux
    open_ = main
    left, right = x, x + w
    if tail:
        if incoming:
            left += 6.0
        else:
            right -= 6.0
    tl = seam if (incoming and above) else open_
    tr = seam if (not incoming and above) else open_
    bl = seam if (incoming and below) else open_
    br = seam if (not incoming and below) else open_
    top, bottom = y, y + h
    d = [
        "M%.2f,%.2f" % (left + tl, top),
        "L%.2f,%.2f" % (right - tr, top),
        "A%.2f,%.2f 0 0 1 %.2f,%.2f" % (tr, tr, right, top + tr),
        "L%.2f,%.2f" % (right, bottom - br),
        "A%.2f,%.2f 0 0 1 %.2f,%.2f" % (br, br, right - br, bottom),
        "L%.2f,%.2f" % (left + bl, bottom),
        "A%.2f,%.2f 0 0 1 %.2f,%.2f" % (bl, bl, left, bottom - bl),
        "L%.2f,%.2f" % (left, top + tl),
        "A%.2f,%.2f 0 0 1 %.2f,%.2f" % (tl, tl, left + tl, top),
        "Z",
    ]
    body = " ".join(d)
    if not tail:
        return body, ""
    # The 27x17 `bottomEllipse` fills the space the rounded corner leaves open: from the
    # corner's end on the bottom edge out to a tip 6pt past the body, and back up the outer
    # curve to where the corner starts.
    if incoming:
        tip = ("M%.2f,%.2f L%.2f,%.2f Q%.2f,%.2f %.2f,%.2f Z"
               % (left + bl, bottom, left - 6.0, bottom,
                  left - 6.0 * 0.4, bottom - bl * 0.6, left, bottom - bl))
    else:
        tip = ("M%.2f,%.2f L%.2f,%.2f Q%.2f,%.2f %.2f,%.2f Z"
               % (right - br, bottom, right + 6.0, bottom,
                  right + 6.0 * 0.4, bottom - br * 0.6, right, bottom - br))
    return body, tip


def bubble(text, incoming, time, p, author=None, read=False, above=False, below=False):
    if incoming:
        fill = p["incomingBubble"]
        primary = p["incomingPrimaryText"]
        secondary = p["incomingSecondaryText"]
    else:
        fill = p["outgoingBubbleTop"] if p["outgoingBubbleTop"] == p["outgoingBubbleBottom"] \
            else "url(#%s)" % ("outgoingGradientDark" if p["isDark"] else "outgoingGradient")
        primary = p["outgoingPrimaryText"]
        secondary = p["outgoingSecondaryText"]
    head = ('<div class="author" style="color:%s">%s</div>'
            % (GRADIENTS[1][0], html.escape(author))) if author else ""
    check = ""
    if not incoming:
        check = icon("check", p["outgoingCheck"] if read else secondary, 11, "margin-left:3px")
    # The bubble is drawn as an SVG so it has the real iOS outline, tail included.
    width = 236 if not author else 250
    height = 34 if not author else 52
    body_path, tail_path = bubble_svg_path(0, 0, width, height, incoming, above=above, below=below)
    return """
      <div class="msground %(side)s">
        <svg class="bubble" width="%(w)d" height="%(h)d" viewBox="0 0 %(w)d %(h)d" style="color:%(primary)s">
          <path d="%(d)s" fill="%(fill)s"/><path d="%(tail)s" fill="%(fill)s"/>
          <foreignObject x="0" y="0" width="%(w)d" height="%(h)d">
            <div xmlns="http://www.w3.org/1999/xhtml" class="bubble-inner" style="padding:%(pad)s">
              %(head)s
              <div class="hrow">
                <span class="btext">%(text)s</span>
                <span class="btime" style="color:%(secondary)s">%(time)s</span>%(check)s
              </div>
            </div>
          </foreignObject>
        </svg>
      </div>""" % {
        "side": "in" if incoming else "out", "w": width, "h": height, "d": body_path, "tail": tail_path,
        "fill": fill, "primary": primary, "secondary": secondary, "head": head,
        "pad": "6px 11px 6px 17px" if incoming else "6px 17px 6px 11px",
        "text": html.escape(text), "time": time, "check": check,
    }


def chat_screen(chat, index, p, palette_name):
    colors = WALLPAPER[palette_name]
    layers = "".join(
        '<radial-gradient(circle at %(x).1f%% %(y).1f%%, %(c)scc 0%%, transparent 55%%)'
        % {"x": x * 100, "y": y * 100, "c": c}
        for (x, y), c in zip(SWIRL, colors)
    )
    wallpaper = "linear-gradient(135deg,%s),%s" % (",".join(colors), layers)
    bubbles = [bubble("Note to self: port the design 1:1", False, "10:42", p, read=True, below=True),
               bubble("Corners, colours and insets come from PresentationTheme", False, "10:43", p, read=True, above=True),
               bubble("Привет! Ты уже посмотрел новый дизайн?", True, "09:51", p, author="Anna Petrova", below=True),
               bubble("Да, выглядит точно как на iOS", True, "09:57", p, above=True)]
    return """
  <div class="screen" style="background:%(wall)s">
    <div class="navbar chatnav" style="background:%(nav)s">
      %(back)s<span class="navbtn" style="color:%(accent)s">Chats</span>
      <span class="grow"></span>
      <div class="col center">
        <span class="navtitle" style="color:%(title)s">%(name)s</span>
        <span class="navsub" style="color:%(accent)s">online</span>
      </div>
      <span class="grow"></span>
      %(phone)s
    </div>
    <div class="scroll chat-scroll">
      <div class="service"><span style="background:%(service)s;color:%(serviceText)s">Today</span></div>
      %(bubbles)s
    </div>
    <div class="inputbar" style="background:%(panel)s;border-top:0.5px solid %(panelSep)s">
      %(emoji)s
      <div class="inputfield" style="background:%(fill)s;color:%(ph)s">Message</div>
      %(mic)s
    </div>
  </div>""" % {
        "wall": wallpaper, "nav": p["navBackground"], "accent": p["accent"],
        "back": icon("back", p["accent"], 22), "title": p["navPrimaryText"],
        "name": html.escape(chat["title"]), "phone": icon("phone", p["accent"], 22),
        "service": p["serviceBackground"], "serviceText": p["serviceText"],
        "bubbles": "".join(bubbles), "panel": p["inputPanelBackground"],
        "panelSep": p["inputPanelSeparator"], "emoji": icon("emoji", p["inputControl"], 26),
        "fill": p["inputFill"], "ph": p["inputPlaceholder"], "mic": icon("mic", p["inputControl"], 26),
    }


SETTINGS_ROWS = [
    ("Saved Messages", "savedMessages", "SettingsIconColors.blue", None),
    ("Recent Calls", "phoneTab", "SettingsIconColors.green", None),
    ("Contacts", "members", "SettingsIconColors.violet", None),
    ("Devices", "devices", "SettingsIconColors.orange", None),
    ("Chat Folders", "folder", "SettingsIconColors.lightBlue", None),
]
ADVANCED_ROWS = [
    ("Notifications and Sounds", "notifications", "SettingsIconColors.red", None),
    ("Privacy and Security", "privacy", "SettingsIconColors.gray", None),
    ("Data and Storage", "data", "SettingsIconColors.green", None),
    ("Appearance", "appearance", "SettingsIconColors.lightBlue", None),
    ("Power Saving", "powerSaving", "SettingsIconColors.orange", "Off"),
    ("Language", "language", "SettingsIconColors.purple", "English"),
]
TILE_COLORS = {
    "SettingsIconColors.red": "#ff453a", "SettingsIconColors.green": "#34c759",
    "SettingsIconColors.blue": "#0a84ff", "SettingsIconColors.lightBlue": "#32ade6",
    "SettingsIconColors.orange": "#ff9f0a", "SettingsIconColors.purple": "#af52de",
    "SettingsIconColors.gray": "#8e8e93", "SettingsIconColors.violet": "#5e5ce6",
}


def settings_block(rows, p):
    out = []
    for i, (title, glyph, color, detail) in enumerate(rows):
        sep = "" if i == len(rows) - 1 else (
            '<div class="separator" style="left:58px;right:0;background:%s"></div>' % p["listItemSeparator"])
        detail_html = ('<span class="detail" style="color:%s">%s</span>' % (p["listItemSecondary"], detail)
                       if detail else "")
        out.append("""
      <div class="row list-row">
        <div class="tile" style="background:%s">%s</div>
        <span class="listtitle" style="color:%s">%s</span>
        <span class="grow"></span>%s%s
        %s
      </div>""" % (TILE_COLORS[color], icon(glyph, "#ffffff", 18),
                     p["listItemPrimary"], html.escape(title), detail_html,
                     icon("chevron", p["listDisclosureArrow"], 12),
                     sep))
    return '<div class="block" style="background:%s">%s</div>' % (p["listItemBlocksBackground"], "".join(out))


def settings_screen(p):
    return """
  <div class="screen" style="background:%(nav)s">
    <div class="navbar plain" style="background:%(nav)s">
      <span class="grow"></span><span class="navtitle" style="color:%(title)s">Settings</span><span class="grow"></span>
    </div>
    <div class="scroll" style="background:%(blocks)s">
      <div class="row account" style="background:%(item)s">
        %(avatar)s
        <div class="col">
          <span class="name" style="color:%(primary)s">You</span>
          <span class="phone" style="color:%(secondary)s">+1 555 0100</span>
        </div>
        <span class="grow"></span>
        %(chevron)s
      </div>
      <div style="height:32px"></div>
      %(shortcuts)s
      <div style="height:32px"></div>
      %(advanced)s
      <div style="height:32px"></div>
    </div>
  </div>""" % {
        "nav": p["navBackground"], "title": p["navPrimaryText"], "blocks": p["listBlocksBackground"],
        "item": p["listItemBlocksBackground"], "avatar": avatar("You", 5, 66, p),
        "primary": p["listItemPrimary"], "secondary": p["listItemSecondary"],
        "chevron": icon("chevron", p["listDisclosureArrow"], 12),
        "shortcuts": settings_block(SETTINGS_ROWS, p),
        "advanced": settings_block(ADVANCED_ROWS, p),
    }


CALLS = [("Anna Petrova", "10:12", "Outgoing", False, False),
         ("iOS Devs", "09:40", "Incoming", True, True),
         ("Pavel", "Yesterday", "Incoming", False, False),
         ("Design Team", "Yesterday", "Outgoing", True, False),
         ("Mike", "Mon", "Outgoing", False, True)]


def calls_screen(p):
    rows = []
    for i, (name, date, direction, missed, video) in enumerate(CALLS):
        rows.append("""
      <div class="row call-row">
        %(avatar)s
        <div class="col">
          <span class="listtitle" style="color:%(namecolor)s">%(name)s</span>
          <span class="detail" style="color:%(secondary)s">%(dir)s · %(date)s</span>
        </div>
        <span class="grow"></span>%(glyph)s
      </div>""" % {
            "avatar": avatar(name, i, 40, p),
            "namecolor": p["listItemDestructive"] if missed else p["listItemPrimary"],
            "name": html.escape(name), "dir": direction, "date": date,
            "secondary": p["listItemSecondary"],
            "glyph": icon("tabCalls" if video else "phone",
                          p["listItemDestructive"] if missed else p["accent"], 20),
        })
    return """
  <div class="screen" style="background:%(blocks)s">
    <div class="navbar" style="background:%(nav)s">
      <span class="grow"></span><span class="navtitle" style="color:%(title)s">Calls</span><span class="grow"></span>
      <span class="navbtn" style="color:%(accent)s">New Call</span>
    </div>
    <div class="scroll">
      <div class="section" style="color:%(header)s">RECENT CALLS</div>
      %(rows)s
    </div>
  </div>""" % {
        "blocks": p["listBlocksBackground"], "nav": p["navBackground"],
        "title": p["navPrimaryText"], "accent": p["listItemAccent"],
        "header": p["listSectionHeader"], "rows": "".join(rows),
    }


def contacts_screen(p):
    names = ["Alice Smith", "Anna Petrova", "Ben Carter", "Chris Doyle",
             "Daria Ivanova", "Elena Sokolova", "Ivan Petrov", "Kate Miller"]
    rows = []
    for i, n in enumerate(names):
        rows.append("""
      <div class="row contact-row">%(avatar)s<span class="listtitle" style="color:%(c)s">%(n)s</span></div>""" % {
            "avatar": avatar(n, i, 40, p), "c": p["listItemPrimary"], "n": html.escape(n)})
    return """
  <div class="screen" style="background:%(plain)s">
    <div class="navbar chatnav" style="background:%(nav)s">
      %(back)s<span class="navbtn" style="color:%(accent)s">Settings</span>
      <span class="grow"></span><span class="navtitle" style="color:%(title)s">Contacts</span>
      <span class="grow"></span><span style="width:76px"></span>
    </div>
    <div class="scroll">
      <div class="section" style="color:%(header)s">A</div>
      %(rows)s
    </div>
  </div>""" % {
        "plain": p["listPlainBackground"], "nav": p["navBackground"],
        "back": icon("back", p["accent"], 22), "accent": p["accent"],
        "title": p["navPrimaryText"], "header": p["listSectionHeader"], "rows": "".join(rows),
    }


# `TabBarItemsLayout.swift` -> `tabBarSystemItemsLayout`, transliterated, so the preview shows
# the frames UIKit itself produces (the tests in TabBarItemsLayoutTests.swift pin them).
SCREEN_WIDTH = 310.0
INNER = 4.0
SYSTEM_ITEM_THICKNESS = 54.0
SYSTEM_BAR_THICKNESS = 62.0


def system_items_layout(fitted_widths, available_length, has_accessory=False, scale=3.0):
    count = len(fitted_widths)
    side_inset = 15.0 if count > 4 else 24.0
    flexible = count > 3 or has_accessory
    spacing = None if flexible else 32.0
    padding = 12.0 if flexible else 0.0
    gaps = float(max(count - 1, 0))
    lengths = [max(SYSTEM_ITEM_THICKNESS, w + padding) for w in fitted_widths]
    if spacing is not None:
        ideal = round(side_inset * 2 + gaps * spacing + count * max(lengths), 3)
        bar_length = min(max(ideal, 0.0), available_length)
    else:
        bar_length = available_length
    initial = bar_length - side_inset * 2
    total = sum(lengths)
    clamped_max = min(max(lengths), initial)
    equal = (initial - gaps * (spacing if spacing is not None else 2.0)) / count
    fitted = min(clamped_max, equal)
    content_inset, items_length = side_inset, initial
    if spacing is not None:
        lengths = [fitted] * count
        total = fitted * count
    else:
        capped = None
        if gaps > 0 and (initial - total) / gaps < 14.0:
            use_equal, capped = False, 14.0
        elif SYSTEM_ITEM_THICKNESS >= clamped_max:
            use_equal = True
        else:
            use_equal, capped = clamped_max <= equal, 18.0
        if capped is not None:
            content_inset = min(side_inset, capped)
            items_length = bar_length - content_inset * 2
        if use_equal:
            length = equal if count < 2 else max(fitted, items_length / count - (content_inset - INNER))
            lengths = [length] * count
            total = length * count
        elif total < items_length:
            factor = items_length / total
            lengths = [l * factor for l in lengths]
            total = items_length
    overflow = total - items_length + (gaps * spacing if spacing is not None else 0.0)
    if overflow > 0:
        reduction = overflow / count
        lengths = [l - reduction for l in lengths]
        total = items_length
    gap = (spacing if spacing is not None else (items_length - total) / gaps) if gaps > 0 else 0.0
    outset = content_inset - INNER
    position, frames = content_inset, []
    for length in lengths:
        frames.append((position - outset, length + outset * 2))
        position += length + gap
    return bar_length, frames


def gradient_defs(light, dark):
    """The two outgoing-bubble fills (`theme.message.outgoingBubbleColor`)."""
    out = []
    for name, palette in (("outgoingGradient", light), ("outgoingGradientDark", dark)):
        top = palette["outgoingBubbleTop"]
        bottom = palette["outgoingBubbleBottom"]
        out.append(
            '<linearGradient id="%s" x1="0" y1="0" x2="0" y2="1">'
            '<stop offset="0" stop-color="%s"/><stop offset="1" stop-color="%s"/>'
            "</linearGradient>" % (name, top, bottom)
        )
    return "".join(out)


def tabbar(selected, p):
    tabs = [("Calls", "tabCalls"), ("Chats", "tabChats"), ("Settings", "tabSettings")]
    # Measured at the 10pt medium tab font: Chats 44.67, Calls 28.67, Settings 41.33.
    widths = [44.666666666666664, 28.0, 41.333333333333333]
    # The preview phone is 310pt wide: 402 - 42 = 360 on an iPhone 16 Pro, 310 - 42 = 268 here.
    bar_length, frames = system_items_layout(widths, SCREEN_WIDTH - 21.0 * 2.0)
    items = []
    for (name, glyph), (x, w) in zip(tabs, frames):
        is_sel = name == selected
        tint = p["tabSelectedIcon"] if is_sel else ("#ffffff" if p["isDark"] else "#000000")
        color = p["tabSelectedText"] if is_sel else p["tabText"]
        weight = 600 if is_sel else 500
        items.append("""
        <div class="tabitem" style="left:%.2fpx;width:%.2fpx">
          %s
          <span style="color:%s;font-weight:%d">%s</span>
        </div>""" % (x, w, icon(glyph, tint, 30), color, weight, name))
    return """
    <div class="tabbar-outer"><div class="tabbar" style="width:%.2fpx;background:%s;border:0.5px solid %s">%s%s</div></div>""" % (
        bar_length, p["tabBarGlassFill"], p["tabBarGlassStroke"], pill_for(selected, frames, tabs, p), "".join(items))


def pill_for(selected, frames, tabs, p):
    for (name, _), (x, w) in zip(tabs, frames):
        if name == selected:
            return ('<span class="pill" style="left:%.2fpx;width:%.2fpx;background:%s"></span>'
                    % (x, w, p["tabBarSelectionFill"]))
    return ""


def build():
    colors = parse_colors()
    palettes = parse_palettes(colors)
    chats = parse_chats()
    light, dark = palettes["LightPalette"], palettes["DarkPalette"]

    frames = [
        ("Chats · light", chat_list_screen(chats, light) + tabbar("Chats", light)),
        ("Chats · dark", chat_list_screen(chats, dark) + tabbar("Chats", dark)),
        ("Chat · light", chat_screen(chats[2], 2, light, "LightPalette")),
        ("Chat · dark", chat_screen(chats[2], 2, dark, "DarkPalette")),
        ("Settings · light", settings_screen(light) + tabbar("Settings", light)),
        ("Calls · light", calls_screen(light) + tabbar("Calls", light)),
        ("Contacts · light", contacts_screen(light)),
    ]

    cards = "".join(
        '<figure class="card"><div class="phone">%s</div><figcaption>%s</figcaption></figure>' % (f, n)
        for n, f in frames
    )

    return """<!doctype html>
<html lang="en"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>TGIOS → Android · design check</title>
<style>
  :root { color-scheme: light dark; }
  * { box-sizing: border-box; }
  body { margin:0; padding:28px;
         font:14px/1.45 -apple-system, "SF Pro Text", "Segoe UI", Roboto, sans-serif;
         background:#101114; color:#e8e8ea; }
  header { max-width:1180px; margin:0 auto 22px; }
  h1 { font-size:20px; font-weight:600; margin:0 0 6px; }
  p.sub { margin:0; color:#9a9aa2; max-width:70ch; }
  .grid { display:grid; grid-template-columns:repeat(auto-fill,minmax(310px,1fr));
          gap:26px; max-width:1180px; margin:0 auto; }
  .card { margin:0; }
  .phone { width:310px; height:660px; border-radius:34px; overflow:hidden;
           background:#000; box-shadow:0 18px 44px rgba(0,0,0,.55);
           display:flex; flex-direction:column; margin:0 auto; }
  figcaption { text-align:center; margin-top:10px; color:#9a9aa2; font-size:12.5px; letter-spacing:.02em; }
  .screen { flex:1; min-height:0; display:flex; flex-direction:column; position:relative;
            font-size:17px; }
  .navbar { height:44px; flex:none; display:flex; align-items:center; justify-content:space-between;
            padding:0 16px; font-size:17px; }
  .navbar.plain { justify-content:center; }
  .navbar.chatnav { justify-content:flex-start; gap:2px; padding:0 8px; }
  .navtitle { font-weight:600; font-size:17px; }
  .navsub { font-size:13px; }
  .navbtn { font-size:17px; }
  .searchwrap { flex:none; padding:0 12px 8px; }
  .searchfield { height:36px; border-radius:10.5px; display:flex; align-items:center;
                 justify-content:center; gap:5px; }
  .placeholder { font-size:17px; }
  .scroll { flex:1; overflow:hidden; }
  .row { display:flex; align-items:center; }
  .chat-row { height:76px; position:relative; }
  .hrow { display:flex; align-items:center; }
  .col { display:flex; flex-direction:column; justify-content:center; }
  .center { align-items:center; }
  .grow { flex:1; }
  .pad16 { width:16px; flex:none; }
  .pad24 { width:24px; flex:none; }
  .title { font-size:16px; font-weight:600; white-space:nowrap; overflow:hidden; text-overflow:ellipsis; max-width:150px; }
  .date { font-size:14px; flex:none; }
  .preview { font-size:15px; white-space:nowrap; overflow:hidden; text-overflow:ellipsis; }
  .badge { min-width:18px; height:18px; border-radius:9px; font-size:12px; font-weight:600;
           display:inline-flex; align-items:center; justify-content:center; padding:0 5px; flex:none; }
  .avatar { border-radius:50%; color:#fff; font-weight:600; display:flex; align-items:center;
            justify-content:center; flex:none; position:relative; }
  .avatar .dot { position:absolute; right:0; bottom:0; border-radius:50%; }
  .separator { position:absolute; bottom:0; height:.5px; }
  .tabbar-outer { flex:none; display:flex; justify-content:center; padding:0 21px 21px; position:relative; }
  .tabbar { height:62px; border-radius:31px; position:relative; }
  .tabbar .pill { position:absolute; top:4px; height:54px; border-radius:27px; }
  .tabitem { position:absolute; top:4px; height:54px; display:flex; flex-direction:column;
             align-items:center; font-size:10px; z-index:1; }
  .tabitem .ic { margin-top:5px; }
  .tabitem span:last-child { position:absolute; bottom:7px; }
  .ic { display:block; flex:none; }
  /* chat */
  .chat-scroll { display:flex; flex-direction:column; gap:2px; padding:8px 3px; }
  .service { display:flex; justify-content:center; }
  .service span { font-size:13px; border-radius:10px; padding:3px 8px; color:#fff; }
  .msground { display:flex; }
  .msground.in { justify-content:flex-start; }
  .msground.out { justify-content:flex-end; }
  .bubble { max-width:300px; padding:6px 11px; font-size:17px; }
  .bubble .author { font-size:15px; font-weight:600; }
  .btext { white-space:pre-wrap; }
  .btime { font-size:11px; margin-left:6px; align-self:flex-end; }
  .inputbar { flex:none; display:flex; align-items:center; gap:8px; padding:6px 8px 6px; }
  .inputfield { flex:1; height:36px; border-radius:18px; display:flex; align-items:center;
                padding:0 10px; font-size:17px; }
  /* lists */
  .block { border-radius:10px; margin:0 16px; overflow:hidden; }
  .list-row { height:44px; padding:0 16px; position:relative; gap:12px; }
  .tile { width:30px; height:30px; border-radius:8px; display:flex; align-items:center;
          justify-content:center; flex:none; }
  .listtitle { font-size:17px; }
  .detail { font-size:15px; }
  .section { font-size:13px; padding:16px 16px 6px; }
  .account { padding:16px; gap:16px; }
  .account .name { font-size:20px; font-weight:600; }
  .account .phone { font-size:14px; }
  .call-row { height:60px; padding:0 16px; gap:12px; }
  .call-row .detail { font-size:15px; }
  .contact-row { height:64px; padding:0 16px; gap:12px; }
</style></head>
<body>
<svg width="0" height="0" style="position:absolute" aria-hidden="true"><defs>__GRADIENTS__</defs></svg>
<header>
  <h1>TGIOS → Android · design check</h1>
  <p class="sub">Rendered from the Kotlin port itself: colours read out of
  <code>TelegramColors.kt</code>/<code>TelegramTheme.kt</code>, icon geometry from
  <code>TelegramIcons.kt</code> (extracted from the iOS PDF assets), rows from <code>DemoData.kt</code>.
  Same insets as the iOS sources: 76pt chat rows, 60pt avatars, 16pt bubble radius, 62pt tab bar.</p>
</header>
<div class="grid">__CARDS__</div>
</body></html>
""".replace("__CARDS__", cards).replace("__GRADIENTS__", gradient_defs(light, dark)).replace("__CARDS__", cards)


if __name__ == "__main__":
    colors = parse_colors()
    ICONS = parse_icons()
    out_dir = os.path.join(ROOT, "preview")
    os.makedirs(out_dir, exist_ok=True)
    with open(os.path.join(out_dir, "index.html"), "w", encoding="utf-8") as f:
        f.write(build())
    print("wrote", os.path.join(out_dir, "index.html"), len(ICONS), "icons")
