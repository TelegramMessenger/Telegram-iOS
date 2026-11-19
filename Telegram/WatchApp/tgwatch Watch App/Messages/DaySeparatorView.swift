import SwiftUI

struct DaySeparatorView: View {
    let label: DayLabel

    var body: some View {
        HStack {
            Spacer()
            Text(label.label)
                .font(.caption2.weight(.medium))
                .foregroundStyle(Color.white.opacity(0.85))
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .glassEffect(in: Capsule())
            Spacer()
        }
        .padding(.vertical, 2)
        .accessibilityIdentifier("day.\(label.key)")
    }
}
