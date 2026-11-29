import Foundation

/// Reads the same original-image links that a host's HTML page presents to a browser.
/// No JavaScript is executed, and no JSON endpoint or image-service API is contacted.
enum HostPageParser {
    struct Links: Sendable {
        var originals: [URL]
        var viewers: [URL]
        var nextPages: [URL]
    }

    static func parse(_ html: String, baseURL: URL, host: ImageHost) -> Links {
        var originals: [(Int, URL)] = []
        var viewers: [URL] = []
        var nextPages: [URL] = []
        let tagPattern = #"<(?:img|a|meta|link|div|input)\b[^>]{0,24000}>"#
        for tag in matches(tagPattern, in: html, limit: 1600) {
            let attributes = attributes(in: tag)
            if let encoded = attributes["data-object"],
               let data = (encoded.removingPercentEncoding ?? encoded).data(using: .utf8),
               let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                let image = object["image"] as? [String: Any]
                if let text = image?["url"] as? String ?? object["url"] as? String,
                   let url = mediaURL(text, baseURL: baseURL, host: host) { originals.append((0, url)) }
                if let text = object["url_viewer"] as? String,
                   let url = resolvedURL(text, baseURL: baseURL), host.isViewerURL(url) { viewers.append(url) }
            }
            let id = attributes["id"]?.lowercased() ?? ""
            let rel = attributes["rel"]?.lowercased() ?? ""
            let lowerTag = tag.prefix(6).lowercased()
            if lowerTag.hasPrefix("<a"), let href = attributes["href"],
               let url = resolvedURL(href, baseURL: baseURL) {
                if host.isViewerURL(url) { viewers.append(url) }
                if host.allows(url), rel.split(separator: " ").contains("next") || attributes["data-pagination"] == "next" { nextPages.append(url) }
                if id == "download" || (attributes.keys.contains("download") || tag.range(of: #"\sdownload(?:\s|=|>)"#, options: .regularExpression) != nil) ||
                    (attributes["class"] ?? "").contains("btn-download"),
                   let url = mediaURL(href, baseURL: baseURL, host: host) { originals.append((0, url)) }
            }
            if lowerTag.hasPrefix("<link"), rel == "image_src", let href = attributes["href"],
               let url = mediaURL(href, baseURL: baseURL, host: host) { originals.append((0, url)) }
            if lowerTag.hasPrefix("<img") {
                if let full = attributes["data-original"] ?? attributes["data-full"],
                   let url = mediaURL(full, baseURL: baseURL, host: host) { originals.append((1, url)) }
                let isMain = attributes["data-load"] == "full" || ["img", "image", "main-image", "mainimage", "itm"].contains(id) || (attributes["class"] ?? "").split(separator: " ").contains("main-image")
                if isMain || host == .imagebam, let src = attributes["src"],
                   let url = mediaURL(src, baseURL: baseURL, host: host) { originals.append((1, url)) }
            }
            // These two hosts explicitly use a different, resized resource for OG.
            if lowerTag.hasPrefix("<meta"), host != .imgbb, host != .postimages,
               ["og:image", "og:image:secure_url"].contains(attributes["property"] ?? ""),
               let content = attributes["content"],
               let url = mediaURL(content, baseURL: baseURL, host: host) { originals.append((3, url)) }
        }
        // ImageBin's public index links viewers; its file endpoint uses that same ID.
        if host == .imagebin {
            for viewer in viewers {
                if let url = URL(string: "https://ibin.co/" + viewer.lastPathComponent) { originals.append((0, url)) }
            }
        }
        return Links(originals: unique(originals.sorted { $0.0 < $1.0 }.map(\.1)),
                     viewers: unique(viewers), nextPages: unique(nextPages))
    }

    static func sitemapLinks(_ xml: String, host: ImageHost) -> Links {
        var originals: [URL] = []
        var viewers: [URL] = []
        var nextPages: [URL] = []
        for tag in matches(#"<(?:image:)?loc\b[^>]*>[^<]{1,3000}</(?:image:)?loc>"#, in: xml, limit: 5000) {
            guard let start = tag.firstIndex(of: ">"), let end = tag.lastIndex(of: "<"), start < end,
                  let url = resolvedURL(String(tag[tag.index(after: start)..<end]), baseURL: host.homeURL),
                  host.allows(url) else { continue }
            if host.isMediaURL(url) { originals.append(url) }
            else if host.isViewerURL(url) { viewers.append(url) }
            else if url.path.lowercased().hasSuffix(".xml") || url.path.lowercased().hasSuffix(".xml.gz") {
                nextPages.append(url)
            }
        }
        return Links(originals: unique(originals), viewers: unique(viewers), nextPages: unique(nextPages))
    }

    static func attributes(in tag: String) -> [String: String] {
        let pattern = #"([a-zA-Z_:][-a-zA-Z0-9_:.]*)\s*=\s*(?:"([^"]*)"|'([^']*)')"#
        guard let expression = try? NSRegularExpression(pattern: pattern) else { return [:] }
        var result: [String: String] = [:]
        let range = NSRange(tag.startIndex..<tag.endIndex, in: tag)
        for match in expression.matches(in: tag, range: range) {
            guard let keyRange = Range(match.range(at: 1), in: tag) else { continue }
            let valueRange = match.range(at: 2).location == NSNotFound ? match.range(at: 3) : match.range(at: 2)
            guard let value = Range(valueRange, in: tag) else { continue }
            result[String(tag[keyRange]).lowercased()] = decodeEntities(String(tag[value]))
        }
        return result
    }

    static func mediaURL(_ text: String, baseURL: URL, host: ImageHost) -> URL? {
        guard let url = resolvedURL(text, baseURL: baseURL), host.isMediaURL(url) else { return nil }
        let name = url.lastPathComponent.lowercased()
        guard !name.contains(".md."), !name.contains(".th."), !name.contains("_thumb"),
              !name.contains("_thumbnail"), !name.contains("_t.") else { return nil }
        var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        components?.fragment = nil
        // The download flag changes disposition, not the original image bytes.
        if host == .postimages, components?.queryItems?.allSatisfy({ $0.name == "dl" }) == true { components?.query = nil }
        return components?.url
    }

    static func resolvedURL(_ text: String, baseURL: URL) -> URL? {
        let decoded = decodeEntities(text).trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\\/", with: "/")
        guard let url = URL(string: decoded, relativeTo: baseURL)?.absoluteURL,
              var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        if components.scheme?.lowercased() == "http" { components.scheme = "https" }
        guard components.scheme?.lowercased() == "https", components.user == nil,
              components.password == nil, components.port == nil else { return nil }
        return components.url
    }

    static func decodeEntities(_ text: String) -> String {
        var result = text
        for (entity, value) in [("&amp;", "&"), ("&quot;", "\""), ("&#39;", "'"), ("&apos;", "'"), ("&lt;", "<"), ("&gt;", ">") ] {
            result = result.replacingOccurrences(of: entity, with: value)
        }
        guard let expression = try? NSRegularExpression(pattern: #"&#(x[0-9a-fA-F]+|[0-9]+);"#) else { return result }
        for match in expression.matches(in: result, range: NSRange(result.startIndex..<result.endIndex, in: result)).reversed() {
            guard let numberRange = Range(match.range(at: 1), in: result),
                  let wholeRange = Range(match.range, in: result) else { continue }
            let text = String(result[numberRange])
            let value = text.hasPrefix("x") ? UInt32(text.dropFirst(), radix: 16) : UInt32(text)
            if let value, let scalar = UnicodeScalar(value) { result.replaceSubrange(wholeRange, with: String(scalar)) }
        }
        return result
    }

    private static func matches(_ pattern: String, in text: String, limit: Int) -> [String] {
        guard let expression = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return [] }
        return expression.matches(in: text, range: NSRange(text.startIndex..<text.endIndex, in: text)).prefix(limit).compactMap {
            Range($0.range, in: text).map { String(text[$0]) }
        }
    }

    private static func unique(_ urls: [URL]) -> [URL] {
        var seen = Set<URL>()
        return urls.filter { seen.insert($0).inserted }
    }
}
