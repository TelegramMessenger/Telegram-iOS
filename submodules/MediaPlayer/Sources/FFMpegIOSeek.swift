import Foundation

private let FFMPEG_AVSEEK_FORCE: Int32 = 0x20000

// The position an AVIO seek callback moves to, or nil when it lies outside 0...size. FFmpeg's avio_seek hands the
// callback absolute positions (SEEK_SET), avio_size falls back to (-1, SEEK_END) and avio_seek_time asks (0,
// SEEK_CUR); AVSEEK_SIZE is answered before this. A demuxer seeks wherever the file says (a Matroska SeekHead entry
// can be any Int64), so a callback must reject such a position (returning -EINVAL) before its reader does
// arithmetic on it, or a read or prefetch range past it overflows Int64 and traps.
func ffmpegIOSeekTarget(offset: Int64, whence: Int32, position: Int64, size: Int64) -> Int64? {
    let base: Int64
    switch whence & ~FFMPEG_AVSEEK_FORCE {
    case SEEK_SET:
        base = 0
    case SEEK_CUR:
        base = position
    case SEEK_END:
        base = size
    default:
        return nil
    }
    let (target, overflow) = base.addingReportingOverflow(offset)
    if overflow || target < 0 || target > size {
        return nil
    }
    return target
}
