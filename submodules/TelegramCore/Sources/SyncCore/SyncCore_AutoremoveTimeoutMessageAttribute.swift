import Foundation
import Postbox

public let viewOnceTimeout: Int32 = 0x7fffffff

public func autoremoveExpiryTimestamp(countdownBeginTime: Int32, timeout: Int32) -> Int32 {
    let (sum, overflow) = countdownBeginTime.addingReportingOverflow(timeout)
    return overflow ? Int32.max : sum
}

public class AutoremoveTimeoutMessageAttribute: MessageAttribute {
    public let timeout: Int32
    public let countdownBeginTime: Int32?
    
    public var associatedMessageIds: [MessageId] = []
    
    public let automaticTimestampBasedAttribute: (UInt16, Int32)?
    
    public init(timeout: Int32, countdownBeginTime: Int32?) {
        self.timeout = timeout
        self.countdownBeginTime = countdownBeginTime
        
        if let countdownBeginTime = countdownBeginTime {
            self.automaticTimestampBasedAttribute = (0, autoremoveExpiryTimestamp(countdownBeginTime: countdownBeginTime, timeout: timeout))
        } else {
            self.automaticTimestampBasedAttribute = nil
        }
    }
    
    required public init(decoder: PostboxDecoder) {
        self.timeout = decoder.decodeInt32ForKey("t", orElse: 0)
        self.countdownBeginTime = decoder.decodeOptionalInt32ForKey("c")
        
        if let countdownBeginTime = self.countdownBeginTime {
            self.automaticTimestampBasedAttribute = (0, autoremoveExpiryTimestamp(countdownBeginTime: countdownBeginTime, timeout: self.timeout))
        } else {
            self.automaticTimestampBasedAttribute = nil
        }
    }
    
    public func encode(_ encoder: PostboxEncoder) {
        encoder.encodeInt32(self.timeout, forKey: "t")
        if let countdownBeginTime = self.countdownBeginTime {
            encoder.encodeInt32(countdownBeginTime, forKey: "c")
        } else {
            encoder.encodeNil(forKey: "c")
        }
    }
}

public class AutoclearTimeoutMessageAttribute: MessageAttribute {
    public let timeout: Int32
    public let countdownBeginTime: Int32?
    
    public var associatedMessageIds: [MessageId] = []
    
    public let automaticTimestampBasedAttribute: (UInt16, Int32)?
    
    public init(timeout: Int32, countdownBeginTime: Int32?) {
        self.timeout = timeout
        self.countdownBeginTime = countdownBeginTime
        
        if let countdownBeginTime = countdownBeginTime {
            if self.timeout == viewOnceTimeout {
                self.automaticTimestampBasedAttribute = (1, countdownBeginTime)
            } else {
                self.automaticTimestampBasedAttribute = (1, autoremoveExpiryTimestamp(countdownBeginTime: countdownBeginTime, timeout: timeout))
            }
        } else {
            self.automaticTimestampBasedAttribute = nil
        }
    }
    
    required public init(decoder: PostboxDecoder) {
        self.timeout = decoder.decodeInt32ForKey("t", orElse: 0)
        self.countdownBeginTime = decoder.decodeOptionalInt32ForKey("c")
        
        if let countdownBeginTime = self.countdownBeginTime {
            if self.timeout == viewOnceTimeout {
                self.automaticTimestampBasedAttribute = (1, countdownBeginTime)
            } else {
                self.automaticTimestampBasedAttribute = (1, autoremoveExpiryTimestamp(countdownBeginTime: countdownBeginTime, timeout: self.timeout))
            }
        } else {
            self.automaticTimestampBasedAttribute = nil
        }
    }
    
    public func encode(_ encoder: PostboxEncoder) {
        encoder.encodeInt32(self.timeout, forKey: "t")
        if let countdownBeginTime = self.countdownBeginTime {
            encoder.encodeInt32(countdownBeginTime, forKey: "c")
        } else {
            encoder.encodeNil(forKey: "c")
        }
    }
}

/// The duration the countdown of timed `media` is raised to when it is opened (`mediaTimerTimeoutOnOpening`): the
/// first file's, nil when it is a photo.
func mediaTimerDuration(media: [Media]) -> Double? {
    for media in media {
        switch media {
        case _ as TelegramMediaImage:
            return nil
        case let file as TelegramMediaFile:
            return file.duration
        default:
            break
        }
    }
    return nil
}

