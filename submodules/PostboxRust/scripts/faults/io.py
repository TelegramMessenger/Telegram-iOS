from pathlib import Path
from textwrap import indent


def _syscall_patch(call, name, spaces, release=""):
    original = f"if {call} != 0 {{\n    success = false\n}}\n"
    operation = call.replace(
        "destination",
        f'''{{
    if ProcessInfo.processInfo.environment["POSTBOX_FAULT"] == "{name}" {{
{release}        FileHandle.standardError.write(Data("FAULT {name}\\n".utf8))
        return -1
    }}
    return destination
}}()''',
    )
    replacement = original.replace(call, operation)
    return indent(original, " " * spaces), indent(replacement, " " * spaces)


def patch(root: Path):
    production = Path(__file__).resolve().parents[3] / "Postbox" / "Sources"
    sites = (
        ("MediaBoxContent.swift", "close(destination)", "export-close", 8,
         "        precondition(close(destination) == 0)\n"),
        ("MediaBoxEncryptionMigration.swift", "success && fsync(destination)", "migration-sync", 8, ""),
        ("MediaBoxFileContextV2Impl.swift", "success && fsync(destination)", "overlap-sync", 12, ""),
    )
    updates = []
    for file_name, call, name, spaces, release in sites:
        path = root / file_name
        checked_in = production / file_name
        if path.is_symlink() or path.samefile(checked_in) or path.stat().st_nlink != 1:
            raise AssertionError(f"Expected copied Postbox source: {path}")
        original, replacement = _syscall_patch(call, name, spaces, release)
        source = path.read_bytes()
        anchor = ("\n" + original).encode("utf-8")
        if source.count(anchor) != 1:
            raise AssertionError(f"Expected one original site for {name} in {path}")
        updates.append((path, source.replace(anchor, ("\n" + replacement).encode("utf-8"))))
    for path, source in updates:
        path.write_bytes(source)
