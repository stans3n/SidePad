import AppKit
import SwiftUI

@MainActor
final class FaviconStore: ObservableObject {
    typealias Fetch = (URL) async throws -> (Data, URLResponse)
    @Published private(set) var images: [String: NSImage] = [:]
    private var contrast = [String: IconContrast]()
    private let directory: URL?
    private let fetch: Fetch?
    private var refreshedAt: [String: Date] = [:]
    private var requests: [String: Task<Void, Never>] = [:]

    static func forApplication(isolated: Bool) -> FaviconStore {
        guard !isolated, Bundle.main.object(forInfoDictionaryKey: "SidePadDemo") as? Bool != true else {
            return FaviconStore(directory: nil)
        }
        let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        let session = URLSession(configuration: .ephemeral)
        return FaviconStore(directory: root?.appendingPathComponent("SidePad/Favicons")) { url in
            try await download(url, using: session)
        }
    }

    private nonisolated static func download(_ url: URL, using session: URLSession) async throws -> (Data, URLResponse) {
        let (bytes, response) = try await session.bytes(for: URLRequest(url: url, timeoutInterval: 8))
        guard response.expectedContentLength <= 1_000_000 else { throw URLError(.dataLengthExceedsMaximum) }
        var data = Data()
        for try await byte in bytes {
            guard data.count < 1_000_000 else { throw URLError(.dataLengthExceedsMaximum) }
            data.append(byte)
        }
        return (data, response)
    }

    init(directory: URL?, fetch: Fetch? = nil) {
        self.directory = directory
        self.fetch = fetch
    }

    private func cacheURL(_ host: String) -> URL? {
        // Keep the Phase II host-based files, including IPv6 names.
        guard !host.contains("/"), !host.isEmpty else { return nil }
        return directory?.appendingPathComponent("favicon-" + host.replacingOccurrences(of: ":", with: "_"))
    }

    static func decode(_ data: Data) -> NSImage? {
        guard !data.isEmpty, data.count <= 1_000_000, let image = NSImage(data: data),
              image.isValid, image.size.width > 0, image.size.height > 0,
              max(image.size.width, image.size.height) <= 8192 else { return nil }
        // Rasterize SVG and multi-representation ICO once. Reject empty/undecodable images.
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 48, pixelsHigh: 48,
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let graphics = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
        let scale = 48 / max(image.size.width, image.size.height)
        let size = NSSize(width: image.size.width * scale, height: image.size.height * scale)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = graphics
        graphics.imageInterpolation = .high
        image.draw(in: NSRect(x: (48 - size.width) / 2, y: (48 - size.height) / 2,
                              width: size.width, height: size.height))
        NSGraphicsContext.restoreGraphicsState()
        guard let bytes = rep.bitmapData, (0..<48).contains(where: { y in
            (0..<48).contains { x in bytes[y * rep.bytesPerRow + x * 4 + 3] != 0 }
        }) else { return nil }
        let result = NSImage(size: NSSize(width: 48, height: 48))
        result.addRepresentation(rep)
        return result
    }

    /// Sample the already-rasterized premultiplied bitmap once per image.
    /// An opaque, legible brand mark needs no additional tile.
    struct IconContrast {
        let sparse: Bool
        let brightness: Double
        init(_ image: NSImage) {
            guard let rep = image.representations.first as? NSBitmapImageRep,
                  rep.bitsPerPixel == 32, let bytes = rep.bitmapData else {
                sparse = false
                brightness = 0.5
                return
            }
            var alpha = 0.0, luma = 0.0
            for y in stride(from: 0, to: rep.pixelsHigh, by: 3) {
                for x in stride(from: 0, to: rep.pixelsWide, by: 3) {
                    let i = y * rep.bytesPerRow + x * 4
                    luma += Double(bytes[i]) * 0.21 + Double(bytes[i+1]) * 0.72 + Double(bytes[i+2]) * 0.07
                    alpha += Double(bytes[i+3])
                }
            }
            sparse = alpha < Double((rep.pixelsHigh + 2) / 3 * ((rep.pixelsWide + 2) / 3)) * 255 * 0.62
            brightness = luma / max(1, alpha)
        }
    }
    func backing(for host: String, scheme: ColorScheme) -> Color {
        guard let value = contrast[host] else { return .clear }
        if scheme == .dark && value.brightness < 0.27 { return Color(white: 0.86) }
        if scheme == .light && value.brightness > 0.85 { return Color(white: 0.32) }
        return value.sparse ? PadStyle.hover : .clear
    }

    private func publish(_ image: NSImage, for host: String) {
        contrast[host] = IconContrast(image)
        images[host] = image
    }