/// The timeout a media timer stores once the recipient opens the media: at least the media's duration, so that
/// the countdown outlasts playback. View once is left as it is, and so is a timer whose media reports a duration out of
/// range: clamping it would stop the raised timer from matching the duration in `isMediaViewTimer`.
func mediaTimerTimeoutOnOpening(timeout: Int32, mediaDuration: Double?) -> Int32 {
    if let mediaDuration, mediaDuration.isFinite, mediaDuration < Double(Int32.max), timeout != viewOnceTimeout {
        return max(timeout, Int32(mediaDuration))
    }
    return timeout
}

/// Whether an `AutoremoveTimeoutMessageAttribute` is a view timer for the message's media, which makes the media
/// self-destructing (`containsSecretMedia`), rather than a chat's auto-delete period. A secret chat keeps both kinds
/// of timer in this attribute, so it is one when it is view once or at most a minute. Opening the media raises a media
/// timer to the media's duration (`mediaTimerTimeoutOnOpening`), so a started timer equal to the duration of a video
/// longer than a minute is one as well, whatever the timer was. An `AutoclearTimeoutMessageAttribute` is always the
/// media timer of a cloud chat and needs no such test.
func isMediaViewTimer(timeout: Int32, countdownBeginTime: Int32?, media: [Media]) -> Bool {
    if timeout == viewOnceTimeout || timeout <= 1 * 60 {
        return true
    }
    if let countdownBeginTime, countdownBeginTime != 0, let duration = mediaTimerDuration(media: media), duration.isFinite, Double(timeout) == duration.rounded(.towardZero) {
        return true
    }
    return false
}

public extension Message {
    var autoremoveAttribute: AutoremoveTimeoutMessageAttribute? {
        for attribute in self.attributes {
            if let attribute = attribute as? AutoremoveTimeoutMessageAttribute {
                return attribute
            }
        }
        return nil
    }
    
    var autoclearAttribute: AutoclearTimeoutMessageAttribute? {
        for attribute in self.attributes {
            if let attribute = attribute as? AutoclearTimeoutMessageAttribute {
                return attribute
            }
        }
        return nil
    }
    
    var minAutoremoveOrClearTimeout: Int32? {
        var timeout: Int32?
        for attribute in self.attributes {
            if let attribute = attribute as? AutoremoveTimeoutMessageAttribute {
                if attribute.timeout == viewOnceTimeout {
                    return attribute.timeout
                }
                if let timeoutValue = timeout {
                    timeout = min(timeoutValue, attribute.timeout)
                } else {
                    timeout = attribute.timeout
                }
            } else if let attribute = attribute as? AutoclearTimeoutMessageAttribute {
                if attribute.timeout == viewOnceTimeout {
                    return attribute.timeout
                }
                if let timeoutValue = timeout {
                    timeout = min(timeoutValue, attribute.timeout)
                } else {
                    timeout = attribute.timeout
                }
            }
        }
        return timeout
    }
    
    var containsSecretMedia: Bool {
        if !self.hasMediaViewTimer {
            return false
        }
        
        for media in self.media {
            switch media {
                case _ as TelegramMediaImage:
                    return true
                case let file as TelegramMediaFile:
                    if file.isVideo || file.isAnimated || file.isVoice || file.isMusic {
                        return true
                    }
                default:
                    break
            }
        }
        
        return false
    }
    
    /// Whether one of the message's timers is a view timer for its media, not only a chat's auto-delete period: a
    /// cloud chat's media timer (`AutoclearTimeoutMessageAttribute`), or an autoremove timer that `isMediaViewTimer`
    /// tells to be one.
    var hasMediaViewTimer: Bool {
        for attribute in self.attributes {
            if let attribute = attribute as? AutoremoveTimeoutMessageAttribute {
                if isMediaViewTimer(timeout: attribute.timeout, countdownBeginTime: attribute.countdownBeginTime, media: self.media) {
                    return true
                }
            } else if attribute is AutoclearTimeoutMessageAttribute {
                return true
            }
        }
        return false
    }
    
    var isSelfExpiring: Bool {
        return self.minAutoremoveOrClearTimeout != nil
    }
}

