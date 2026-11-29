import Foundation

enum HostDiscoveryCatalog {
    /// Ordinary public HTML/XML entry points, refreshed on device. These are
    /// discovery pages, not a fixed bundle of images. Hosts without a global
    /// index use a documented, limited set of public gallery bootstraps.
    static func pages(for host: ImageHost) -> [URL] {
        let values: [String]
        switch host {
        case .imgur: values = []
        case .imgbb:
            values = ["https://marie-66.imgbb.com/", "https://kiyae.imgbb.com/"]
        case .freeimage:
            values = ["https://freeimage.host/explore/recent"]
        case .postimages:
            values = ["https://postimg.cc/gallery/07vFSxB", "https://postimg.cc/gallery/FYkmRJg",
                      "https://postimg.cc/gallery/63KnrbN", "https://postimg.cc/gallery/DWXFTVR"]
        case .imgbox, .imagebam:
            values = []
        case .imgpuppy:
            values = ["https://www.imgpuppy.com/random/", "https://www.imgpuppy.com/explore/"]
        case .imagebin:
            values = ["https://imagebin.ca/"]
        case .yourimageshare:
            values = ["https://yourimageshare.com/items-sitemap-index.xml"]
        }
        return values.compactMap(URL.init(string:))
    }

    /// A missing catalog does not prevent ordinary link resolution. These
    /// candidates may miss; the coordinator moves to another enabled host.
    static func randomViewer(for host: ImageHost) -> URL? {
        let alphabet = Array("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")
        func identifier(_ length: Int) -> String { String((0..<length).map { _ in alphabet.randomElement()! }) }
        switch host {
        case .imgbb: return URL(string: "https://ibb.co/" + identifier(7))
        case .postimages: return URL(string: "https://postimg.cc/" + identifier(8))
        case .imgbox: return URL(string: "https://imgbox.com/" + identifier(8))
        case .imagebam:
            let symbols = Array("0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ")
            let code = String((0..<6).map { _ in symbols.randomElement()! })
            return URL(string: "https://www.imagebam.com/view/M" + code)
        default: return nil
        }
    }
}
