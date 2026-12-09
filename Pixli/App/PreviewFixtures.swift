#if DEBUG && targetEnvironment(simulator)
import SwiftUI
import UIKit

enum PreviewFixtures {
    @MainActor static func prepare(_ store: PixelStore) throws {
        try store.updateDisplayName("You")
        let data = imageData()
        _ = try store.saveForSelf(data: data, kind: .photo, filename: "Test-Pixel.png", lifetime: .untilClosed)
        _ = try store.saveForSelf(data: data, kind: .photo, filename: "Test-Keep.png", lifetime: .permanent)
        for index in 1...3 {
            _ = try store.saveForSelf(data: data, kind: .photo, filename: "Test-Story-\(index).png",
                                     lifetime: .permanent, isStory: true)
        }
        try prepareInbox(store, photoData: data)
    }

    static func imageData() -> Data { encodedImageData }

    @MainActor private static func prepareInbox(_ store: PixelStore, photoData: Data) throws {
        let now = Date()
        let maya = try friend(named: "Maya", seed: 11)
        let theo = try friend(named: "Theo", seed: 21)
        let jules = try friend(named: "Jules", seed: 31)
        for card in [maya, theo, jules] { try store.addFriend(card) }

        // A newer photo makes Maya blue while her earlier unread text remains.
        let mayaText = PixelPayload(id: UUID(uuidString: "00000000-0000-4000-8000-000000000101")!,
            createdAt: now.addingTimeInterval(-90), lifetime: .untilClosed, kind: .text,
            data: Data("A little sunshine for your day".utf8), filename: "Maya-Text.txt",
            senderProfile: PeerProfile(displayName: maya.displayName, avatarJPEG: try avatar(style: 0),
                                       updatedAt: now.addingTimeInterval(-300)))
        try store.ingest(mayaText, from: maya)
        try store.ingest(PixelPayload(id: UUID(uuidString: "00000000-0000-4000-8000-000000000102")!,
            createdAt: now.addingTimeInterval(-30), lifetime: .untilClosed, kind: .photo,
            data: photoData, filename: "Maya-Photo.png"), from: maya)

        try store.ingest(PixelPayload(id: UUID(uuidString: "00000000-0000-4000-8000-000000000201")!,
            createdAt: now.addingTimeInterval(-120), lifetime: .untilClosed, kind: .text,
            data: Data("Coffee after work?".utf8), filename: "Theo-Text.txt",
            senderProfile: PeerProfile(displayName: theo.displayName, avatarJPEG: try avatar(style: 1),
                                       updatedAt: now.addingTimeInterval(-300))), from: theo)

        let readText = PixelPayload(id: UUID(uuidString: "00000000-0000-4000-8000-000000000301")!,
            createdAt: now.addingTimeInterval(-180), lifetime: .permanent, kind: .text,
            data: Data("See you tomorrow".utf8), filename: "Jules-Text.txt",
            senderProfile: PeerProfile(displayName: jules.displayName, avatarJPEG: try avatar(style: 2),
                                       updatedAt: now.addingTimeInterval(-300)))
        try store.ingest(readText, from: jules)
        _ = try store.beginViewing(readText.id)
        try store.finishViewing(readText.id)
    }

    private static func friend(named name: String, seed: UInt8) throws -> PeerCard {
        // Fixed simulator-only identities keep thread identifiers reproducible.
        let secrets = IdentityVault.Secrets(agreement: Data(repeating: seed, count: 32),
                                           signing: Data(repeating: seed + 1, count: 32))
        return try PixelCrypto(secrets: secrets).card(displayName: name)
    }

