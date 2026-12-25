import SwiftUI
import AVFoundation
import UIKit
import os

/// Exact presentation geometry, including rotated/portrait clips.
enum VideoCardGeometry {
    // Home's overlaid dock and navigation bar reduce the usable landscape
    // height. Fit the player and its hit targets inside the same rectangle.
    static func homeViewport(_ viewport: CGSize) -> CGSize {
        let short = viewport.height < 500
        return CGSize(width: max(1, viewport.width),
                      height: max(1, short ? min(viewport.height * 0.66, viewport.height - 86)
                                     : viewport.height - 84))
    }

    static func fit(_ size: CGSize, inside available: CGSize) -> CGSize? {
        guard size.width.isFinite, size.height.isFinite, available.width.isFinite, available.height.isFinite,
              size.width > 0, size.height > 0, available.width > 0, available.height > 0 else { return nil }
        let scale = min(available.width / size.width, available.height / size.height)
        return CGSize(width: size.width * scale, height: size.height * scale)
    }
}

struct NativePlayerSurface: UIViewRepresentable {
    let player: AVPlayer
    let fill: Bool
    @Binding var ready: Bool
    var accessibilityID = "video-frame"
    func makeUIView(context: Context) -> PlayerLayerView { let view = PlayerLayerView(); view.isAccessibilityElement = true; view.accessibilityIdentifier = accessibilityID; return view }
    func updateUIView(_ view: PlayerLayerView, context: Context) {
        context.coordinator.ready = $ready
        view.accessibilityValue = view.layerPlayer.isReadyForDisplay ? "Ready" : "Loading"
        view.layerPlayer.videoGravity = fill ? .resizeAspectFill : .resizeAspect
        if view.layerPlayer.player !== player {
            context.coordinator.observation = nil
            context.coordinator.generation = UUID()
            context.coordinator.started = Date(); context.coordinator.reported = false
            let generation = context.coordinator.generation
            view.layerPlayer.player = player
            let coordinator = context.coordinator
            coordinator.observation = view.layerPlayer.observe(\.isReadyForDisplay, options: [.initial, .new]) { layer, _ in
                let isReady = layer.isReadyForDisplay
                Task { @MainActor in
                    guard coordinator.generation == generation else { return }
                    coordinator.ready.wrappedValue = isReady
                    if isReady, !coordinator.reported {
                        coordinator.reported = true
                        #if DEBUG
                        let ms = Date().timeIntervalSince(coordinator.started) * 1000
                        Logger(subsystem:"QuickTick",category:"MediaPerformance").debug("layer_first_frame_ms=\(ms,privacy:.public)")
                        #endif
                    }
                }
            }
        }
    }
    static func dismantleUIView(_ view: PlayerLayerView, coordinator: Coordinator) {
        coordinator.generation = UUID(); coordinator.observation = nil; view.layerPlayer.player = nil
    }
    func makeCoordinator() -> Coordinator { Coordinator(ready: $ready) }
    @MainActor final class Coordinator {
        var started = Date()
        var reported = false
        var generation = UUID()
        var ready: Binding<Bool>
        var observation: NSKeyValueObservation?
        init(ready: Binding<Bool>) { self.ready = ready }
    }
}

final class PlayerLayerView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var layerPlayer: AVPlayerLayer { layer as! AVPlayerLayer }
}
