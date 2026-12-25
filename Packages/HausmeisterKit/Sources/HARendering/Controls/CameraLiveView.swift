import AVFoundation
import AVKit
import HACore
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// A camera's live picture (`ha-camera-stream`): HLS in a native player when the camera
/// offers it, otherwise the MJPEG proxy stream. Runs only while visible and while the app
/// is active; if the stream cannot be started it falls back to snapshots every 10 s.
struct CameraLiveView: View {
    @Environment(DashboardContext.self) private var context
    @Environment(\.scenePhase) private var scenePhase
    let entityID: String
    var contentMode: ContentMode = .fill
    /// Player controls (more-info); dashboard cards play muted without controls.
    var showsControls = false

    @State private var player: AVPlayer?
    @State private var frame: Image?
    @State private var failed = false

    var body: some View {
        ZStack {
            if let player {
                if showsControls {
                    VideoPlayer(player: player)
                } else {
                    PlayerLayerView(player: player, contentMode: contentMode)
                }
            } else if let frame {
                frame.resizable().aspectRatio(contentMode: contentMode)
            } else if failed {
                RemoteImage(path: context.entities.state(entityID)?.attributes["entity_picture"]?.stringValue,
                            refreshInterval: .seconds(10), contentMode: contentMode)
            } else {
                ProgressView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        .overlay(alignment: .topLeading) {
            if player != nil || frame != nil {
                LiveBadge().padding(8)
            }
        }
        .task(id: StreamKey(entityID: entityID, active: scenePhase == .active)) {
            guard scenePhase == .active else {
                stop()
                return
            }
            await run()
            stop()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Live-Bild von \(context.entities.state(entityID)?.friendlyName ?? entityID)"))
    }

    private struct StreamKey: Hashable {
        let entityID: String
        let active: Bool
    }

    private func stop() {
        player?.pause()
        player = nil
    }

    private func run() async {
        failed = false
        var failures = 0
        while !Task.isCancelled {
            switch await context.client.cameraStreamSource(entityID) {
            case .hls(let url):
                let player = AVPlayer(url: url)
                player.isMuted = true
                player.automaticallyWaitsToMinimizeStalling = false
                player.play()
                self.player = player
                // The player handles the stream from here; the task only keeps it alive.
                while !Task.isCancelled { try? await Task.sleep(for: .seconds(3600)) }
                return
            case .mjpeg(let url):
                var received = false
                do {
                    for try await data in MJPEGStream.frames(url: url) {
                        guard let image = await Self.decode(data) else { continue }
                        frame = image
                        received = true
                        failed = false
                    }
                } catch {
                    HALog.entities.debug("MJPEG stream of \(entityID, privacy: .public) ended: \(error.localizedDescription, privacy: .public)")
                }
                failures = received ? 0 : failures + 1
            case nil:
                failures += 1
            }
            if Task.isCancelled { return }
            if failures >= 3 {
                failed = true
                frame = nil
            }
            // A new access token (rotates every 5 minutes) gives a new address to retry with.
            try? await Task.sleep(for: .seconds(failures >= 3 ? 30 : 2))
        }
    }

    /// Decoding off the main actor keeps scrolling smooth at stream frame rates.
    nonisolated private static func decode(_ data: Data) async -> Image? {
        #if canImport(UIKit)
        guard let image = await UIImage(data: data)?.byPreparingForDisplay() else { return nil }
        return Image(uiImage: image)
        #else
        return NSImage(data: data).map(Image.init(nsImage:))
        #endif
    }
}

/// Small "LIVE" marker on a running stream.
private struct LiveBadge: View {
    var body: some View {
        HStack(spacing: 4) {
            Circle().fill(.red).frame(width: 6, height: 6)
            Text("LIVE").font(.caption2.weight(.bold))
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background(.black.opacity(0.45), in: Capsule())
        .accessibilityHidden(true)
    }
}

#if canImport(UIKit)
/// An `AVPlayerLayer` without controls, filling or fitting like the card's image would.
private struct PlayerLayerView: UIViewRepresentable {
    let player: AVPlayer
    let contentMode: ContentMode

    func makeUIView(context: Context) -> PlayerUIView {
        let view = PlayerUIView()
        view.playerLayer.player = player
        return view
    }

    func updateUIView(_ view: PlayerUIView, context: Context) {
        view.playerLayer.player = player
        view.playerLayer.videoGravity = contentMode == .fill ? .resizeAspectFill : .resizeAspect
    }

    final class PlayerUIView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }
}
#else
private struct PlayerLayerView: View {
    let player: AVPlayer
    let contentMode: ContentMode
    var body: some View { VideoPlayer(player: player) }
}
#endif

/// Full-screen live picture of a camera, opened from the more-info dialog.
struct CameraFullScreenView: View {
    @Environment(\.dismiss) private var dismiss
    let entityID: String

    var body: some View {
        CameraLiveView(entityID: entityID, contentMode: .fit, showsControls: true)
            .background(.black)
            .ignoresSafeArea()
            .overlay(alignment: .topTrailing) {
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.body.weight(.semibold))
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.white)
                .glassSurface(in: Circle())
                .padding()
                .accessibilityLabel("Schließen")
            }
            #if os(iOS)
            .statusBarHidden()
            #endif
    }
}
