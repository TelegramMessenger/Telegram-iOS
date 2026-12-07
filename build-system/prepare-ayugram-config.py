"""Generate the ignored build configuration from a GitHub Actions secret."""
import json
import os
from pathlib import Path
import re

api_hash = os.environ.get("TELEGRAM_API_HASH", "")
if not re.fullmatch(r"[0-9a-fA-F]{32}", api_hash):
    raise SystemExit("Set the repository Actions secret TELEGRAM_API_HASH to your Telegram API hash (32 hex characters).")
config = json.loads(Path("build-system/ayugram-configuration.template.json").read_text())
config["api_hash"] = api_hash
config["team_id"] = ""
target = Path("build-input/ayugram-configuration.json")
target.parent.mkdir(exist_ok=True)
descriptor = os.open(target, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
with os.fdopen(descriptor, "w") as handle:
    json.dump(config, handle)
print("AyuGram configuration prepared; no Apple signing identity is required.")
