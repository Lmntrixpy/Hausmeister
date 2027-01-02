import HACore
import SwiftUI
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

/// Loads an image from a Home Assistant path (`/api/camera_proxy/…?token=…`, `/local/…`) or
/// an absolute URL. With `refreshInterval` the image is reloaded periodically (camera
/// snapshots); the previous image stays visible while loading to avoid flicker.
struct RemoteImage: View {
    @Environment(DashboardContext.self) private var context
    let path: String?
    var refreshInterval: Duration?
    var contentMode: ContentMode = .fill
    var alignment: Alignment = .center

    @State private var image: Image?
    @State private var failed = false

    var body: some View {
        ZStack {
            if let image {
                image.resizable().aspectRatio(contentMode: contentMode)
            } else if failed || path == nil {
                Image(systemName: "photo").font(.largeTitle).foregroundStyle(.tertiary)
            } else {
                ProgressView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: alignment)
        .clipped()
        .task(id: path) {
            guard let path else { return }
            repeat {
                await load(path)
                guard let refreshInterval else { return }
                try? await Task.sleep(for: refreshInterval)
            } while !Task.isCancelled
        }
    }

    private func load(_ path: String) async {
        guard let url = await context.client.absoluteURL(path) else { failed = true; return }
        var request = URLRequest(url: url)
        request.cachePolicy = refreshInterval == nil ? .returnCacheDataElseLoad : .reloadIgnoringLocalCacheData
        do {
            let registry = HAServerAccessRegistry.shared
            // Not only HTTP: pictures may also be `data:` URLs.
            let (data, response): (Data, URLResponse) = url.isDemoServer
                ? try await URLSessionHTTPTransport().send(request)
                : try await registry.session.data(for: registry.prepare(request))
            guard (response as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) ?? true,
                  let decoded = Self.decode(data) else { failed = image == nil; return }
            image = decoded
            failed = false
        } catch {
            failed = image == nil
        }
    }

    static func decode(_ data: Data) -> Image? {
        #if canImport(UIKit)
        UIImage(data: data).map(Image.init(uiImage:))
        #else
        NSImage(data: data).map(Image.init(nsImage:))
        #endif
    }
}
