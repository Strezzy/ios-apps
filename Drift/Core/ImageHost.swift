import Foundation

enum ImageHost: String, CaseIterable, Codable, Identifiable, Sendable {
    case imgur, imgbb, freeimage, postimages, imgbox, imagebam, imgpuppy, imagebin, yourimageshare

    var id: String { rawValue }
    var iconAssetName: String { "Source-" + rawValue }

    var displayName: String {
        switch self {
        case .imgur: return "Imgur"
        case .imgbb: return "ImgBB"
        case .freeimage: return "Freeimage.host"
        case .postimages: return "Postimages"
        case .imgbox: return "Imgbox"
        case .imagebam: return "ImageBam"
        case .imgpuppy: return "ImgPuppy"
        case .imagebin: return "ImageBin"
        case .yourimageshare: return "YourImageShare"
        }
    }

    var homeURL: URL {
        URL(string: "https://" + primaryDomain + "/")!
    }

    var primaryDomain: String {
        switch self {
        case .imgur: return "imgur.com"
        case .imgbb: return "imgbb.com"
        case .freeimage: return "freeimage.host"
        case .postimages: return "postimages.org"
        case .imgbox: return "imgbox.com"
        case .imagebam: return "www.imagebam.com"
        case .imgpuppy: return "www.imgpuppy.com"
        case .imagebin: return "imagebin.ca"
        case .yourimageshare: return "yourimageshare.com"
        }
    }

    /// Only these image-host domains may be contacted by a source or a redirect.
    var allowedDomains: Set<String> {
        switch self {
        case .imgur: return ["i.imgur.com", "imgur.com"]
        case .imgbb: return ["ibb.co", "imgbb.com"]
        case .freeimage: return ["freeimage.host", "iili.io"]
        case .postimages: return ["postimg.cc", "postimages.org"]
        case .imgbox: return ["imgbox.com"]
        case .imagebam: return ["imagebam.com"]
        case .imgpuppy: return ["imgpuppy.com"]
        case .imagebin: return ["imagebin.ca", "ibin.co"]
        case .yourimageshare: return ["yourimageshare.com"]
        }
    }

    func allows(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https", let host = url.host?.lowercased(),
              url.user == nil, url.password == nil, url.port == nil else { return false }
        return allowedDomains.contains { host == $0 || host.hasSuffix("." + $0) }
    }

    static func identify(_ url: URL) -> ImageHost? {
        allCases.first { $0.allows(url) }
    }

    func isMediaURL(_ url: URL) -> Bool {
        guard allows(url) else { return false }
        let domain = url.host!.lowercased()
        let path = url.path.lowercased()
        switch self {
        case .imgur: return domain == "i.imgur.com" && Self.hasImageExtension(url)
        case .imgbb: return domain == "i.ibb.co" && Self.hasImageExtension(url)
        case .freeimage: return domain == "iili.io" && Self.hasImageExtension(url)
        case .postimages: return domain == "i.postimg.cc" && Self.hasImageExtension(url)
        case .imgbox: return domain.hasPrefix("images") && Self.hasImageExtension(url)
        case .imagebam: return domain.hasPrefix("images") && Self.hasImageExtension(url)
        case .imgpuppy: return path.range(of: "^/images/[0-9]{4}/[0-9]{2}/[0-9]{2}/", options: .regularExpression) != nil && Self.hasImageExtension(url)
        case .imagebin:
            return domain == "ibin.co" && url.pathComponents.count == 2 &&
                url.lastPathComponent.range(of: "^[a-zA-Z0-9]{5,20}(?:\\.[a-zA-Z0-9]+)?$", options: .regularExpression) != nil
        case .yourimageshare:
            return (domain == "i.yourimageshare.com" || path.hasPrefix("/img/")) && Self.hasImageExtension(url)
        }
    }

    func isViewerURL(_ url: URL) -> Bool {
        guard allows(url), !isMediaURL(url), url.query == nil, url.fragment == nil else { return false }
        let path = url.path
        if self == .imgbb, url.host?.lowercased() != "ibb.co" { return false }
        if self == .postimages, url.host?.lowercased() != "postimg.cc" { return false }
        let pattern: String
        switch self {
        case .imgur: pattern = "^/[a-zA-Z0-9]{5}(?:[a-zA-Z0-9]{2})?$"
        case .imgbb: pattern = "^/[a-zA-Z0-9]{5,8}$"
        case .freeimage: pattern = "^/i/[^/]+$"
        case .postimages: pattern = "^/[a-zA-Z0-9]{8}$"
        case .imgbox: pattern = "^/[a-zA-Z0-9]{8}$"
        case .imagebam: pattern = "^/(?:view/[a-zA-Z0-9]+|image/[a-fA-F0-9]+)$"
        case .imgpuppy: pattern = "^/image/[^/]+$"
        case .imagebin: pattern = "^/v/[a-zA-Z0-9]+$"
        case .yourimageshare: pattern = "^/ib/[a-zA-Z0-9]+$"
        }
        return path.range(of: pattern, options: .regularExpression) != nil
    }

    private static func hasImageExtension(_ url: URL) -> Bool {
        ["jpg", "jpeg", "png", "gif", "webp", "heic", "heif", "avif", "bmp", "tiff"].contains(url.pathExtension.lowercased())
    }
}
