def replace(source, original, replacement):
    if source.count(original) != 1:
        raise AssertionError(f"Expected one pinned source match for {original!r}")
    return source.replace(original, replacement, 1)


def migration(source):
    source = replace(
        source,
        "afterWait: (String) -> Void = { _ in }) -> Bool {",
        "afterWait: (String) -> Void = { _ in }, observeWait: (useconds_t) -> Void = { _ in }) -> Bool {",
    )
    attempt = """        for attempt in 0 ..< 2 {
            let source = paths[attempt % 2]
"""
    source = replace(
        source,
        attempt,
        """        let fault = ProcessInfo.processInfo.environment["POSTBOX_FAULT"] ?? ""
        let injectChangeTime = ["clock-ctime-unchanged", "clock-ctime-retry-advance",
            "clock-ctime-wait-capped", "clock-ctime-no-wait"].contains(fault)
""" + attempt,
    )
    source = replace(
        source,
        """                let now = Int64(bitPattern: clock_gettime_nsec_np(CLOCK_REALTIME))
                if now < target {
""",
        """                let now: Int64
                switch fault {
                case "clock-ctime-wait-capped": now = target - 2_000_000_000
                case "clock-ctime-no-wait": now = target
                default: now = injectChangeTime ? target - 1_000_000 : Int64(bitPattern: clock_gettime_nsec_np(CLOCK_REALTIME))
                }
                if now < target {
                    observeWait(useconds_t(min(target - now, 1_100_000_000) / 1000))
""",
    )
    source = replace(
        source,
        "                    usleep(useconds_t(min(target - now, 1_100_000_000) / 1000))\n",
        "",
    )
    return replace(
        source,
        """            if renamed.st_ino != created.st_ino || renamed.st_dev != created.st_dev || before.st_ino != created.st_ino || before.st_dev != created.st_dev {
""",
        r"""            if injectChangeTime {
                renamed.st_ctimespec = before.st_ctimespec
                if attempt == 1 {
                    if fault == "clock-ctime-retry-advance" {
                        renamed.st_ctimespec.tv_sec += 1
                    }
                    FileHandle.standardError.write(Data("FAULT \(fault)\n".utf8))
                }
            }
            if renamed.st_ino != created.st_ino || renamed.st_dev != created.st_dev || before.st_ino != created.st_ino || before.st_dev != created.st_dev {
""",
    )


def cleanup(source):
    source = replace(
        source,
        """            var isSymbolicLink = dirp.pointee.d_type == DT_LNK
            if dirp.pointee.d_type == DT_UNKNOWN {
""",
        r"""            var entryType = dirp.pointee.d_type
            if strncmp(&dirp.pointee.d_name.0, "candidate", 1024) == 0,
               ProcessInfo.processInfo.environment["POSTBOX_FAULT"] == "clock-dirent-unknown" {
                entryType = UInt8(DT_UNKNOWN)
                FileHandle.standardError.write(Data("FAULT clock-dirent-unknown\n".utf8))
            }
            var isSymbolicLink = entryType == DT_LNK
            if entryType == DT_UNKNOWN {
""",
    )
    source = replace(
        source,
        """private func statForDirectory(path: String) -> Int64 {
    if #available(macOS 10.13, *) {
        var s = darwin_dirstat()
        var result = dirstat_np(path, 1, &s, MemoryLayout<darwin_dirstat>.size)
""",
        r"""func statForDirectory(path: String, observeFlags: (Int32) -> Void = { _ in }) -> Int64 {
    if #available(macOS 10.13, *) {
        func readStats(_ flags: Int32, _ stats: inout darwin_dirstat) -> Int32 {
            observeFlags(flags)
            let fault = ProcessInfo.processInfo.environment["POSTBOX_FAULT"]
            if flags == 1 && fault == "clock-dirstat-fast-error" {
                FileHandle.standardError.write(Data("FAULT clock-dirstat-fast-error\n".utf8))
                errno = ENOTSUP
                return -1
            }
            if flags == 1 && fault == "clock-dirstat-fast" {
                let result = dirstat_np(path, 0, &stats, MemoryLayout<darwin_dirstat>.size)
                if result != -1 {
                    FileHandle.standardError.write(Data("FAULT clock-dirstat-fast\n".utf8))
                }
                return result
            }
            return dirstat_np(path, flags, &stats, MemoryLayout<darwin_dirstat>.size)
        }
        var s = darwin_dirstat()
        var result = readStats(1, &s)
""",
    )
    return replace(
        source,
        "            result = dirstat_np(path, 0, &s, MemoryLayout<darwin_dirstat>.size)\n",
        "            result = readStats(0, &s)\n",
    )


def patch(root):
    from pathlib import Path

    root = root.resolve()
    checkout_sources = Path(__file__).resolve().parents[3] / "Postbox" / "Sources"
    if root == checkout_sources.resolve():
        raise AssertionError("Copy Postbox/Sources before applying faults")
    changes = {}
    for name, edit in (
        ("MediaBoxEncryptionMigration.swift", migration),
        ("TimeBasedCleanup.swift", cleanup),
    ):
        path = root / name
        if path.is_symlink() or path.stat().st_nlink != 1:
            raise AssertionError(f"Expected a copied file: {path}")
        changes[path] = edit(path.read_text(encoding="utf-8"))
    for path, source in changes.items():
        path.write_text(source, encoding="utf-8")
