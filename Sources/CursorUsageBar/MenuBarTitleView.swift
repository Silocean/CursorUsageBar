import AppKit
import SwiftUI

/// Observable state for the menu-bar label. Digit changes use the same
/// `contentTransition(.numericText())` + snappy timing as batman-plan's Crossfade.
@MainActor
final class MenuBarTitleModel: ObservableObject {
    @Published var signedIn = false
    @Published var weeklyPercent: Double = 0
    @Published var creditCents: Int = 0
}

struct MenuBarTitleView: View {
    @ObservedObject var model: MenuBarTitleModel

    /// Matches FinBook `Crossfade.animation`.
    private static let animation = Animation.snappy(duration: 0.28)

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: "chart.bar.fill")
                .font(.system(size: 12, weight: .semibold))
                .imageScale(.medium)

            if model.signedIn {
                Text(UsageFormat.percentValue(model.weeklyPercent))
                    .contentTransition(.numericText())
                Text("·")
                    .opacity(0.7)
                Text(UsageFormat.dollars(cents: model.creditCents))
                    .contentTransition(.numericText())
            } else {
                Text("Usage")
                    .contentTransition(.opacity)
            }
        }
        .font(.system(size: 12, weight: .semibold).monospacedDigit())
        .foregroundStyle(.primary)
        .padding(.horizontal, 2)
        .fixedSize()
        .allowsHitTesting(false)
        .animation(Self.animation, value: model.weeklyPercent)
        .animation(Self.animation, value: model.creditCents)
        .animation(Self.animation, value: model.signedIn)
    }
}
