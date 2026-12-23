import Foundation
import TDShim

/// Renders the body text of a message bubble. Mirrors `chatPreview`'s content labels for
/// non-text content but does not prepend a sender prefix (which is drawn as a separate
/// label above the bubble) and does not handle drafts (which are a chat-list concern only).
///
/// Returns `""` for content this milestone doesn't know how to render. Service messages
/// are handled separately; `messageBody` returns `""` for service content.
func messageBody(_ content: MessageContent) -> String {
    switch content {
    case .messageText(let t):    return t.text.text
    case .messagePhoto(let m):   return m.caption.text
    case .messageVideo(let m):   return m.caption.text
    case .messageVideoNote:      return ""
    case .messageVoiceNote(let m): return m.caption.text
    case .messageAudio(let m):   return m.caption.text
    case .messageSticker:        return ""
    case .messageDocument:       return "Document"
    case .messageLocation:       return ""
    case .messageVenue:          return ""
    case .messageContact:        return "Contact"
    case .messagePoll:           return ""
    default:                     return ""
    }
}

/// True for message content that has no dedicated bubble rendering and should show the
/// "Unsupported message" placeholder. Uses positive classification so TDLib's closed
/// `MessageContent` enum's `default` cleanly captures every unhandled type
/// (animations/GIFs, games, invoices, calls, dice, stories, gifts, expired media, …).
///
/// Service-message content is filtered to `.service` rows upstream (see
/// `serviceLineText`) and never reaches the bubble path, so it is irrelevant here.
/// `messageContact` is treated as supported — it keeps its existing "Contact" text
/// fallback in `messageBody`.
func isUnsupportedContent(_ content: MessageContent) -> Bool {
    switch content {
    case .messageText, .messagePhoto, .messageVideo, .messageVideoNote,
         .messageVoiceNote, .messageAudio, .messageSticker, .messageDocument,
         .messageLocation, .messageVenue, .messageContact, .messagePoll:
        return false
    default:
        return true
    }
}

/// True for self-destructing media: view-once, or self-destructing under a timer once opened. The
/// watch shows it only as a "can only be opened on your phone" placeholder, and never downloads it:
/// it does not open message content (`openMessageContent`), which is what starts the self-destruct,
/// and could not keep the media from being viewed again and again, so it leaves the media unopened
/// for the phone.
///
/// `hasSelfDestructType` is `Message.selfDestructType != nil`. A photo, video, round video or GIF also
/// says so itself (`isSecret`), checked as well for content that comes without its message (a reply's
/// inline content from another chat, although TDLib builds that with `isSecret` false today).
/// Text under a timer stays readable, as in the phone's chat; expired media has nothing to show.
func isPhoneOnlyContent(_ content: MessageContent, hasSelfDestructType: Bool) -> Bool {
    switch content {
    case .messagePhoto(let m) where m.isSecret:     return true
    case .messageVideo(let m) where m.isSecret:     return true
    case .messageVideoNote(let m) where m.isSecret: return true
    case .messageAnimation(let m) where m.isSecret: return true
    case .messageText, .messageExpiredPhoto, .messageExpiredVideo,
         .messageExpiredVideoNote, .messageExpiredVoiceNote:
        return false
    default:
        return hasSelfDestructType
    }
}

/// Names phone-only content (`isPhoneOnlyContent`) in its placeholder bubble, the chat-list preview
/// and a reply header.
func phoneOnlyLabel(_ content: MessageContent) -> String {
    switch content {
    case .messagePhoto:     return "Disappearing photo"
    case .messageVideo:     return "Disappearing video"
    case .messageVideoNote: return "Disappearing video message"
    case .messageVoiceNote: return "Disappearing voice message"
    default:                return "Disappearing message"
    }
}

/// Day separator label between messages from different days.
/// `Today` / `Yesterday` for the boundary days, weekday name for the last 7 days,
/// `MMM d` for older or future dates.
///
/// Pure: takes its `today` and `calendar` so tests are deterministic. The default `locale`
/// uses the user's system locale at runtime; tests pin `en_US` for stable strings.
func daySeparatorLabel(
    for date: Foundation.Date,
    today: Foundation.Date,
    calendar: Calendar,
    locale: Locale = .current
) -> String {
    let dayStart = calendar.startOfDay(for: date)
    let todayStart = calendar.startOfDay(for: today)
    let dayDiff = calendar.dateComponents([.day], from: dayStart, to: todayStart).day ?? 0

    if dayDiff == 0 { return "Today" }
    if dayDiff == 1 { return "Yesterday" }

    let formatter = DateFormatter()
    formatter.calendar = calendar
    formatter.locale = locale
    if dayDiff >= 2 && dayDiff <= 6 {
        formatter.dateFormat = "EEEE"   // "Sunday", "Monday", …
    } else {
        formatter.dateFormat = "MMM d"  // "May 5", "Dec 31"
    }
    return formatter.string(from: date)
}
