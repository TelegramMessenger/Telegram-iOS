from pathlib import Path


def _replace(source: str, original: str, replacement: str) -> str:
    matches = source.count(original)
    if matches != 1:
        raise AssertionError(f"Expected one match, found {matches}: {original!r}")
    return source.replace(original, replacement, 1)


def patch(root: Path) -> None:
    cipher_path = root / "MediaBoxFileCipher.swift"
    production = Path(__file__).resolve().parents[3] / "Postbox/Sources/MediaBoxFileCipher.swift"
    if cipher_path.is_symlink() or cipher_path.samefile(production) or cipher_path.stat().st_nlink != 1:
        raise AssertionError("Expected an independent copy")
    cipher = cipher_path.read_text(encoding="utf-8")

    for function, pointer, result, syscall in (
        ("mediaBoxReadFully", "UnsafeMutableRawPointer", "Int", "pread"),
        ("mediaBoxPWriteFully", "UnsafeRawPointer", "Bool", "pwrite"),
    ):
        parameters = f"_ fd: Int32, _ buffer: {pointer}, _ count: Int, _ offset: Int64"
        signature = f"({parameters}) -> {result}"
        dependency = (
            f"syscall: (Int32, {pointer}, Int, Int64) -> Int = "
            f"{{ {syscall}($0, $1, $2, $3) }}"
        )
        call = "(fd, buffer.advanced(by: total), count - total, offset + Int64(total))"
        cipher = _replace(
            cipher,
            f"func {function}{signature} {{\n"
            "    var total = 0\n"
            "    while total < count {\n"
            f"        let result = {syscall}{call}\n"
            "        if result < 0 {\n"
            "            if errno == EINTR {\n"
            "                continue\n"
            "            }\n",
            f"func {function}({parameters}, {dependency}) -> {result} {{\n"
            "    var total = 0\n"
            "    while total < count {\n"
            f"        let result = syscall{call}\n"
            "        if result < 0 {\n"
            "            if errno == EINTR {\n"
            "                continue\n"
            "            }\n",
        )

    cipher_path.write_text(cipher, encoding="utf-8")
