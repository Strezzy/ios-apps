import SwiftUI
import UIKit

enum PixliTheme {
    static let cyan = Color(red: 0.02, green: 0.72, blue: 0.96)
    static let blue = Color(red: 0.13, green: 0.38, blue: 0.98)
    static let ink = Color(red: 0.025, green: 0.035, blue: 0.065)
    static let gradient = LinearGradient(colors: [cyan, blue], startPoint: .topLeading, endPoint: .bottomTrailing)
    static func haptic() { UISelectionFeedbackGenerator().selectionChanged() }
}

struct PixliBackground: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        ZStack {
            (scheme == .dark ? PixliTheme.ink : Color(red: 0.966, green: 0.978, blue: 0.99))
            RadialGradient(colors: [PixliTheme.cyan.opacity(scheme == .dark ? 0.11 : 0.09), .clear],
                           center: .topTrailing, startRadius: 0, endRadius: 450)
        }.ignoresSafeArea().accessibilityHidden(true)
    }
}

private struct PixliGlass<S: Shape>: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    let shape: S
    let interactive: Bool
    func body(content: Content) -> some View {
        if reduceTransparency {
            content.background(Color(uiColor: .secondarySystemBackground), in: shape)
        } else if interactive {
            content.glassEffect(.regular.interactive(), in: shape)
        } else {
            content.glassEffect(.regular, in: shape)
        }
    }
}

extension View {
    func pixliGlass<S: Shape>(in shape: S, interactive: Bool = false) -> some View {
        modifier(PixliGlass(shape: shape, interactive: interactive))
    }
}

struct GlassIconButton: View {
    let symbol: String
    let label: String
    var tint: Color? = nil
    var size: CGFloat = 46
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 18, weight: .medium))
                .foregroundStyle(tint ?? .primary).frame(width: size, height: size)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .pixliGlass(in: Circle(), interactive: true)
        .accessibilityLabel(label)
    }
}

struct PixliAvatar: View {
    let name: String
    var size: CGFloat = 52
    var isSelf = false
    var imageData: Data? = nil
    var body: some View {
        ZStack {
            Circle().fill(PixliTheme.gradient.opacity(0.14))
            if let imageData, let image = UIImage(data: imageData) {
                Image(uiImage: image).resizable().scaledToFill()
                    .frame(width: size, height: size).clipShape(Circle())
            } else if isSelf {
                Image("PixliMark").resizable().scaledToFill()
                    .frame(width: size, height: size).clipShape(Circle())
            } else {
                Text(String(name.prefix(1)).uppercased())
                    .font(.system(size: size * 0.38, weight: .semibold, design: .rounded))
                    .foregroundStyle(PixliTheme.cyan)
            }
        }.frame(width: size, height: size).accessibilityHidden(true)
    }
}

struct PixliEmptyState: View {
    let symbol: String
    let title: String
    let detail: String
    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: symbol).font(.system(size: 38, weight: .ultraLight))
                .foregroundStyle(PixliTheme.cyan).frame(width: 80, height: 80)
                .pixliGlass(in: RoundedRectangle(cornerRadius: 27))
            Text(title).font(.title3.weight(.semibold))
            Text(detail).font(.subheadline).foregroundStyle(.secondary)
                .multilineTextAlignment(.center).frame(maxWidth: 270)
        }.frame(maxWidth: .infinity).padding(.horizontal, 26)
    }
}

struct PixliHeader<Trailing: View>: View {
    let title: String
    @ViewBuilder let trailing: Trailing
    var body: some View {
        HStack {
            Text(title).font(.system(size: 29, weight: .bold, design: .rounded)).tracking(-0.8)
            Spacer()
            trailing
        }.padding(.horizontal, 24).padding(.top, 14).padding(.bottom, 18)
    }
}

struct PixliErrorNotice: Identifiable {
    let id = UUID()
    let message: String
}
