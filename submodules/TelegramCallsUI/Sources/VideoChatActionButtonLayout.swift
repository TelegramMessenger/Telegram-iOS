import Foundation
import CoreGraphics

// Where the video chat screen's bottom controls go: the microphone and up to four action buttons around it. The
// speaker (audio route) takes the first slot, video the second, message the third, leave the fourth; video and message
// are optional. In a row the buttons are centred on the screen, in a column (`buttonsOnTheSide`, landscape) on the
// screen's middle.
struct VideoChatActionButtonLayout: Equatable {
    var microphone: CGRect
    var first: CGRect
    var second: CGRect
    var third: CGRect
    var fourth: CGRect

    // Speaker, microphone and leave, with video and message when shown. The screen sizes the gaps between buttons by it.
    static func buttonsCount(hasVideoButton: Bool, hasMessageButton: Bool) -> Int {
        var count = 3
        if hasVideoButton {
            count += 1
        }
        if hasMessageButton {
            count += 1
        }
        return count
    }

    static func layout(microphone microphoneButtonFrame: CGRect, availableSize: CGSize, actionButtonDiameter: CGFloat, actionMicrophoneButtonSpacing: CGFloat, landscapeControlsSpacing: CGFloat, buttonsOnTheSide: Bool, hasVideoButton: Bool, hasMessageButton: Bool) -> VideoChatActionButtonLayout {
        var microphoneButtonFrame = microphoneButtonFrame
        let buttonsCount = VideoChatActionButtonLayout.buttonsCount(hasVideoButton: hasVideoButton, hasMessageButton: hasMessageButton)

        let actionButtonSize = CGSize(width: actionButtonDiameter, height: actionButtonDiameter)
        var firstActionButtonFrame = CGRect(origin: CGPoint(x: microphoneButtonFrame.minX - (actionButtonDiameter + actionMicrophoneButtonSpacing) * 2.0, y: microphoneButtonFrame.minY + floor((microphoneButtonFrame.height - actionButtonDiameter) * 0.5)), size: actionButtonSize)
        var secondActionButtonFrame = CGRect(origin: CGPoint(x: firstActionButtonFrame.minX + actionMicrophoneButtonSpacing + actionButtonDiameter, y: microphoneButtonFrame.minY + floor((microphoneButtonFrame.height - actionButtonDiameter) * 0.5)), size: actionButtonSize)
        var fourthActionButtonFrame = CGRect(origin: CGPoint(x: microphoneButtonFrame.maxX + 2.0 * actionMicrophoneButtonSpacing + actionButtonDiameter, y: microphoneButtonFrame.minY + floor((microphoneButtonFrame.height - actionButtonDiameter) * 0.5)), size: actionButtonSize)
        var thirdActionButtonFrame = CGRect(origin: CGPoint(x: microphoneButtonFrame.maxX + actionMicrophoneButtonSpacing, y: microphoneButtonFrame.minY + floor((microphoneButtonFrame.height - actionButtonDiameter) * 0.5)), size: actionButtonSize)

        if buttonsCount == 3 {
            // Speaker and leave only: they take the slots next to the microphone (the default frames above are the
            // five-button ones, two slots away, which on a phone put them past the screen's edges).
            if buttonsOnTheSide {
                firstActionButtonFrame.origin.x = microphoneButtonFrame.minX
                secondActionButtonFrame.origin.x = microphoneButtonFrame.minX
                thirdActionButtonFrame.origin.x = microphoneButtonFrame.minX
                fourthActionButtonFrame.origin.x = microphoneButtonFrame.minX

                firstActionButtonFrame.origin.y = microphoneButtonFrame.minY - landscapeControlsSpacing - actionButtonDiameter
                fourthActionButtonFrame.origin.y = microphoneButtonFrame.maxY + landscapeControlsSpacing
            } else {
                firstActionButtonFrame.origin.x = microphoneButtonFrame.minX - actionMicrophoneButtonSpacing - actionButtonDiameter
                fourthActionButtonFrame.origin.x = microphoneButtonFrame.maxX + actionMicrophoneButtonSpacing
            }
        } else if buttonsCount == 4 {
            if hasMessageButton {
                if buttonsOnTheSide {
                    firstActionButtonFrame.origin.x = microphoneButtonFrame.minX
                    secondActionButtonFrame.origin.x = microphoneButtonFrame.minX
                    thirdActionButtonFrame.origin.x = microphoneButtonFrame.minX
                    fourthActionButtonFrame.origin.x = microphoneButtonFrame.minX

                    microphoneButtonFrame.origin.y = availableSize.height * 0.5 - landscapeControlsSpacing * 0.5 - actionButtonDiameter
                    firstActionButtonFrame.origin.y = microphoneButtonFrame.minY - landscapeControlsSpacing - actionButtonDiameter
                    thirdActionButtonFrame.origin.y = microphoneButtonFrame.maxY + landscapeControlsSpacing
                    fourthActionButtonFrame.origin.y = microphoneButtonFrame.maxY + landscapeControlsSpacing + actionButtonDiameter + landscapeControlsSpacing
                } else {
                    microphoneButtonFrame.origin.x = availableSize.width * 0.5 - actionMicrophoneButtonSpacing * 0.5 - actionButtonDiameter
                    firstActionButtonFrame.origin.x = microphoneButtonFrame.minX - actionMicrophoneButtonSpacing - actionButtonDiameter
                    thirdActionButtonFrame.origin.x = microphoneButtonFrame.maxX + actionMicrophoneButtonSpacing
                    fourthActionButtonFrame.origin.x = microphoneButtonFrame.maxX + actionMicrophoneButtonSpacing + actionButtonDiameter + actionMicrophoneButtonSpacing
                }
            }
            if hasVideoButton {
                if buttonsOnTheSide {
                    firstActionButtonFrame.origin.x = microphoneButtonFrame.minX
                    secondActionButtonFrame.origin.x = microphoneButtonFrame.minX
                    thirdActionButtonFrame.origin.x = microphoneButtonFrame.minX
                    fourthActionButtonFrame.origin.x = microphoneButtonFrame.minX

                    microphoneButtonFrame.origin.y = availableSize.height * 0.5 + landscapeControlsSpacing * 0.5
                    firstActionButtonFrame.origin.y = microphoneButtonFrame.minY - landscapeControlsSpacing - actionButtonDiameter - landscapeControlsSpacing - actionButtonDiameter
                    secondActionButtonFrame.origin.y = microphoneButtonFrame.minY - landscapeControlsSpacing - actionButtonDiameter
                    fourthActionButtonFrame.origin.y = microphoneButtonFrame.maxY + landscapeControlsSpacing
                } else {
                    microphoneButtonFrame.origin.x = availableSize.width * 0.5 + actionMicrophoneButtonSpacing * 0.5
                    firstActionButtonFrame.origin.x = microphoneButtonFrame.minX - actionMicrophoneButtonSpacing * 2.0 - actionButtonDiameter * 2.0
                    secondActionButtonFrame.origin.x = microphoneButtonFrame.minX - actionMicrophoneButtonSpacing - actionButtonDiameter
                    fourthActionButtonFrame.origin.x = microphoneButtonFrame.maxX + actionMicrophoneButtonSpacing
                }
            }
        } else if buttonsOnTheSide {
            firstActionButtonFrame.origin.x = microphoneButtonFrame.minX
            secondActionButtonFrame.origin.x = microphoneButtonFrame.minX
            thirdActionButtonFrame.origin.x = microphoneButtonFrame.minX
            fourthActionButtonFrame.origin.x = microphoneButtonFrame.minX

            secondActionButtonFrame.origin.y = microphoneButtonFrame.minY - landscapeControlsSpacing - actionButtonDiameter
            firstActionButtonFrame.origin.y = secondActionButtonFrame.minY - landscapeControlsSpacing - actionButtonDiameter
            thirdActionButtonFrame.origin.y = microphoneButtonFrame.maxY + landscapeControlsSpacing
            fourthActionButtonFrame.origin.y = thirdActionButtonFrame.maxY + landscapeControlsSpacing
        }

        return VideoChatActionButtonLayout(microphone: microphoneButtonFrame, first: firstActionButtonFrame, second: secondActionButtonFrame, third: thirdActionButtonFrame, fourth: fourthActionButtonFrame)
    }
}