    private static func avatar(style: Int) throws -> Data {
        let backgrounds: [UIColor] = [UIColor(red: 0.63, green: 0.77, blue: 0.66, alpha: 1),
                                      UIColor(red: 0.68, green: 0.80, blue: 0.87, alpha: 1),
                                      UIColor(red: 0.77, green: 0.71, blue: 0.86, alpha: 1)]
        let skin: [UIColor] = [UIColor(red: 0.72, green: 0.45, blue: 0.29, alpha: 1),
                               UIColor(red: 0.95, green: 0.73, blue: 0.56, alpha: 1),
                               UIColor(red: 0.85, green: 0.59, blue: 0.42, alpha: 1)]
        let hair: [UIColor] = [UIColor(red: 0.18, green: 0.13, blue: 0.12, alpha: 1),
                               UIColor(red: 0.38, green: 0.23, blue: 0.15, alpha: 1),
                               UIColor(red: 0.16, green: 0.15, blue: 0.20, alpha: 1)]
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let portrait = UIGraphicsImageRenderer(size: CGSize(width: 72, height: 72), format: format).image { context in
            let cg = context.cgContext
            cg.setFillColor(backgrounds[style].cgColor)
            cg.fill(CGRect(x: 0, y: 0, width: 72, height: 72))
            cg.setFillColor(hair[style].cgColor)
            cg.fillEllipse(in: CGRect(x: 15, y: 9, width: 42, height: style == 0 ? 58 : 44))
            cg.setFillColor(UIColor.white.withAlphaComponent(0.86).cgColor)
            cg.fillEllipse(in: CGRect(x: 7, y: 53, width: 58, height: 46))
            cg.setFillColor(skin[style].cgColor)
            cg.fill(CGRect(x: 29, y: 43, width: 14, height: 15))
            cg.fillEllipse(in: CGRect(x: 21, y: 18, width: 30, height: 34))
            cg.setFillColor(hair[style].cgColor)
            cg.fillEllipse(in: CGRect(x: 20, y: 11, width: 33, height: 17))
            cg.setFillColor(UIColor.black.withAlphaComponent(0.68).cgColor)
            cg.fillEllipse(in: CGRect(x: 28, y: 32, width: 2, height: 2))
            cg.fillEllipse(in: CGRect(x: 42, y: 32, width: 2, height: 2))
            cg.setStrokeColor(UIColor.black.withAlphaComponent(0.36).cgColor)
            cg.setLineWidth(1)
            cg.move(to: CGPoint(x: 32, y: 43))
            cg.addQuadCurve(to: CGPoint(x: 40, y: 43), control: CGPoint(x: 36, y: 46))
            cg.strokePath()
        }
        for quality in [CGFloat(0.65), 0.45, 0.25] {
            if let data = portrait.jpegData(compressionQuality: quality), data.count <= ProfileAvatar.maximumBytes {
                try ProfileAvatar.validate(data)
                return data
            }
        }
        throw PixliError.invalidAvatar
    }

    // Preparation warms both caches so camera updates never redraw or encode
    // the fixture while the shutter is tracking a touch.
    static let image: UIImage = {
        let size = CGSize(width: 700, height: 1000)
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { context in
            let cg = context.cgContext
            let colors = [UIColor(red: 0.02, green: 0.09, blue: 0.19, alpha: 1).cgColor,
                          UIColor(red: 0.02, green: 0.62, blue: 0.78, alpha: 1).cgColor] as CFArray
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
                cg.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 700, y: 1000), options: [])
            }
            cg.setFillColor(UIColor.white.withAlphaComponent(0.14).cgColor)
            cg.fillEllipse(in: CGRect(x: 100, y: 200, width: 500, height: 500))
            cg.setStrokeColor(UIColor.white.withAlphaComponent(0.45).cgColor)
            cg.setLineWidth(2); cg.strokeEllipse(in: CGRect(x: 125, y: 225, width: 450, height: 450))
            let text = "A test Pixel"
            let attributes: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 45, weight: .semibold), .foregroundColor: UIColor.white]
            let width = (text as NSString).size(withAttributes: attributes).width
            (text as NSString).draw(at: CGPoint(x: (700 - width) / 2, y: 425), withAttributes: attributes)
            let sub = "Only in automated interface tests"
            let subAttributes: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 19), .foregroundColor: UIColor.white.withAlphaComponent(0.65)]
            let subWidth = (sub as NSString).size(withAttributes: subAttributes).width
            (sub as NSString).draw(at: CGPoint(x: (700 - subWidth) / 2, y: 495), withAttributes: subAttributes)
        }
    }()

    private static let encodedImageData: Data = image.pngData()!
}
#endif
