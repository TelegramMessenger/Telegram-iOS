import SwiftUI

struct UnreadDividerView: View {
    var body: some View {
        HStack(spacing: 0) {
            Rectangle().fill(Color.white.opacity(0.25)).frame(height: 0.5)
            Text("Unread")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.85))
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .glassEffect(in: Capsule())
            Rectangle().fill(Color.white.opacity(0.25)).frame(height: 0.5)
        }
        .padding(.vertical, 4)
        .accessibilityIdentifier("unreadDivider")
    }
}

#if DEBUG
#Preview("Divider isolated") {
    UnreadDividerView().frame(width: 200).padding()
}

#Preview("Divider between bubbles") {
    VStack(spacing: 4) {
        Text("Yesterday").font(.caption2).foregroundStyle(.secondary)
        Text("Hi there!").padding(8).background(Capsule().fill(.gray.opacity(0.2)))
        UnreadDividerView()
        Text("New message").padding(8).background(Capsule().fill(.gray.opacity(0.2)))
    }
    .frame(width: 200)
    .padding()
}
#endif
