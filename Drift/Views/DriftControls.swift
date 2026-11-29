import SwiftUI

struct DriftControlStyle: ButtonStyle {
    let diameter: CGFloat
    let prominent: Bool
    let reduceTransparency: Bool
    let reduceMotion: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(.white)
            .frame(width: diameter, height: diameter)
            .background {
                if reduceTransparency {
                    Circle().fill(Color(white: prominent ? 0.20 : 0.13))
                        .overlay(Circle().strokeBorder(.white.opacity(0.22), lineWidth: 1))
                }
            }
            .glassEffect(reduceTransparency ? .identity : .regular.interactive(), in: .circle)
            .shadow(color: .black.opacity(0.22), radius: 18, y: 8)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.93 : 1)
            .animation(reduceMotion ? nil : .spring(response: 0.27, dampingFraction: 0.72),
                       value: configuration.isPressed)
            .contentShape(Circle())
    }
}

struct DriftNoticeCard: View {
    let title: String
    let message: String
    let symbol: String
    let isError: Bool
    let reduceTransparency: Bool
    let dismiss: () -> Void
    var openSettings: (() -> Void)? = nil

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(isError ? Color(red: 1, green: 0.73, blue: 0.50) : .white)
                .frame(width: 22, height: 24)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.subheadline.weight(.semibold))
                if !message.isEmpty {
                    Text(message).font(.footnote).foregroundStyle(.white.opacity(0.74))
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let openSettings {
                    Button("Open Settings", action: openSettings)
                        .font(.footnote.weight(.semibold))
                        .buttonStyle(.plain)
                        .padding(.top, 5)
                        .accessibilityIdentifier("drift.openSettings")
                }
            }
            Spacer(minLength: 0)
            Button(action: dismiss) {
                Image(systemName: "xmark").font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.7))
                    .frame(width: 28, height: 28)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Dismiss message")
            .accessibilityIdentifier("drift.dismissNotice")
        }
        .foregroundStyle(.white)
        .padding(16)
        .background {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(reduceTransparency ? Color(white: 0.12) : Color.black.opacity(0.24))
        }
        .glassEffect(reduceTransparency ? .identity : .regular, in: .rect(cornerRadius: 24))
        .frame(maxWidth: 440)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("drift.notice")
    }
}
