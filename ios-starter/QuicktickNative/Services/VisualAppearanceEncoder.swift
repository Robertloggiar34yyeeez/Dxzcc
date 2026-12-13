import Foundation
import Vision
import CoreGraphics

/// Built-in on-device visual encoder. Called only by the serial, idle analyzer.
enum VisualAppearanceEncoder {
    static func prefersMobileCLIP(domain: VisualDomain, provider: String) -> Bool {
        VisualTasteTagRouter.model(for: domain, provider: Provider.identify(provider)) == .irl
    }
    private final class Cancellation: @unchecked Sendable {
        let request: VNRequest
        init(_ request: VNRequest) { self.request = request }
    }
    @concurrent static func embedding(_ image: DecodedMediaImage, domain: VisualDomain? = nil,
                                      provider: String = "") async throws -> (vector: [Float], version: String) {
        try Task.checkCancellation()
        if let domain, prefersMobileCLIP(domain: domain, provider: provider), MobileCLIP2RealLifeEncoder.isInstalled() {
            let vector = try await MobileCLIP2RealLifeEncoder.shared.embedding(image)
            return (vector, MobileCLIP2RealLifeEncoder.version)
        }
        if let domain, prefersMobileCLIP(domain: domain, provider: provider), MobileCLIPRealLifeEncoder.isInstalled() {
            // Vision remains the fallback when the optional model is absent.
            let vector = try await MobileCLIPRealLifeEncoder.shared.embedding(image)
            return (vector, MobileCLIPRealLifeEncoder.version)
        }
        let request = VNGenerateImageFeaturePrintRequest()
        request.preferBackgroundProcessing = true
        request.usesCPUOnly = true
        request.revision = VNGenerateImageFeaturePrintRequest.supportedRevisions.contains(2) ? 2 : 1
        let cancellation = Cancellation(request)
        try await withTaskCancellationHandler {
            try VNImageRequestHandler(cgImage: image.image, options: [:]).perform([request])
        } onCancel: { cancellation.request.cancel() }
        try Task.checkCancellation()
        guard let observation = request.results?.first, observation.elementType == .float,
              (1...2048).contains(observation.elementCount), observation.data.count == observation.elementCount * 4 else { throw CocoaError(.coderInvalidValue) }
        let vector: [Float] = observation.data.withUnsafeBytes { bytes in
            (0..<observation.elementCount).map { bytes.loadUnaligned(fromByteOffset: $0 * 4, as: Float.self) }
        }
        guard vector.allSatisfy(\.isFinite) else { throw CocoaError(.coderInvalidValue) }
        let norm = sqrt(vector.reduce(Float(0)) { $0 + $1 * $1 })
        guard norm > 0 else { throw CocoaError(.coderInvalidValue) }
        return (vector.map { $0 / norm }, "vision-featureprint-r\(request.revision)-v2")
    }
    @concurrent static func sceneAttributes(_ image: DecodedMediaImage, contextual: Bool = false,
                                             allowActivity: Bool = true) async -> [String: Double] {
        let request = VNClassifyImageRequest()
        request.preferBackgroundProcessing = true; request.usesCPUOnly = true
        let cancellation = Cancellation(request)
        return await withTaskCancellationHandler {
            guard !Task.isCancelled else { return [:] }
            try? VNImageRequestHandler(cgImage: image.image, options: [:]).perform([request])
            guard !Task.isCancelled else { return [:] }
            if contextual {
                let labels = Dictionary((request.results ?? []).prefix(32).map {
                    ($0.identifier, Double($0.confidence))
                }, uniquingKeysWith: max)
                return IRLContextModel.features(labels: labels,
                    appearance: attributes(image.image), allowActivity: allowActivity)
            }
            let allowed: Set<String> = ["beach", "forest", "outdoor", "indoor", "portrait", "night", "sunset"]
            return Dictionary((request.results ?? []).prefix(12).filter { $0.confidence >= 0.8 && allowed.contains($0.identifier) }
                .map { ("setting:" + $0.identifier, Double($0.confidence) * 0.7) }, uniquingKeysWith: max)
        } onCancel: { cancellation.request.cancel() }
    }
    static func attributes(_ image: CGImage) -> [String: Double] {
        var pixels = [UInt8](repeating: 0, count: 32 * 32 * 4)
        let rendered = pixels.withUnsafeMutableBytes { bytes -> Bool in
            guard let ctx = CGContext(data: bytes.baseAddress, width: 32, height: 32, bitsPerComponent: 8, bytesPerRow: 128,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: 32, height: 32)); return true
        }
        guard rendered else { return [:] }
        var counts: [String: Int] = [:], luminance = 0.0, squared = 0.0, neutral = 0
        for i in stride(from: 0, to: pixels.count, by: 4) {
            let r = Double(pixels[i]) / 255, g = Double(pixels[i+1]) / 255, b = Double(pixels[i+2]) / 255
            let high = max(r, max(g, b)), low = min(r, min(g, b)), delta = high - low
            let l = 0.2126 * r + 0.7152 * g + 0.0722 * b
            luminance += l; squared += l * l
            let color: String
            if delta < 0.12 { neutral += 1; color = l < 0.2 ? "black" : (l > 0.8 ? "white" : "gray") }
            else if r == high { color = b > g * 1.2 ? "pink" : (g > r * 0.65 ? "orange" : "red") }
            else if g == high { color = r > g * 0.75 ? "yellow" : "green" }
            else { color = r > b * 0.65 ? "purple" : "blue" }
            counts[color, default: 0] += 1
        }
        var result: [String: Double] = [:]
        for (color, count) in counts where count > 205 { result["color:" + color] = min(0.85, Double(count) / 1024) }
        if neutral > 850 { result["style:monochrome"] = 0.8 }
        let mean = luminance / 1024, spread = sqrt(max(0, squared / 1024 - mean * mean))
        if mean < 0.25 { result["style:low_key_lighting"] = 0.8 }
        if mean > 0.75 { result["style:high_key_lighting"] = 0.8 }
        if spread > 0.3 { result["style:high_contrast"] = 0.75 }
        result[image.width > image.height ? "style:landscape_composition" : "style:portrait_composition"] = 0.7
        return result
    }
}


