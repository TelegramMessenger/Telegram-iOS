import SwiftUI

/// The "+" attachment menu. A NavigationStack with one row per attachment type.
/// Each row pushes its screen inside THIS stack (avoids the sheet-from-sheet
/// empty-body race; see CLAUDE.md SwiftUI gotchas). `dismiss` here is the
/// sheet's own dismiss, so each screen's `onComplete` collapses the whole sheet
/// after a successful send.
/// One attachment row: a white outline glyph from the design (template PDF in the
/// asset catalog) and the title.
private struct AttachmentRowLabel: View {
    let title: String
    let image: String

    var body: some View {
        HStack(spacing: 10) {
            Image(image)
                .renderingMode(.template)
                .resizable()
                .scaledToFit()
                .frame(width: 26, height: 26)
                .foregroundStyle(.white)
            Text(title)
                .font(.body)
                .lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.vertical, 4)
    }
}

struct AttachmentSheet: View {
    let stickerPickerStore: StickerPickerStore?
    /// Sends a sticker; returns true on success.
    let onSendSticker: (PickerSticker) async -> Bool
    /// Sends a voice note; returns true on success.
    let onSendVoiceNote: (VoiceRecordingDraft) async -> Bool
    /// Stops the chat's voice/audio playback before recording starts.
    let onPrepareVoice: () -> Void
    /// Sends a location; returns true on success.
    let onSendLocation: (_ latitude: Double, _ longitude: Double) async -> Bool

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if let stickerPickerStore {
                    NavigationLink {
                        StickerPickerView(
                            store: stickerPickerStore,
                            onSend: onSendSticker,
                            onComplete: { dismiss() }
                        )
                    } label: {
                        AttachmentRowLabel(title: "Sticker", image: "AttachSticker")
                    }
                    .accessibilityIdentifier("attachSticker")
                }

                NavigationLink {
                    VoiceRecordView(
                        onSend: onSendVoiceNote,
                        onPrepare: onPrepareVoice,
                        onComplete: { dismiss() }
                    )
                } label: {
                    AttachmentRowLabel(title: "Voice Message", image: "AttachMicrophone")
                }
                .accessibilityIdentifier("attachVoice")

                NavigationLink {
                    LocationSendView(onSend: onSendLocation, onComplete: { dismiss() })
                } label: {
                    AttachmentRowLabel(title: "Location", image: "AttachLocation")
                }
                .accessibilityIdentifier("attachLocation")
            }
            .navigationTitle("Attach")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }
                        .accessibilityLabel("Cancel")
                }
            }
        }
    }
}
