import SwiftUI
import UIKit

/// Bundled site icons keep attribution available while the next request is in flight.
struct DriftHostLogo: View {
    let host: ImageHost
    var size: CGFloat = 20

    var body: some View {
        Group {
            if let icon = UIImage(named: host.iconAssetName) {
                Image(uiImage: icon)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
            } else {
                Text(monogram)
                    .font(.system(size: size * 0.54, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(white: 0.22), in: RoundedRectangle(cornerRadius: size * 0.23))
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.2, style: .continuous))
        .accessibilityHidden(true)
    }

    private var monogram: String {
        switch host {
        case .imgur: return "i"
        case .imgbb: return "BB"
        case .freeimage: return "F"
        case .postimages: return "P"
        case .imgbox: return "ib"
        case .imagebam: return "B"
        case .imgpuppy: return "ip"
        case .imagebin: return "ib"
        case .yourimageshare: return "Y"
        }
    }
}

struct DriftHostBadge: View {
    let host: ImageHost
    let reduceTransparency: Bool

    var body: some View {
        HStack(spacing: 7) {
            DriftHostLogo(host: host, size: 18)
            Text(host.displayName)
                .font(.caption.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .foregroundStyle(.white.opacity(0.95))
        .padding(.horizontal, 11)
        .padding(.vertical, 8)
        .background {
            Capsule().fill(reduceTransparency ? Color(white: 0.14) : .black.opacity(0.2))
        }
        .glassEffect(reduceTransparency ? .identity : .regular, in: .capsule)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Image source")
        .accessibilityValue(host.displayName)
        .accessibilityIdentifier("drift.sourceBadge")
    }
}
