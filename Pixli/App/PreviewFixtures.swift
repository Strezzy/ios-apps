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
    }

    static func imageData() -> Data { encodedImageData }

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
