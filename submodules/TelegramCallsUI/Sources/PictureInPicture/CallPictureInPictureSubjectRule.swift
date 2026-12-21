import Foundation
import TelegramCore
import AccountContext

/// One group call member as the Picture in Picture window's subject rule sees them.
struct CallPictureInPictureParticipant: Equatable {
    var id: GroupCallParticipantsContext.Participant.Id
    var isSelf: Bool
    /// A camera is published (`videoDescription != nil`); a paused camera counts.
    var hasCamera: Bool
    /// A screen share is published (`presentationDescription != nil`).
    var hasScreenShare: Bool
    var isSpeaking: Bool
}

/// Who the window shows, and which of their videos. A subject whose camera is off is still a subject: the window then
/// shows their photo.
struct CallPictureInPictureSubject: Equatable {
    var id: GroupCallParticipantsContext.Participant.Id
    var isScreenShare: Bool
}

/// Who a group call's Picture in Picture window shows (spec "What the window shows"), in this order:
/// 1. the pinned video, unless it is your own screen share;
/// 2. someone else's screen share;
/// 3. the speaker, camera on or off, switching at most once per `switchHold`;
/// 4. before anyone else has spoken: your own camera when it is on and sending, else the first other with a camera,
///    else the first other.
struct CallPictureInPictureSubjectRule {
    static let switchHold: Double = 2.0

    private(set) var subject: CallPictureInPictureSubject?
    private var lastSwitch: Double = 0.0
    private var someoneElseHasSpoken: Bool = false

    /// Returns the time at which to call `update` again with the same inputs (a switch waiting on the hold), or nil.
    mutating func update(participants: [CallPictureInPictureParticipant], pinned: CallPictureInPictureSubject?, ownCameraIsSending: Bool, timestamp: Double) -> Double? {
        let others = participants.filter { !$0.isSelf }

        // 1. The pin, no hold.
        if let pinned, let participant = participants.first(where: { $0.id == pinned.id }) {
            let hasThatVideo = pinned.isScreenShare ? participant.hasScreenShare : participant.hasCamera
            let isOwnScreenShare = pinned.isScreenShare && participant.isSelf
            if hasThatVideo && !isOwnScreenShare {
                self.switchTo(pinned, timestamp: timestamp)
                return nil
            }
        }

        // 2. Someone else's screen share, no hold; an ongoing one is kept over a newer one.
        if let current = self.subject, current.isScreenShare, others.contains(where: { $0.id == current.id && $0.hasScreenShare }) {
            return nil
        }
        if let sharing = others.first(where: { $0.hasScreenShare }) {
            self.switchTo(CallPictureInPictureSubject(id: sharing.id, isScreenShare: true), timestamp: timestamp)
            return nil
        }

        // 3. The speaker, with the hold.
        if let speaker = others.first(where: { $0.isSpeaking }) {
            self.someoneElseHasSpoken = true
            let candidate = CallPictureInPictureSubject(id: speaker.id, isScreenShare: false)
            if self.subject == candidate {
                return nil
            }
            if !self.isCurrentSubjectValid(participants: participants, ownCameraIsSending: ownCameraIsSending) || timestamp - self.lastSwitch >= CallPictureInPictureSubjectRule.switchHold {
                self.switchTo(candidate, timestamp: timestamp)
                return nil
            }
            return self.lastSwitch + CallPictureInPictureSubjectRule.switchHold
        }
        if self.isCurrentSubjectValid(participants: participants, ownCameraIsSending: ownCameraIsSending) {
            return nil
        }

        // 4. The fallback.
        let fallback: CallPictureInPictureSubject?
        if !self.someoneElseHasSpoken && ownCameraIsSending, let me = participants.first(where: { $0.isSelf && $0.hasCamera }) {
            fallback = CallPictureInPictureSubject(id: me.id, isScreenShare: false)
        } else if let withCamera = others.first(where: { $0.hasCamera }) {
            fallback = CallPictureInPictureSubject(id: withCamera.id, isScreenShare: false)
        } else if let first = others.first {
            fallback = CallPictureInPictureSubject(id: first.id, isScreenShare: false)
        } else {
            fallback = nil
        }
        self.switchTo(fallback, timestamp: timestamp)
        return nil
    }

    /// The window can start when there is any video to show: anyone else's camera or share, your own camera while it
    /// is sending, or your own share.
    static func isWindowAvailable(participants: [CallPictureInPictureParticipant], ownCameraIsSending: Bool) -> Bool {
        return participants.contains(where: { participant in
            if participant.isSelf {
                return (participant.hasCamera && ownCameraIsSending) || participant.hasScreenShare
            } else {
                return participant.hasCamera || participant.hasScreenShare
            }
        })
    }

    private func isCurrentSubjectValid(participants: [CallPictureInPictureParticipant], ownCameraIsSending: Bool) -> Bool {
        guard let subject = self.subject, let participant = participants.first(where: { $0.id == subject.id }) else {
            return false
        }
        if subject.isScreenShare {
            return participant.hasScreenShare && !participant.isSelf
        }
        if participant.isSelf {
            // Your own camera is only a stand-in until someone else speaks.
            return participant.hasCamera && ownCameraIsSending && !self.someoneElseHasSpoken
        }
        return true
    }

    private mutating func switchTo(_ subject: CallPictureInPictureSubject?, timestamp: Double) {
        if self.subject != subject {
            self.subject = subject
            self.lastSwitch = timestamp
        }
    }
}

extension CallPictureInPictureParticipant {
    /// A group call's members as the rule sees them: you by `myPeerId`, a camera or a share by its published
    /// description (a paused one counts), speaking from the members' speaking set.
    static func participants(members: PresentationGroupCallMembers, myPeerId: EnginePeer.Id) -> [CallPictureInPictureParticipant] {
        return members.participants.map { participant in
            let isSpeaking: Bool
            if case let .peer(peerId) = participant.id {
                isSpeaking = members.speakingParticipants.contains(peerId)
            } else {
                isSpeaking = false
            }
            return CallPictureInPictureParticipant(
                id: participant.id,
                isSelf: participant.id == .peer(myPeerId),
                hasCamera: participant.videoDescription != nil,
                hasScreenShare: participant.presentationDescription != nil,
                isSpeaking: isSpeaking
            )
        }
    }
}

extension CallPictureInPictureSubject {
    /// The channel the window asks a group call for while it is open: a camera at up to medium, a screen share at full.
    /// Nil without an ssrc, a peer or that video; the window then shows the photo.
    func videoRequest(participant: GroupCallParticipantsContext.Participant) -> PresentationGroupCallRequestedVideo? {
        if self.isScreenShare {
            return participant.requestedPresentationVideoChannel(minQuality: .thumbnail, maxQuality: .full)
        } else {
            return participant.requestedVideoChannel(minQuality: .thumbnail, maxQuality: .medium)
        }
    }
}
