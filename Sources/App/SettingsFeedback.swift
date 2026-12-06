import SwiftUI

struct SettingsStatus: View {
    let title: LocalizedStringKey
    let isPositive: Bool

    var body: some View {
        Label(title, systemImage: isPositive ? "checkmark.circle.fill" : "xmark.circle.fill")
            .fontWeight(.medium)
            .foregroundStyle(isPositive ? Color.green : Color.red)
    }
}

struct SettingsError: View {
    let message: String

    var body: some View {
        Label {
            Text(message)
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: "exclamationmark.circle.fill")
        }
        .foregroundStyle(.red)
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.red.opacity(0.09), in: RoundedRectangle(cornerRadius: 8))
    }
}
