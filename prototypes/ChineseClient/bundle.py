"""Package the offline HTML from the prototype's source files."""

import base64
import mimetypes
from pathlib import Path
import re
from zipfile import ZIP_DEFLATED, ZipFile, ZipInfo


ROOT = Path(__file__).resolve().parent


def inline_asset(match):
    path = ROOT / match.group()
    mime = mimetypes.guess_type(path.name)[0]
    data = base64.b64encode(path.read_bytes()).decode("ascii")
    return f"data:{mime};base64,{data}"


def read_source(path):
    source = (ROOT / path).read_text(encoding="utf-8")
    return re.sub(r"assets/[A-Za-z0-9_.-]+", inline_asset, source)


def main():
    document = read_source("index.html")
    document = re.sub(
        r'<link rel="stylesheet" href="([^"]+)">',
        lambda match: "<style>\n" + read_source(match[1]) + "\n</style>",
        document,
    )
    script_tag = r'<script defer src="([^"]+)"></script>'
    scripts = [
        "<script>\n" + read_source(path).replace("</script>", r"<\/script>") + "\n</script>"
        for path in re.findall(script_tag, document)
    ]
    document = re.sub(script_tag + r"\n?", "", document)
    credits = (ROOT / "assets/SOURCES.md").read_text(encoding="utf-8").replace("--", "—")
    document = document.replace("</body>", f"<!-- Media credits\n{credits}\n-->\n" + "\n".join(scripts) + "\n</body>")
    html = ROOT / "Telegram-UI-Review.html"
    html.write_text(document, encoding="utf-8")
    # Keep ZIP metadata stable across builds with identical source.
    member = ZipInfo(html.name, date_time=(1980, 1, 1, 0, 0, 0))
    with ZipFile(ROOT / "Telegram-UI-Review.zip", mode="w") as archive:
        archive.writestr(member, html.read_bytes(), compress_type=ZIP_DEFLATED, compresslevel=9)


if __name__ == "__main__":
    main()