    /// The only operation performed by the rail, previews and popovers.
    func readCache(for url: URL) {
        guard let host = url.host?.lowercased(), images[host] == nil, let file = cacheURL(host),
              let data = try? Data(contentsOf: file, options: .mappedIfSafe),
              let image = Self.decode(data) else { return }
        publish(image, for: host)
    }

    /// Called only from WebContent's deliberate navigation commands. Responses
    /// are keyed to the configured host, never to whichever item is now selected.
    @discardableResult
    func refresh(_ url: URL, force: Bool = false) -> Task<Void, Never>? {
        guard let fetch, Bundle.main.object(forInfoDictionaryKey: "SidePadDemo") as? Bool != true,
              let host = url.host?.lowercased(), ["http", "https"].contains(url.scheme?.lowercased()),
              var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        if !force {
            if let pending = requests[host] { return pending }
            if let date = refreshedAt[host], Date().timeIntervalSince(date) < 300 { return nil }
        }
        parts.user = nil
        parts.password = nil
        parts.path = "/"
        parts.query = nil
        parts.fragment = nil
        guard let origin = parts.url else { return nil }
        readCache(for: url)
        requests[host]?.cancel()
        let task = Task { [weak self] in
            defer { if !Task.isCancelled { self?.requests[host] = nil } }
            func get(_ url: URL) async -> (Data, URL)? {
                guard !Task.isCancelled, url.user == nil, url.password == nil,
                      let (data, response) = try? await fetch(url), !Task.isCancelled,
                      (response as? HTTPURLResponse)?.statusCode == 200, let final = response.url,
                      ["http", "https"].contains(final.scheme?.lowercased()) else { return nil }
                return (data, final)
            }
            var candidates = [URL]()
            if let (data, final) = await get(origin),
               let html = String(data: data.prefix(512_000), encoding: .utf8) {
                candidates = Array(Self.iconURLs(in: html, base: final).prefix(7))
            }
            candidates.append(origin.appendingPathComponent("favicon.ico"))
            var seen = Set<URL>()
            for candidate in candidates where seen.insert(candidate).inserted {
                guard let (data, _) = await get(candidate), let image = Self.decode(data),
                      !Task.isCancelled, let self else { continue }
                refreshedAt[host] = Date()
                publish(image, for: host)
                if let file = cacheURL(host) {
                    try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(),
                                                              withIntermediateDirectories: true)
                    try? data.write(to: file, options: .atomic)
                }
                return
            }
        }
        requests[host] = task
        return task
    }

    static func iconURLs(in html: String, base: URL) -> [URL] {
        guard let tags = try? NSRegularExpression(pattern: #"<link\b[^>]*>"#, options: .caseInsensitive),
              let attributes = try? NSRegularExpression(pattern: #"([\w-]+)\s*=\s*(["'])(.*?)\2"#,
                                                        options: .caseInsensitive) else { return [] }
        let source = html as NSString
        return tags.matches(in: html, range: NSRange(location: 0, length: source.length)).compactMap { match in
            let tag = source.substring(with: match.range)
            let nsTag = tag as NSString
            var values: [String: String] = [:]
            for attribute in attributes.matches(in: tag, range: NSRange(location: 0, length: nsTag.length)) {
                values[nsTag.substring(with: attribute.range(at: 1)).lowercased()] =
                    nsTag.substring(with: attribute.range(at: 3))
            }
            guard values["rel"]?.lowercased().contains("icon") == true,
                  let href = values["href"]?.replacingOccurrences(of: "&amp;", with: "&"),
                  let icon = URL(string: href, relativeTo: base)?.absoluteURL,
                  ["http", "https"].contains(icon.scheme?.lowercased() ?? "") else { return nil }
            return icon
        }
    }
}

struct FaviconView: View {
    let item: WebItem
    @EnvironmentObject private var favicons: FaviconStore
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        Group {
            if let host = item.url.host?.lowercased(), let image = favicons.images[host] {
                Image(nsImage: image).resizable().interpolation(.high).scaledToFit().padding(1)
                    .background(favicons.backing(for: host, scheme: scheme), in: RoundedRectangle(cornerRadius: 4))
            } else {
                Text(verbatim: String(item.name.prefix(1)).uppercased())
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(PadStyle.press, in: RoundedRectangle(cornerRadius: 5))
            }
        }
        .frame(width: RailMetrics.iconSize, height: RailMetrics.iconSize)
        .task(id: item.url) { favicons.readCache(for: item.url) }
        .accessibilityHidden(true)
    }
}
