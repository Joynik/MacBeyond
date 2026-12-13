import SwiftUI

struct LanguageBadgeSettings: View {
    let switcher: KeyboardSwitcher
    let save: ((inout KeyboardPreferences) -> Void) -> Void

    @State private var draft: KeyboardPreferences?

    private var settings: KeyboardPreferences { draft ?? switcher.preferences }

    private func control(
        _ title: LocalizedStringKey, value: Int,
        key: WritableKeyPath<KeyboardPreferences, Int?>, range: ClosedRange<Double>, step: Double
    ) -> some View {
        let label =
            key == \.badgeDurationMilliseconds ? Text("\(value) ms") : Text(verbatim: "\(value)%")
        return LabeledContent(title) {
            Slider(
                value: Binding(
                    get: { Double(value) },
                    set: { number in
                        var next = settings
                        next[keyPath: key] = Int(number.rounded())
                        draft = next
                    }), in: range, step: step,
                onEditingChanged: { editing in
                    guard !editing, let draft else { return }
                    save { $0[keyPath: key] = draft[keyPath: key] }
                    self.draft = nil
                    switcher.previewBadge()
                }
            )
            .frame(maxWidth: 180)
            .accessibilityLabel(Text(title))
            .accessibilityValue(label)
            label.monospacedDigit().frame(width: 76, alignment: .trailing)
        }
    }

    private var preview: some View {
        let scale = settings.badgeScale
        let shape = RoundedRectangle(cornerRadius: 14 * scale)
        return HStack {
            Button("Preview Indicator") { switcher.previewBadge() }
            Spacer()
            Text(verbatim: "EN")
                .font(.system(size: 23 * scale, weight: .semibold))
                .foregroundStyle(Color(white: 0.96))
                .shadow(color: .black.opacity(0.65), radius: 2, y: 1)
                .frame(width: (72 * scale).rounded(), height: (52 * scale).rounded())
                .background(Color(white: 0.14, opacity: settings.badgeOpacity), in: shape)
                .overlay(shape.strokeBorder(.white.opacity(0.22)))
                .accessibilityHidden(true)
        }
    }

    var body: some View {
        Toggle(
            "Show MacBeyond Indicator",
            isOn: Binding(
                get: { switcher.preferences.showsBadge },
                set: { enabled in save { $0.showLanguageBadge = enabled } }))
        if switcher.preferences.showsBadge {
            control(
                "Background Transparency", value: settings.transparencyPercent,
                key: \.badgeTransparency, range: 0...80, step: 1)
            control(
                "Indicator Size", value: settings.sizePercent,
                key: \.badgeSizePercent, range: 50...200, step: 5)
            control(
                "Display Duration", value: settings.displayMilliseconds,
                key: \.badgeDurationMilliseconds, range: 250...3000, step: 50)
            preview
        }
    }
}
