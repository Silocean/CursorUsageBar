import AppKit
import SwiftUI

/// Shared with the usage panel — matches FinBook `Crossfade`.
enum Crossfade {
    static let duration: TimeInterval = 0.28
    static let animation = Animation.snappy(duration: duration)
}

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
        .animation(Crossfade.animation, value: model.weeklyPercent)
        .animation(Crossfade.animation, value: model.creditCents)
        .animation(Crossfade.animation, value: model.signedIn)
    }
}

// MARK: - Panel numeric labels (same numericText crossfade as the menu bar)

@MainActor
final class CrossfadeLabelModel: ObservableObject {
    @Published var text = ""
    @Published var color: Color = .primary
}

struct CrossfadeLabelView: View {
    @ObservedObject var model: CrossfadeLabelModel
    let size: CGFloat
    let weight: Font.Weight
    let alignment: Alignment

    var body: some View {
        Text(model.text)
            .font(.system(size: size, weight: weight).monospacedDigit())
            .foregroundStyle(model.color)
            .contentTransition(.numericText())
            .animation(Crossfade.animation, value: model.text)
            .frame(maxWidth: .infinity, alignment: alignment)
            .lineLimit(1)
            .minimumScaleFactor(0.75)
    }
}

/// AppKit host for panel amounts / token figures — uses SwiftUI numericText.
@MainActor
final class CrossfadeLabelHost: NSView {
    private let model = CrossfadeLabelModel()
    private let host: NSHostingView<CrossfadeLabelView>

    init(
        text: String,
        size: CGFloat,
        weight: Font.Weight = .semibold,
        alignment: Alignment = .leading
    ) {
        model.text = text
        host = NSHostingView(
            rootView: CrossfadeLabelView(
                model: model,
                size: size,
                weight: weight,
                alignment: alignment
            )
        )
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        host.sizingOptions = [.intrinsicContentSize]
        host.translatesAutoresizingMaskIntoConstraints = false
        addSubview(host)
        NSLayoutConstraint.activate([
            host.leadingAnchor.constraint(equalTo: leadingAnchor),
            host.trailingAnchor.constraint(equalTo: trailingAnchor),
            host.topAnchor.constraint(equalTo: topAnchor),
            host.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func set(text: String, color: NSColor = .labelColor, animated: Bool) {
        let next = Color(nsColor: color)
        let apply = { [self] in
            model.text = text
            model.color = next
        }
        if animated {
            withAnimation(Crossfade.animation, apply)
        } else {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction, apply)
        }
    }
}
