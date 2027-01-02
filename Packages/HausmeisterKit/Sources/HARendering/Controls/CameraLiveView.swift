import AVFoundation
import AVKit
import HACore
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// A camera's live picture (`ha-camera-stream`): WebRTC with the lowest delay when the camera
/// offers it, HLS in a native player until WebRTC plays or instead of it, otherwise the MJPEG
/// proxy stream. Runs only while visible and while the app is active; if no stream can be
/// started it falls back to snapshots every 10 s.
struct CameraLiveView: View {
    @Environment(DashboardContext.self) private var context
    @Environment(\.scenePhase) private var scenePhase
    let entityID: String
    var contentMode: ContentMode = .fill
    /// Player controls (more-info); dashboard cards play muted without controls.
    var showsControls = false

    @State private var webRTC = WebRTCPlayer()
    @State private var player: AVPlayer?
    @State private var frame: Image?
    @State private var failed = false
    @State private var twoWayAudio = false

    var body: some View {
        ZStack {
            if webRTC.hasPicture {
                WebRTCVideoView(player: webRTC, contentMode: contentMode)
                if webRTC.isReconnecting { ProgressView().tint(.white) }
            } else if let player {
                if showsControls {
                    VideoPlayer(player: player)
                } else {
                    PlayerLayerView(player: player, contentMode: contentMode)
                }
            } else if let frame {
                frame.resizable().aspectRatio(contentMode: contentMode)
            } else {
                // Something to look at while connecting, and the last resort.
                RemoteImage(path: context.entities.state(entityID)?.attributes["entity_picture"]?.stringValue,
                            refreshInterval: .seconds(10), contentMode: contentMode)
                if !failed { ProgressView() }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        .overlay(alignment: .topLeading) {
            if webRTC.hasPicture || player != nil || frame != nil {
                LiveBadge().padding(8)
            }
        }
        .onChange(of: webRTC.hasPicture) { _, playing in
            // HLS was only there until WebRTC plays.
            if playing { stopHLS() }
        }
        .task(id: StreamKey(entityID: entityID, active: scenePhase == .active)) {
            guard scenePhase == .active else {
                stopHLS()
                return
            }
            await run()
            stopHLS()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Live-Bild von \(context.entities.state(entityID)?.friendlyName ?? entityID)"))
        // After the accessibility element, which hides everything inside it.
        .overlay(alignment: .bottomTrailing) {
            if showsControls, webRTC.hasPicture { WebRTCControls(player: webRTC, twoWayAudio: twoWayAudio).padding(8) }
        }
    }

    private struct StreamKey: Hashable {
        let entityID: String
        let active: Bool
    }

    private func stopHLS() {
        player?.pause()
        player = nil
    }

    private func run() async {
        failed = false
        while !Task.isCancelled {
            let plan = await context.client.cameraStreamPlan(entityID)
            if Task.isCancelled { return }
            twoWayAudio = plan.twoWayAudio
            if plan.webRTC {
                let hls = plan.hls ? Task { await startHLS() } : nil
                let played = await webRTC.run(entityID: entityID, signaling: context.client.connection)
                if Task.isCancelled || played { hls?.cancel() }
                _ = await hls?.value
                if Task.isCancelled { return }
                if played {
                    // The connection was lost: everything from the start.
                    stopHLS()
                    try? await Task.sleep(for: .seconds(2))
                    continue
                }
            } else if plan.hls {
                await startHLS()
            }
            if player != nil {
                // The player handles the stream from here; the task only keeps it alive.
                while !Task.isCancelled { try? await Task.sleep(for: .seconds(3600)) }
                return
            }
            await runMJPEG()
        }
    }

    private func startHLS() async {
        guard let url = await context.client.hlsURL(entityID), !Task.isCancelled, !webRTC.hasPicture,
              // The system's player can't send a client certificate or headers; MJPEG can.
              !HAServerAccessRegistry.shared.isProtected(url) else { return }
        let player = AVPlayer(url: url)
        player.isMuted = true
        player.automaticallyWaitsToMinimizeStalling = false
        player.play()
        self.player = player
    }

    /// Returns when the stream can't be started any more; the camera may offer something else then.
    private func runMJPEG() async {
        var failures = 0
        while !Task.isCancelled {
            var received = false
            if let url = await context.client.mjpegURL(entityID) {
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
            }
            if Task.isCancelled { return }
            failures = received ? 0 : failures + 1
            if failures >= 3 {
                failed = true
                frame = nil
            }
            // A new access token (rotates every 5 minutes) gives a new address to retry with.
            try? await Task.sleep(for: .seconds(failures >= 3 ? 30 : 2))
            if failures >= 3 { return }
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

/// The picture of a WebRTC stream.
#if os(iOS)
private struct WebRTCVideoView: UIViewRepresentable {
    let player: WebRTCPlayer
    let contentMode: ContentMode

    func makeUIView(context: Context) -> UIView {
        player.videoView.clipsToBounds = true
        return player.videoView
    }

    func updateUIView(_ view: UIView, context: Context) {
        player.videoView.videoContentMode = contentMode == .fill ? .scaleAspectFill : .scaleAspectFit
    }

    /// The video's own size must not decide the layout.
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UIView, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions()
    }
}
#else
private struct WebRTCVideoView: View {
    let player: WebRTCPlayer
    let contentMode: ContentMode
    var body: some View { Color.black }
}
#endif

/// Sound and microphone of a WebRTC stream.
private struct WebRTCControls: View {
    let player: WebRTCPlayer
    let twoWayAudio: Bool

    var body: some View {
        VStack(alignment: .trailing, spacing: 8) {
            if let problem = player.microphoneProblem {
                Text(problem)
                    .font(.footnote)
                    .foregroundStyle(.white)
                    .padding(8)
                    .background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .task(id: problem) {
                        try? await Task.sleep(for: .seconds(6))
                        if !Task.isCancelled { player.microphoneProblem = nil }
                    }
            }
            HStack(spacing: 8) {
                if twoWayAudio {
                    Button {
                        Task { await player.toggleMicrophone() }
                    } label: {
                        Group {
                            if player.microphone == .connecting {
                                ProgressView().tint(.white)
                            } else {
                                Image(systemName: player.microphone == .on ? "mic.fill" : "mic.slash.fill")
                                    .foregroundStyle(player.microphone == .on ? .red : .white)
                            }
                        }
                        .frame(width: 44, height: 44)
                    }
                    .glassSurface(in: Circle(), interactive: true)
                    .accessibilityLabel("Sprechen")
                    .accessibilityValue(player.microphone == .on ? Text("Ein") : Text("Aus"))
                }
                if player.hasSound {
                    Button {
                        player.isMuted.toggle()
                    } label: {
                        Image(systemName: player.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                            .frame(width: 44, height: 44)
                    }
                    .glassSurface(in: Circle(), interactive: true)
                    .accessibilityLabel("Ton")
                    .accessibilityValue(player.isMuted ? Text("Aus") : Text("Ein"))
                }
            }
            // Separate buttons, also inside a form's row.
            .buttonStyle(.plain)
            .foregroundStyle(.white)
        }
    }
}

/// Full-screen live picture of a camera, opened from the more-info dialog.
struct CameraFullScreenView: View {
    @Environment(\.dismiss) private var dismiss
    let entityID: String

    var body: some View {
        CameraLiveView(entityID: entityID, contentMode: .fit, showsControls: true)
            .background { Color.black.ignoresSafeArea() }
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
