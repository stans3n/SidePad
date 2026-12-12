import AppKit
import Testing
@testable import SidePad

@Suite(.serialized) @MainActor
struct FaviconTests {
    private let site = URL(string: "https://user:pw@Atlas.example.org/start?p=1#private")!
    private let svg = Data(#"<svg xmlns="http://www.w3.org/2000/svg" width="32" height="32" viewBox="0 0 32 32"><circle fill="red" cx="16" cy="16" r="15"/></svg>"#.utf8)

    private func png() throws -> Data {
        let rep = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 16, pixelsHigh: 16,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        for x in 0..<16 { for y in 0..<16 { rep.setColor(NSColor(deviceRed: 0, green: 0, blue: 1, alpha: 1), atX: x, y: y) } }
        return try #require(rep.representation(using: .png, properties: [:]))
    }

    private func reply(_ data: Data, _ url: URL, status: Int = 200) -> (Data, URLResponse) {
        (data, HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!)
    }

    @Test func recognizedFilesAndCorruptCache() throws {
        let png = try png()
        var ico = Data([0, 0, 1, 0, 1, 0, 16, 16, 0, 0, 1, 0, 32, 0])
        withUnsafeBytes(of: UInt32(png.count).littleEndian) { ico.append(contentsOf: $0) }
        ico += Data([22, 0, 0, 0]) + png
        for bytes in [png, ico, svg] { #expect(FaviconStore.decode(bytes) != nil, "Image of \(bytes.count) bytes") }
        for bytes in [Data(), Data("<html>Not an icon</html>".utf8), Data(png.prefix(5))] {
            #expect(FaviconStore.decode(bytes) == nil)
        }
    }

    @Test func cacheOnlyPaintRedirectRetryAndRelaunch() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("favicon-atlas.example.org")
        try Data("bad".utf8).write(to: file)
        var requests = [URL]()
        var succeed = false
        let store = FaviconStore(directory: directory) { url in
            requests.append(url)
            if url.path == "/" {
                let html = Data(#"<link rel="icon" href="assets/icon.svg">"#.utf8)
                return reply(html, URL(string: "https://example.org/new/path")!)
            }
            if succeed && url.absoluteString == "https://example.org/new/assets/icon.svg" {
                return reply(svg, url)
            }
            return reply(Data("invalid".utf8), url, status: 404)
        }
        for _ in 0..<5 { store.readCache(for: site) }
        #expect(requests.isEmpty && store.images.isEmpty)
        await store.refresh(site)?.value
        #expect(store.images.isEmpty && requests.count == 3)
        #expect(requests[0].user == nil && requests[0].query == nil && requests[0].fragment == nil)
        succeed = true
        await store.refresh(site)?.value
        let image = try #require(store.images["atlas.example.org"])
        succeed = false
        await store.refresh(site)?.value
        #expect(store.images["atlas.example.org"] === image)
        #expect(try Data(contentsOf: file) == svg)
        let offline = FaviconStore(directory: directory)
        offline.readCache(for: site)
        #expect(offline.images["atlas.example.org"] != nil)
        #expect(offline.refresh(site) == nil)
    }

    @Test func rapidVisitsToOneHostShareTheSameRequest() async throws {
        var requests = [URL]()
        let store = FaviconStore(directory: nil) { url in
            requests.append(url)
            return reply(url.path == "/" ? Data() : svg, url)
        }
        let first = try #require(store.refresh(site))
        let second = try #require(store.refresh(URL(string: "https://atlas.example.org/another")!))
        await first.value
        await second.value
        #expect(requests.map(\.path) == ["/", "/favicon.ico"])
        #expect(store.images.count == 1)
        #expect(store.refresh(site) == nil)
    }

    @Test func staleResponseCannotReplaceNewerIcon() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let png = try png()
        var first: CheckedContinuation<Void, Never>?
        var started = false
        let store = FaviconStore(directory: directory) { url in
            if url.path == "/" { return reply(Data(), url) }
            if !started {
                started = true
                await withCheckedContinuation { first = $0 }
                return reply(svg, url)
            }
            return reply(png, url)
        }
        let slow = store.refresh(site)
        while !started { await Task.yield() }
        await store.refresh(site, force: true)?.value
        first?.resume()
        await slow?.value
        #expect(try Data(contentsOf: directory.appendingPathComponent("favicon-atlas.example.org")) == png)
    }
}
