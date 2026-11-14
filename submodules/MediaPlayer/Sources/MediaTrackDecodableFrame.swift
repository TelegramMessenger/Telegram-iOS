import Foundation
import CoreMedia
import FFMpegBinding

func ffmpegPacketDuration(_ duration: Int64, timebase: CMTime) -> CMTime? {
    guard duration > 0, timebase.value > 0, timebase.timescale > 0 else {
        return nil
    }
    let (value, overflow) = duration.multipliedReportingOverflow(by: timebase.value)
    return overflow ? nil : CMTimeMake(value: value, timescale: timebase.timescale)
}

public enum MediaTrackFrameType {
    case video
    case audio
}

public final class MediaTrackDecodableFrame {
    public let type: MediaTrackFrameType
    public let packet: FFMpegPacket
    public let pts: CMTime
    public let dts: CMTime
    public let duration: CMTime
    
    public init(type: MediaTrackFrameType, packet: FFMpegPacket, pts: CMTime, dts: CMTime, duration: CMTime) {
        self.type = type
        
        self.pts = pts
        self.dts = dts
        self.duration = duration
        
        self.packet = packet
    }
    
    public func copyPacketData() -> Data {
        return Data(bytes: self.packet.data, count: Int(self.packet.size))
    }
}