/// Contextual visual observations from Apple's on-device image classifier.
/// The catalog prior alone never supplies a scene or activity observation.
/// Activities are general still-frame hints, not a temporal action classifier.
/// No face identity, sensitive personal attributes, or explicit-action labels.
enum IRLContextModel {
    static let version = "irl-context-v1"
    static func eligible(provider: Provider?, domain: VisualDomain, isAudio: Bool) -> Bool {
        !isAudio && domain == .realLife && provider?.defaultsToRealLife == true
    }
    private static let scenes: [String: String] = [
        "indoor": "indoor", "indoors": "indoor", "outdoor": "outdoor", "outdoors": "outdoor",
        "beach": "beach", "forest": "forest", "park": "park", "mountain": "mountain",
        "street": "street", "city": "city", "kitchen": "kitchen", "garden": "garden",
        "office": "office", "studio": "studio", "night": "night", "sunset": "sunset",
        "portrait": "portrait", "living_room": "living_room", "sports_field": "sports_field"
    ]
    private static let activities: [String: String] = [
        "walking": "walking", "running": "running", "jogging": "running",
        "dancing": "dancing", "cycling": "cycling", "bicycling": "cycling",
        "swimming": "swimming", "hiking": "hiking", "cooking": "cooking",
        "reading": "reading", "skateboarding": "skateboarding",
        "playing_musical_instrument": "playing_music"
    ]
    private static let objects: Set<String> = [
        "bicycle", "guitar", "book", "tree", "flower", "boat", "car", "table", "chair"
    ]
    private static let presentation: Set<String> = [
        "style:low_key_lighting", "style:high_key_lighting", "style:high_contrast",
        "style:monochrome"
    ]

    static func features(labels: [String: Double], appearance: [String: Double],
                         allowActivity: Bool) -> [String: Double] {
        var scene: [String: Double] = [:], action: [String: Double] = [:], object: [String: Double] = [:]
        for (raw, confidence) in labels where confidence.isFinite && confidence >= 0.75 && confidence <= 1 {
            let label = raw.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: " ", with: "_").replacingOccurrences(of: "-", with: "_")
            if let value = scenes[label] { scene[value] = max(scene[value] ?? 0, confidence) }
            if allowActivity, confidence >= 0.85, let value = activities[label] {
                action[value] = max(action[value] ?? 0, confidence)
            }
            if objects.contains(label) { object[label] = max(object[label] ?? 0, confidence) }
        }
        func strongest(_ values: [String: Double], limit: Int) -> [(key: String, value: Double)] {
            Array(values.sorted { a, b in a.value == b.value ? a.key < b.key : a.value > b.value }.prefix(limit))
        }
        let selectedScenes = strongest(scene, limit: 3)
        let selectedActions = strongest(action, limit: 2)
        let selectedObjects = strongest(object, limit: 3)
        var result: [String: Double] = [:]
        for s in selectedScenes { result["setting:" + s.key] = s.value * 0.9 }
        for a in selectedActions { result["activity:" + a.key] = a.value * 0.85 }
        for o in selectedObjects { result["object:" + o.key] = o.value * 0.8 }
        // Build combinations within a single frame, not after merging unrelated frames.
        var combinations: [String: Double] = [:]
        for s in selectedScenes.prefix(2) {
            for a in selectedActions {
                combinations["context:scene=" + s.key + "|activity=" + a.key] = min(s.value, a.value) * 0.8
            }
            for (key, value) in appearance where presentation.contains(key) && value.isFinite && value >= 0.7 && value <= 1 {
                combinations["context:scene=" + s.key + "|" + key] = min(s.value, value) * 0.8
            }
        }
        for item in strongest(combinations, limit: 4) { result[item.key] = item.value }
        return result
    }
}
