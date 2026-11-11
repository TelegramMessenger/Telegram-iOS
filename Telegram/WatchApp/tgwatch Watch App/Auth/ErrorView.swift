import SwiftUI

struct ErrorView: View {
    @Environment(TDClient.self) private var client
    let message: String

    var body: some View {
        VStack(alignment: .center, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 32))
                .symbolRenderingMode(.palette)
                .foregroundStyle(
                    .white,
                    LinearGradient(
                        colors: [Color(red: 1.0, green: 0.72, blue: 0.30), Color(red: 1.0, green: 0.52, blue: 0.10)],
                        startPoint: .top, endPoint: .bottom
                    )
                )
                .padding(.bottom, 2)
            Text("Something went wrong")
                .font(.headline)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
            if client.useTestDc {
                Text("TEST")
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.yellow.opacity(0.25), in: Capsule())
                    .foregroundStyle(.yellow)
                    .accessibilityIdentifier("dcTestBadge")
            }
            Text(message)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding()
        .accountSwitcherSheet(presentation: .sheet, logoutAffordance: .suppressed)
    }
}
