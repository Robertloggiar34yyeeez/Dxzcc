import Foundation
import CoreGraphics
import CoreML
import ImageIO
import UniformTypeIdentifiers
import ZIPFoundation
import StableDiffusion
import Mirage
import Darwin
import CryptoKit

/// Core ML can save model swap time by keeping its resources resident, but
/// that costs a substantial amount of memory. Opt into the faster route only
/// when both installed and currently available RAM have room for it.
enum StudioCoreMLPerformance {
    static func useFastPath(physicalBytes: UInt64, availableBytes: UInt64) -> Bool {
        physicalBytes >= 8 * 1_024 * 1_024 * 1_024 &&
            availableBytes >= 4 * 1_024 * 1_024 * 1_024
    }
}

enum StudioError: LocalizedError {
    case unsupportedModel, invalidArchive, invalidResponse, unavailableModel, noImage, imageFiltered, invalidFile, downloadBusy, renderBusy
    case insufficientMemory(required: Int64, available: Int64)
    case optimizedRenderFailed(String)
    var errorDescription: String? {
        switch self {
        case .unsupportedModel: "The archive does not contain a compiled Core ML Stable Diffusion pipeline. CivitAI .safetensors checkpoints and LoRAs need conversion before they can run here."
        case .invalidArchive: "The model archive is invalid or contains unsafe paths."
        case .invalidResponse: "The model service did not return a valid download."
        case .unavailableModel: "Download the on-device starter model or import a compatible Core ML model first."
        case .noImage: "The diffusion pipeline did not return an image."
        case .imageFiltered: "Core ML finished rendering but the safety check withheld its image. Change the prompt or review the filter option in Advanced render settings. The 4× upscaler never started."
        case .invalidFile: "This download is not a supported model or LoRA file."
        case .downloadBusy: "Another model download is already running. Pause, finish or stop it first."
        case .renderBusy: "Another on-device image render is still running. Wait for it to finish before creating the next image."
        case .insufficientMemory(let needed, let available):
            "Anima needs about \(ByteCountFormatter.string(fromByteCount: needed, countStyle: .memory)) free memory; only \(ByteCountFormatter.string(fromByteCount: available, countStyle: .memory)) is available. Close other apps or use a lighter device model."
        case .optimizedRenderFailed(let reason):
            "Draw Things failed: \(reason). Mirage was not started automatically, to avoid another heavy render. You can retry or switch off Draw Things to use Mirage."
        }
    }
}

/// Conservative jetsam headroom around Mirage's compressed model weights.
/// Mirrors its maintainer's recommendation to reserve at least 1 GB for
/// activations and accounts for the separate Qwen encoder / VAE downloads.
enum StudioAnimaMemoryBudget {
    static let requiredAfterLoad: Int64 = 900_000_000

    static func requiredBeforeLoad(diffusionBytes: Int64, auxiliaryBytes: Int64, upscale: Bool) -> Int64 {
        max(0, diffusionBytes) + max(0, auxiliaryBytes) + 1_100_000_000
            + (upscale ? 300_000_000 : 0)
    }

    // File size plus a small allocation margin is an early floor, not the
    // predicted generation peak. Measure real headroom after loading.
    static func minimumBeforeLoad(diffusionBytes: Int64, auxiliaryBytes: Int64) -> Int64 {
        max(0, diffusionBytes) + max(0, auxiliaryBytes) + 250_000_000
    }

    static func check(available: Int64, required: Int64) throws {
        guard available == 0 || available >= required else {
            throw StudioError.insufficientMemory(required: required, available: available)
        }
    }
}

enum StudioAspectRatio: String, CaseIterable, Identifiable, Sendable {
    case square, portrait, landscape, story, tall
    var id: String { rawValue }
    var label: String {
        switch self {
        case .square: "1:1"
        case .portrait: "3:4"
        case .landscape: "4:3"
        case .story: "9:16"
        case .tall: "1:2"
        }
    }
    var dimensions: (Int, Int) {
        switch self {
        case .square: (1, 1)
        case .portrait: (3, 4)
        case .landscape: (4, 3)
        case .story: (9, 16)
        case .tall: (1, 2)
        }
    }

    func nativePixelDimensions(longestEdge: Int) -> (width: Int, height: Int) {
        let edge = max(512, min(1024, longestEdge))
        let (widthUnits, heightUnits) = dimensions
        let divisor = max(widthUnits, heightUnits)
        // Draw Things' Metal pipeline requires *both* dimensions to be a
        // multiple of 64. Rounding to 16 made 9:16 fail after diffusion.
        func aligned(_ units: Int) -> Int {
            max(256, Int((Double(edge * units) / Double(divisor) / 64).rounded()) * 64)
        }
        return (aligned(widthUnits), aligned(heightUnits))
    }

    func crop(_ source: CGImage) -> CGImage {
        let (width, height) = dimensions
        let targetRatio = CGFloat(width) / CGFloat(height)
        let sourceRatio = CGFloat(source.width) / CGFloat(source.height)
        let cropWidth = sourceRatio > targetRatio ? Int(CGFloat(source.height) * targetRatio) : source.width
        let cropHeight = sourceRatio > targetRatio ? source.height : Int(CGFloat(source.width) / targetRatio)
        let rect = CGRect(x: CGFloat(source.width - cropWidth) / 2,
                          y: CGFloat(source.height - cropHeight) / 2,
                          width: CGFloat(cropWidth), height: CGFloat(cropHeight))
        return source.cropping(to: rect) ?? source
    }
}

enum StudioCanvasSize: String, CaseIterable, Identifiable, Sendable {
    case small, medium, large
    var id: String { rawValue }
    var label: String { rawValue.capitalized }
    var longestEdge: Int {
        switch self {
        case .small: 512
        case .medium: 768
        case .large: 1024
        }
    }
    static func closest(to pixels: Int) -> StudioCanvasSize {
        allCases.min { abs($0.longestEdge - pixels) < abs($1.longestEdge - pixels) } ?? .small
    }
}

enum StudioLoRATriggers {
    static func applying(_ triggerWords: [String], to prompt: String) -> String {
        var unique = Set<String>()
        let alreadyWritten = prompt.lowercased()
        let additional = triggerWords.flatMap { $0.split(separator: ",").map(String.init) }
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { word in
                let key = word.lowercased()
                return !key.isEmpty && !alreadyWritten.contains(key) && unique.insert(key).inserted
            }
        return (additional + [prompt]).joined(separator: ", ")
    }
}

enum StudioScheduler: String, CaseIterable, Identifiable, Sendable {
    case dpm, pndm
    var id: String { rawValue }
    var label: String { self == .dpm ? "DPM++" : "PNDM" }
}

enum StudioGenerationEngine: String, Sendable {
    case coreML, anima
}

struct StudioLoRA: Sendable {
    let file: URL
    let strength: Float
}

struct StudioRenderOutput: Sendable {
    let url: URL
    let enhanced: Bool
    let enhancementWarning: String?
}

/// Mobile-size, fixed-download Anima Q4 bundle. Anima is a Qwen-Image-family
/// diffusion model, not a compatible Core ML Stable Diffusion checkpoint.
enum StudioAnimaBundle {
    struct Component: Sendable {
        let file: String
        let url: URL
        let bytes: Int64
    }
    static let components: [Component] = [
        .init(file: "anima-preview-Q4_K_M.gguf",
              url: URL(string: "https://huggingface.co/Bedovyy/Anima-GGUF/resolve/main/anima-preview-Q4_K_M.gguf")!,
              bytes: 1_421_648_000),
        .init(file: "Qwen3-0.6B-Base.Q4_K_M.gguf",
              url: URL(string: "https://huggingface.co/mradermacher/Qwen3-0.6B-Base-GGUF/resolve/main/Qwen3-0.6B-Base.Q4_K_M.gguf")!,
              bytes: 396_704_960),
        .init(file: "qwen_image_vae.safetensors",
              url: URL(string: "https://huggingface.co/circlestone-labs/Anima/resolve/main/split_files/vae/qwen_image_vae.safetensors")!,
              bytes: 253_806_246)
    ]
    static let totalBytes = components.reduce(Int64(0)) { $0 + $1.bytes }
}

/// A foreground URLSession transfer. `suspend` and `resume` keep its existing
/// bytes and HTTP connection; Stop cancels it. Progress is derived from the
/// real URLSession download task, never an estimated timer.
final class StudioDownloadTransfer: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private let progressHandler: @Sendable (Int64, Int64) -> Void
    private var session: URLSession?
    private var task: URLSessionDownloadTask?
    private var continuation: CheckedContinuation<(URL, HTTPURLResponse), Error>?
    private var finishedURL: URL?
    private var finishedError: Error?
    private var lastReportedAt = Date.distantPast
    private var lastReportedBytes: Int64 = 0

    init(onProgress: @escaping @Sendable (Int64, Int64) -> Void) {
        progressHandler = onProgress
    }

    func fetch(_ request: URLRequest) async throws -> (URL, HTTPURLResponse) {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let session = URLSession(configuration: .default, delegate: self, delegateQueue: nil)
                let task = session.downloadTask(with: request)
                lock.lock()
                self.session = session
                self.task = task
                self.continuation = continuation
                lock.unlock()
                if Task.isCancelled { task.cancel() }
                else { task.resume() }
            }
        } onCancel: { self.stop() }
    }

    func pause() {
        lock.lock(); let task = self.task; lock.unlock()
        task?.suspend()
    }

    func resume() {
        lock.lock(); let task = self.task; lock.unlock()
        task?.resume()
    }

    func stop() {
        lock.lock(); let task = self.task; lock.unlock()
        task?.cancel()
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didWriteData bytesWritten: Int64, totalBytesWritten: Int64,
                    totalBytesExpectedToWrite: Int64) {
        // SwiftUI must not re-render a full studio screen for every tiny
        // network chunk of a multi-gigabyte checkpoint.
        let now = Date()
        lock.lock()
        let shouldReport = now.timeIntervalSince(lastReportedAt) >= 0.16
            || totalBytesWritten - lastReportedBytes >= 8_000_000
            || (totalBytesExpectedToWrite > 0 && totalBytesWritten >= totalBytesExpectedToWrite)
        if shouldReport { lastReportedAt = now; lastReportedBytes = totalBytesWritten }
        lock.unlock()
        guard shouldReport else { return }
        progressHandler(totalBytesWritten, totalBytesExpectedToWrite)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didFinishDownloadingTo location: URL) {
        let destination = FileManager.default.temporaryDirectory
            .appendingPathComponent("quicktick-studio-" + UUID().uuidString)
        do {
            try FileManager.default.moveItem(at: location, to: destination)
            lock.lock(); finishedURL = destination; lock.unlock()
        } catch {
            lock.lock(); finishedError = error; lock.unlock()
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    didCompleteWithError error: Error?) {
        lock.lock()
        let completion = continuation
        let location = finishedURL
        let fileError = finishedError
        continuation = nil
        self.task = nil
        self.session = nil
        lock.unlock()
        if let completion {
            if let error { completion.resume(throwing: error) }
            else if let fileError { completion.resume(throwing: fileError) }
            else if let location, let response = task.response as? HTTPURLResponse {
                completion.resume(returning: (location, response))
            } else { completion.resume(throwing: StudioError.invalidResponse) }
        }
        session.finishTasksAndInvalidate()
    }
}

struct StudioPromptSeed: Sendable, Equatable {
    var characters: [String]
    var artists: [String]
    var attributes: [String]
    var scenes: [String]

    var prompt: String {
        func spokenAttribute(_ attribute: String) -> String {
            let natural: [String: String] = [
                "at_viewer": "looking at viewer", "away": "looking away",
                "up": "looking up", "down": "looking down",
                "leaning_forward": "leaning forward", "leaning_back": "leaning back"
            ]
            return natural[attribute] ?? attribute.replacingOccurrences(of: "_", with: " ")
        }
        // A single favorite supplies the subject. Mixing the traits of many
        // Mixing incompatible traits from different saved identities can produce contradictory prompts.
        // A single coherent setting also avoids "indoors, outdoors".
        let character = characters.first.map { $0.replacingOccurrences(of: "_", with: " ") }
        var phrases = ["masterpiece", "best quality", "detailed anime illustration"]
        if let character { phrases.append(character) }
        if let artist = artists.first { phrases.append("art by " + artist.replacingOccurrences(of: "_", with: " ")) }
        var seenKinds: Set<String> = []
        for raw in attributes {
            let term = raw.lowercased().replacingOccurrences(of: " ", with: "_")
            let kind: String
            if term.contains("hair") || term.contains("eye_color") { kind = "appearance" }
            else if term.contains("looking") || ["at_viewer", "away", "up", "down"].contains(term) { kind = "gaze" }
            else if term.contains("leaning") || ["standing", "sitting", "lying", "kneeling", "walking"].contains(term) { kind = "pose" }
            else if term.contains("smile") || term.contains("crying") || term.contains("frown") { kind = "expression" }
            else { kind = "other:" + term }
            // Do not override a named character's recognizable appearance.
            if character != nil && kind == "appearance" { continue }
            if !seenKinds.insert(kind).inserted { continue }
            phrases.append(spokenAttribute(term))
            if seenKinds.count >= 2 { break }
        }
        if let scene = scenes.first { phrases.append(scene.replacingOccurrences(of: "_", with: " ")) }
        phrases.append("coherent composition")
        return phrases.joined(separator: ", ")
    }

    static func build(favorites: [Post], taxonomy: VisualTagTaxonomy? = nil) -> Self {
        var characters: [String: Int] = [:], artists: [String: Int] = [:]
        var attributes: [String: Int] = [:], scenes: [String: Int] = [:]
        let placeTags: Set<String> = ["outdoors", "indoors", "beach", "bedroom", "forest", "city", "night", "sunset", "garden"]
        for post in favorites {
            let concepts = TasteConcepts.resolve(post.tags, taxonomy: taxonomy)
            for name in Set(concepts.characters) { characters[name, default: 0] += 1 }
            for tag in Set(post.tags.map(TasteConcepts.canonical)) {
                if tag.hasPrefix("artist:"), tag.count > 7 { artists[String(tag.dropFirst(7)), default: 0] += 1 }
                else if taxonomy?.artists.contains(tag) == true { artists[tag, default: 0] += 1 }
                if placeTags.contains(tag) { scenes[tag, default: 0] += 1 }
            }
            if let features = VisualFeatures.metadata(post, taxonomy: taxonomy) {
                for (key, confidence) in features.attributes where confidence >= 0.8 {
                    if key.hasPrefix("pose:") || key.hasPrefix("gaze:") || key.hasPrefix("appearance:") || key.hasPrefix("clothing:") {
                        let term = String(key.split(separator: ":", maxSplits: 1).last ?? "")
                        attributes[term, default: 0] += 1
                    }
                }
            }
        }
        func top(_ counts: [String: Int], _ limit: Int) -> [String] {
            counts.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }
                .prefix(limit).map(\.key)
        }
        return Self(characters: top(characters, 4), artists: top(artists, 4),
                    attributes: top(attributes, 6), scenes: top(scenes, 4))
    }
}

struct CivitaiStudioModel: Decodable, Identifiable, Sendable {
    let id: Int
    let name: String
    let type: String
    let modelVersions: [Version]
    struct Version: Decodable, Sendable {
        let id: Int
        let name: String?
        let baseModel: String?
        let downloadUrl: URL?
        let trainedWords: [String]?
        let files: [ModelFile]?
        let images: [PreviewImage]?
        struct PreviewImage: Decodable, Sendable {
            let url: URL?
            let type: String?
            let nsfwLevel: Int?

            enum CodingKeys: String, CodingKey { case url, type, nsfwLevel }

            init(from decoder: Decoder) throws {
                let values = try decoder.container(keyedBy: CodingKeys.self)
                url = try? values.decode(URL.self, forKey: .url)
                type = try? values.decode(String.self, forKey: .type)
                nsfwLevel = try? values.decode(Int.self, forKey: .nsfwLevel)
            }

            var safeThumbnailURL: URL? {
                guard nsfwLevel == 1, type?.lowercased() == "image",
                      let url, url.scheme == "https", url.host == "image.civitai.com",
                      url.user == nil, url.password == nil else { return nil }
                return url
            }
        }
        var previewURL: URL? { images?.compactMap(\.safeThumbnailURL).first }
        var supportsAnima: Bool {
            let base = baseModel?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return base == "anima" || base == "cosmos 2.5 2b"
        }
        struct ModelFile: Decodable, Sendable {
            let name: String?
            let sizeKB: Double?
        }
        var displaySize: String? {
            guard let kb = files?.compactMap(\.sizeKB).first, kb > 0 else { return nil }
            return ByteCountFormatter.string(fromByteCount: Int64(kb * 1024), countStyle: .file)
        }
    }
    var latest: Version? { modelVersions.first }
    func catalogVersion(compatibleOnly: Bool, engine: StudioGenerationEngine) -> Version? {
        guard compatibleOnly, type == "LORA" else { return latest }
        guard engine == .anima else { return nil }
        return modelVersions.first(where: \.supportsAnima)
    }
}

/// Metadata discovery and opt-in downloads only. No CivitAI inference API is
/// used and the bearer key is never encoded into URLs or app state JSON.
actor CivitaiStudioCatalog {
    func search(_ query: String, type: String, host: String, token: String? = nil, animaOnly: Bool = false) async throws -> [CivitaiStudioModel] {
        guard ["Checkpoint", "LORA"].contains(type), query.count <= 80,
              ["civitai.com", "civitai.red"].contains(host) else { return [] }
        var components = URLComponents(string: "https://\(host)/api/v1/models")!
        components.queryItems = [URLQueryItem(name: "query", value: query),
                                 URLQueryItem(name: "types", value: type),
                                 URLQueryItem(name: "limit", value: "12")]
        if type == "LORA" && animaOnly {
            components.queryItems?.append(URLQueryItem(name: "baseModels", value: "Anima"))
        }
        var request = URLRequest(url: components.url!)
        request.timeoutInterval = 25
        if let token, !token.isEmpty { request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let response = response as? HTTPURLResponse, response.statusCode == 200, data.count < 2_000_000 else { throw StudioError.invalidResponse }
        struct Page: Decodable { let items: [CivitaiStudioModel] }
        return try JSONDecoder().decode(Page.self, from: data).items
    }
}

/// All downloads and generated images stay in Application Support. The large
/// reference archive is fetched only on request, never during feed scrolling.
struct StudioGenerationMetadata: Codable, Hashable, Sendable {
    let prompt: String
    let negativePrompt: String
    let steps: Int
    let guidance: Double
    let seed: UInt32
    let aspect: String
    let longestEdge: Int
    var model: String? = nil
    var adapters: [String: Float]? = nil
    var sampler: String? = nil
}

enum LightningPreset: String, CaseIterable, Sendable {
    case pony4 = "Pony XL Lightning · 4"
    case pony8 = "Pony XL Lightning · 8"
    case illustrious = "Illustrious XL Lightning · 8"
    var steps: Int { self == .pony4 ? 4 : 8 }
    var family: String { self == .illustrious ? "illustrious" : "pony" }
    var key: String { "quicktick_xl_\(family)_\(steps)" }
}

actor LocalImageStudio {
    static let shared = LocalImageStudio()
    private let root: URL
    private let models: URL
    private let assets: URL
    private let upscalers: URL
    private let anima: URL
    private let gallery: URL
    private var activeTransfer: StudioDownloadTransfer?
    private var renderInProgress = false
    private let starterURL = URL(string: "https://huggingface.co/apple/coreml-stable-diffusion-v1-5-palettized/resolve/main/coreml-stable-diffusion-v1-5-palettized_split_einsum_v2_compiled.zip")!

    init(directory: URL? = nil) {
        root = directory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("QuicktickStudio", isDirectory: true)
        models = root.appendingPathComponent("Models", isDirectory: true)
        assets = root.appendingPathComponent("CivitaiAssets", isDirectory: true)
        upscalers = root.appendingPathComponent("Upscalers", isDirectory: true)
        anima = root.appendingPathComponent("Anima", isDirectory: true)
        gallery = root.appendingPathComponent("Images", isDirectory: true)
    }

    func installedModelDirectories() -> [URL] {
        let folders = (try? FileManager.default.contentsOfDirectory(at: models, includingPropertiesForKeys: nil)) ?? []
        return folders.compactMap { Self.resources(in: $0) }.sorted { $0.path < $1.path }
    }

    private static func resources(in path: URL) -> URL? {
        let fileManager = FileManager.default
        var locations = [path]
        // Hugging Face ZIPs may wrap Resources in several version folders.
        for _ in 0..<6 {
            let matching = locations.first { directory in
                ["TextEncoder.mlmodelc", "VAEDecoder.mlmodelc", "vocab.json", "merges.txt"].allSatisfy {
                    fileManager.fileExists(atPath: directory.appendingPathComponent($0).path)
                } && (fileManager.fileExists(atPath: directory.appendingPathComponent("Unet.mlmodelc").path)
                      || (fileManager.fileExists(atPath: directory.appendingPathComponent("UnetChunk1.mlmodelc").path)
                          && fileManager.fileExists(atPath: directory.appendingPathComponent("UnetChunk2.mlmodelc").path)))
            }
            if let matching { return matching }
            locations = locations.flatMap { (try? fileManager.contentsOfDirectory(at: $0, includingPropertiesForKeys: [.isDirectoryKey])) ?? [] }
                .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
        }
        return nil
    }

    func downloadStarter(onProgress: @escaping @Sendable (Int64, Int64) -> Void = { _, _ in }) async throws -> URL {
        try await installZip(from: starterURL, name: "Apple SD 1.5 · 6-bit", onProgress: onProgress)
    }

    func hasAnimeUpscaler() -> Bool {
        FileManager.default.fileExists(atPath: animeUpscalerURL.path)
    }

    func hasAnimaBundle() -> Bool {
        hasAnimaFiles(StudioAnimaBundle.components)
    }

    func hasAnimaAuxiliaryFiles() -> Bool {
        hasAnimaFiles(Array(StudioAnimaBundle.components.dropFirst()))
    }

    private func hasAnimaFiles(_ components: [StudioAnimaBundle.Component]) -> Bool {
        components.allSatisfy { component in
            let path = anima.appendingPathComponent(component.file)
            let size = (try? FileManager.default.attributesOfItem(atPath: path.path)[.size] as? NSNumber)?.int64Value ?? 0
            return size == component.bytes
        }
    }

    func downloadAnimaBundle(useExistingCheckpoint: Bool = false,
                             onProgress: @escaping @Sendable (Int64, Int64) -> Void = { _, _ in }) async throws {
        try FileManager.default.createDirectory(at: anima, withIntermediateDirectories: true)
        let components = useExistingCheckpoint ? Array(StudioAnimaBundle.components.dropFirst()) : StudioAnimaBundle.components
        let totalBytes = components.reduce(Int64(0)) { $0 + $1.bytes }
        var completed: Int64 = 0
        for component in components {
            try Task.checkCancellation()
            let destination = anima.appendingPathComponent(component.file)
            let priorSize = (try? FileManager.default.attributesOfItem(atPath: destination.path)[.size] as? NSNumber)?.int64Value ?? 0
            if priorSize == component.bytes {
                completed += component.bytes
                onProgress(completed, totalBytes)
                continue
            }
            let preceding = completed
            let (download, response) = try await fetchDownload(URLRequest(url: component.url), onProgress: { received, _ in
                onProgress(preceding + received, totalBytes)
            })
            defer { try? FileManager.default.removeItem(at: download) }
            try Task.checkCancellation()
            let actual = (try FileManager.default.attributesOfItem(atPath: download.path)[.size] as? NSNumber)?.int64Value ?? 0
            guard response.statusCode == 200, actual == component.bytes else { throw StudioError.invalidResponse }
            if FileManager.default.fileExists(atPath: destination.path) {
                _ = try FileManager.default.replaceItemAt(destination, withItemAt: download)
            } else {
                try FileManager.default.moveItem(at: download, to: destination)
            }
            completed += component.bytes
            onProgress(completed, totalBytes)
        }
    }

    func generateLightning(_ preset: LightningPreset, prompt: String, seed: UInt32,
                           aspect: StudioAspectRatio, edge: Int, upscale: Bool, loras: [StudioLoRA],
                           progress: @escaping @Sendable (Int, Int) -> Void,
                           preview: @escaping @Sendable (URL) -> Void) async throws -> StudioRenderOutput {
#if canImport(_MediaGenerationKit) && canImport(ModelOp) && canImport(ModelZoo) && canImport(DataModels)
        guard !renderInProgress else { throw StudioError.renderBusy }
        renderInProgress = true
        defer { renderInProgress = false }
        let (w, h) = aspect.nativePixelDimensions(longestEdge: edge)
        let image = try await DrawThingsAnimaBridge.shared.generate(prompt: prompt, negative: "",
            steps: preset.steps, guidance: 1, seed: seed, width: w, height: h,
            checkpoint: nil, loras: loras, lightning: preset, onProgress: progress)
        defer { try? FileManager.default.removeItem(at: image) }
        try Task.checkCancellation()
        return try finishEncodedImage(image, upscale: upscale, onPreview: preview)
#else
        throw StudioError.unavailableModel
#endif
    }

    func generateAnima(prompt: String, negative: String, steps: Int, guidance: Float, seed: UInt32,
                       aspect: StudioAspectRatio, longestEdge: Int = 512,
                       upscale: Bool, checkpoint: URL? = nil, loras: [StudioLoRA] = [],
                       onProgress: @escaping @Sendable (Int, Int) -> Void,
                       onPreview: @escaping @Sendable (URL) -> Void = { _ in }) async throws -> StudioRenderOutput {
        guard !renderInProgress else { throw StudioError.renderBusy }
        renderInProgress = true
        defer { renderInProgress = false }
        guard !upscale || hasAnimeUpscaler() else { throw StudioError.unavailableModel }
        // Pass LoRAs through the patched native bridge's structured API.
        // Reject paths outside our managed assets folder and invalid strengths.
        guard loras.count <= 4, loras.allSatisfy({ item in
            let file = item.file.standardizedFileURL.resolvingSymlinksInPath()
            return file.deletingLastPathComponent() == assets.standardizedFileURL.resolvingSymlinksInPath()
                && file.pathExtension.lowercased() == "safetensors"
                && FileManager.default.fileExists(atPath: file.path)
                && item.strength.isFinite && item.strength >= 0 && item.strength <= 2
        }) else { throw StudioError.invalidFile }
        let diffusionURL: URL
        if let checkpoint {
            let resolved = checkpoint.standardizedFileURL.resolvingSymlinksInPath()
            guard resolved.deletingLastPathComponent() == assets.standardizedFileURL.resolvingSymlinksInPath(),
                  ["safetensors", "gguf"].contains(resolved.pathExtension.lowercased()),
                  FileManager.default.fileExists(atPath: resolved.path) else { throw StudioError.invalidFile }
            diffusionURL = resolved
        } else {
            guard hasAnimaBundle() else { throw StudioError.unavailableModel }
            diffusionURL = anima.appendingPathComponent(StudioAnimaBundle.components[0].file)
        }
        let (width, height) = aspect.nativePixelDimensions(longestEdge: longestEdge)
#if canImport(_MediaGenerationKit) && canImport(ModelOp) && canImport(ModelZoo) && canImport(DataModels)
        if UserDefaults.standard.bool(forKey: "quicktick-drawthings-experimental-v1") {
            // The optimized engine owns the whole attempt. Its last sampler
            // callback can fire before VAE decoding or image encoding fails.
            // Silently retrying a multi-GB Mirage render here masks the real
            // error, exhausts the iOS jetsam budget and poisons later retries.
            // Mirage remains selectable explicitly in the model panel.
            let encodedImage: URL
            do {
                let bridge = DrawThingsAnimaBridge.shared
                guard await bridge.isReady(checkpoint: checkpoint) else { throw DrawThingsAnimaBridge.Error.missingConvertedModel }
                encodedImage = try await bridge.generate(
                    prompt: String(prompt.prefix(1000)), negative: String(negative.prefix(1200)),
                    steps: max(4, min(40, steps)), guidance: guidance, seed: seed,
                    width: width, height: height, checkpoint: checkpoint, loras: loras, onProgress: onProgress)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                NSLog("[QuickTick Anima] backend=drawthings failed: %@", String(reflecting: error))
                throw StudioError.optimizedRenderFailed(error.localizedDescription)
            }
            defer { try? FileManager.default.removeItem(at: encodedImage) }
            try Task.checkCancellation()
            NSLog("[QuickTick Anima] backend=drawthings success; saving image")
            // Keep final image saving outside the inference catch as well: an
            // image-output error is not a reason to rerun the diffusion model.
            return try finishEncodedImage(encodedImage, upscale: upscale, onPreview: onPreview)
        }
#endif
        guard hasAnimaAuxiliaryFiles() else { throw StudioError.unavailableModel }
        // Check the remaining *process* memory before every render. A new
        // context is required while Mirage cannot reliably reuse one across
        // generations on all iPhones. Leave room for Metal activations and
        // the image decoder, not just the on-disk weight size.
        let diffusionBytes = (try? FileManager.default.attributesOfItem(atPath: diffusionURL.path)[.size] as? NSNumber)?.int64Value ?? 0
        let auxiliaryBytes = StudioAnimaBundle.components.dropFirst().reduce(Int64(0)) { $0 + $1.bytes }
        let loraBytes = loras.reduce(Int64(0)) { total, lora in
            total + ((try? FileManager.default.attributesOfItem(atPath: lora.file.path)[.size] as? NSNumber)?.int64Value ?? 0)
        }
        let estimatedPeak = StudioAnimaMemoryBudget.requiredBeforeLoad(
            diffusionBytes: diffusionBytes, auxiliaryBytes: auxiliaryBytes + loraBytes,
            upscale: false)
        let available = Int64(os_proc_available_memory())
        let minimum = StudioAnimaMemoryBudget.minimumBeforeLoad(
            diffusionBytes: diffusionBytes, auxiliaryBytes: auxiliaryBytes + loraBytes)
        NSLog("[QuickTick Anima] available=%lld estimatedPeak=%lld loadFloor=%lld", available, estimatedPeak, minimum)
        try StudioAnimaMemoryBudget.check(available: available, required: minimum)
        try Task.checkCancellation()
        let parts = StudioAnimaBundle.components
        let result = try await Self.renderWithFreshAnimaEngine(
            models: ModelFiles(diffusionModel: diffusionURL,
                               vae: anima.appendingPathComponent(parts[2].file),
                               textEncoder: anima.appendingPathComponent(parts[1].file)),
            request: GenerationRequest(
                prompt: String(prompt.prefix(1000)), negativePrompt: String(negative.prefix(1200)),
                width: width, height: height, steps: max(4, min(40, steps)),
                cfgScale: guidance, seed: Int64(seed),
                loras: loras.map { GenerationLoRA(file: $0.file, strength: $0.strength) }),
            onProgress: onProgress)
        try Task.checkCancellation()
        return try finishImage(result, upscale: upscale, onPreview: onPreview)
    }

    /// Scoping the Engine here guarantees its C++/Metal context is released
    /// before the caller starts upscaling or begins another render.
    private static func renderWithFreshAnimaEngine(
        models: ModelFiles, request: GenerationRequest,
        onProgress: @escaping @Sendable (Int, Int) -> Void
    ) async throws -> CGImage {
        let started = ProcessInfo.processInfo.systemUptime
        let engine = try Engine(models: models)
        let loaded = ProcessInfo.processInfo.systemUptime
        NSLog("[QuickTick Anima] backend=cpu-streamed load=%.1fs", loaded - started)
        // The model load itself may consume all remaining jetsam allowance.
        // Bail out before the temporary diffusion graph pushes the app over.
        try StudioAnimaMemoryBudget.check(
            available: Int64(os_proc_available_memory()),
            required: StudioAnimaMemoryBudget.requiredAfterLoad)
        Mirage.setProgressCallback { step, total, _ in onProgress(step, total) }
        defer { Mirage.setProgressCallback(nil) }
        let output = try await engine.generate(request)
        NSLog("[QuickTick Anima] generation=%.1fs total=%.1fs", ProcessInfo.processInfo.systemUptime - loaded, ProcessInfo.processInfo.systemUptime - started)
        return output
    }

    private var animeUpscalerURL: URL {
        upscalers.appendingPathComponent("RealESRGANAnime.mlmodelc", isDirectory: true)
    }

    func downloadAnimeUpscaler(onProgress: @escaping @Sendable (Int64, Int64) -> Void = { _, _ in }) async throws {
        if hasAnimeUpscaler() { return }
        let (temp, response) = try await fetchDownload(URLRequest(url: StudioAnimeUpscaler.downloadURL), onProgress: onProgress)
        defer { try? FileManager.default.removeItem(at: temp) }
        try Task.checkCancellation()
        guard response.statusCode == 200 else { throw StudioError.invalidResponse }
        _ = try StudioAnimeUpscaler.install(zip: temp, in: upscalers)
    }

    func pauseActiveDownload() { activeTransfer?.pause() }
    func resumeActiveDownload() { activeTransfer?.resume() }
    func stopActiveDownload() { activeTransfer?.stop() }

    private func fetchDownload(_ request: URLRequest,
                               onProgress: @escaping @Sendable (Int64, Int64) -> Void) async throws -> (URL, HTTPURLResponse) {
        guard activeTransfer == nil else { throw StudioError.downloadBusy }
        let transfer = StudioDownloadTransfer(onProgress: onProgress)
        activeTransfer = transfer
        defer { activeTransfer = nil }
        return try await transfer.fetch(request)
    }

    func importModel(_ pickedURL: URL) throws -> URL {
        let scoped = pickedURL.startAccessingSecurityScopedResource()
        defer { if scoped { pickedURL.stopAccessingSecurityScopedResource() } }
        if pickedURL.pathExtension.lowercased() == "zip" {
            return try installLocalZip(pickedURL, name: "Imported Core ML")
        }
        guard Self.resources(in: pickedURL) != nil else { throw StudioError.unsupportedModel }
        try FileManager.default.createDirectory(at: models, withIntermediateDirectories: true)
        let destination = models.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.copyItem(at: pickedURL, to: destination)
        return Self.resources(in: destination) ?? destination
    }

    private func installZip(from url: URL, name: String,
                            onProgress: @escaping @Sendable (Int64, Int64) -> Void) async throws -> URL {
        let (temp, response) = try await fetchDownload(URLRequest(url: url), onProgress: onProgress)
        defer { try? FileManager.default.removeItem(at: temp) }
        try Task.checkCancellation()
        guard response.statusCode == 200 else { throw StudioError.invalidResponse }
        return try installLocalZip(temp, name: name)
    }

    private func installLocalZip(_ zip: URL, name: String) throws -> URL {
        guard let archive = try? Archive(url: zip, accessMode: .read) else { throw StudioError.invalidArchive }
        var expanded: UInt64 = 0, entries = 0
        for entry in archive {
            entries += 1
            let components = entry.path.split(separator: "/")
            guard entries <= 20_000, !entry.path.hasPrefix("/"),
                  !components.contains(".."), !components.contains("."),
                  entry.type == .file || entry.type == .directory else { throw StudioError.invalidArchive }
            expanded += UInt64(entry.uncompressedSize)
            guard expanded <= 12_000_000_000 else { throw StudioError.invalidArchive }
        }
        let manager = FileManager.default
        try manager.createDirectory(at: models, withIntermediateDirectories: true)
        let staging = models.appendingPathComponent("staging-" + UUID().uuidString, isDirectory: true)
        try manager.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: staging) }
        try manager.unzipItem(at: zip, to: staging)
        guard let resources = Self.resources(in: staging) else { throw StudioError.unsupportedModel }
        let relativePath = String(resources.path.dropFirst(staging.path.count))
        let destination = models.appendingPathComponent("model-" + UUID().uuidString, isDirectory: true)
        try manager.moveItem(at: staging, to: destination)
        // Swift's standard .name metadata is not required: directory identity
        // is intentionally stable when multiple model packages are installed.
        _ = name
        return URL(fileURLWithPath: destination.path + relativePath, isDirectory: true)
    }

    static let turboFile = "checkpoint-anima-turbo-v1.2.safetensors"

    func downloadTurbo(onProgress: @escaping @Sendable (Int64, Int64) -> Void) async throws -> URL {
        try FileManager.default.createDirectory(at: assets, withIntermediateDirectories: true)
        let target = assets.appendingPathComponent(Self.turboFile)
        // Only the verified, atomically moved file ever receives this name.
        if FileManager.default.fileExists(atPath: target.path) { return target }
        let url = URL(string: "https://huggingface.co/circlestone-labs/Anima/resolve/main/split_files/diffusion_models/anima-turbo-v1.2.safetensors")!
        let (temp, response) = try await fetchDownload(URLRequest(url: url), onProgress: onProgress)
        defer { try? FileManager.default.removeItem(at: temp) }
        guard response.statusCode == 200 else { throw StudioError.invalidResponse }
        let handle = try FileHandle(forReadingFrom: temp)
        defer { try? handle.close() }
        var hash = SHA256()
        while let chunk = try handle.read(upToCount: 1024 * 1024), !chunk.isEmpty {
            try Task.checkCancellation()
            hash.update(data: chunk)
        }
        guard hash.finalize().map({ String(format: "%02x", $0) }).joined() ==
            "61399914175858db09b03f329a93193277a8e682077695b5ee006c12fb22be21" else { throw StudioError.invalidFile }
        try FileManager.default.moveItem(at: temp, to: target)
        return target
    }

    func downloadCivitaiAsset(_ version: CivitaiStudioModel.Version, type: String, host: String, token: String?,
                              onProgress: @escaping @Sendable (Int64, Int64) -> Void = { _, _ in }) async throws -> URL {
        guard ["Checkpoint", "LORA"].contains(type), version.id > 0,
              ["civitai.com", "civitai.red"].contains(host) else { throw StudioError.invalidFile }
        let supportedExtensions = ["safetensors", "gguf", "ckpt", "pt"]
        let listedExtension = version.files?.compactMap { $0.name.map { URL(fileURLWithPath: $0).pathExtension.lowercased() } }
            .first(where: { supportedExtensions.contains($0) })
        if let listedExtension {
            let existing = assets.appendingPathComponent("\(type.lowercased())-\(version.id).\(listedExtension)")
            let storedBytes = (try? FileManager.default.attributesOfItem(atPath: existing.path)[.size] as? NSNumber)?.int64Value ?? 0
            let expectedBytes = (version.files?.compactMap(\.sizeKB).first).map { Int64($0 * 1024) }
            if storedBytes > 100_000 && expectedBytes.map({ storedBytes >= Int64(Double($0) * 0.99) }) != false {
                return existing
            }
        }
        // Construct a trusted API endpoint rather than follow arbitrary model
        // metadata URLs. Never append the token to a query string.
        let url = URL(string: "https://\(host)/api/download/models/\(version.id)")!
        var request = URLRequest(url: url)
        if let token, !token.isEmpty { request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
        let (temp, response) = try await fetchDownload(request, onProgress: onProgress)
        defer { try? FileManager.default.removeItem(at: temp) }
        try Task.checkCancellation()
        guard response.statusCode == 200,
              !(response.mimeType ?? "").lowercased().contains("text/html") else { throw StudioError.invalidResponse }
        let attributes = try FileManager.default.attributesOfItem(atPath: temp.path)
        let bytes = (attributes[.size] as? NSNumber)?.int64Value ?? 0
        guard bytes > 100_000 else { throw StudioError.invalidFile }
        let suggestedExtension = response.suggestedFilename.map { URL(fileURLWithPath: $0).pathExtension.lowercased() } ?? ""
        let extensionHint = listedExtension ?? (supportedExtensions.contains(suggestedExtension) ? suggestedExtension : "safetensors")
        try FileManager.default.createDirectory(at: assets, withIntermediateDirectories: true)
        let result = assets.appendingPathComponent("\(type.lowercased())-\(version.id).\(extensionHint)")
        if FileManager.default.fileExists(atPath: result.path) {
            _ = try FileManager.default.replaceItemAt(result, withItemAt: temp)
        } else {
            try FileManager.default.moveItem(at: temp, to: result)
        }
        return result
    }

    func importXLAdapter(_ url: URL, preset: LightningPreset) async throws -> URL {
#if canImport(_MediaGenerationKit) && canImport(ModelOp) && canImport(ModelZoo) && canImport(DataModels)
        let staged = try importCivitaiAsset(url, type: "lora")
        defer { try? FileManager.default.removeItem(at: staged) }
        let handle = try FileHandle(forReadingFrom: staged)
        defer { try? handle.close() }
        guard let bytes = try handle.read(upToCount: 8), bytes.count == 8 else { throw StudioError.invalidFile }
        let length = bytes.withUnsafeBytes { UInt64(littleEndian: $0.loadUnaligned(as: UInt64.self)) }
        guard length > 0, length <= 16_777_216,
              let data = try handle.read(upToCount: Int(length)),
              let header = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { throw StudioError.invalidFile }
        let fields = header["__metadata__"] as? [String: Any] ?? [:]
        let identity = (["ss_sd_model_name", "ss_base_model_version", "modelspec.title", "modelspec.architecture"]
            .compactMap { fields[$0] as? String } + [url.lastPathComponent]).joined(separator: " ").lowercased()
        guard !identity.contains(preset.family == "pony" ? "illustrious" : "pony") else {
            throw DrawThingsAnimaBridge.Error.incompatibleLoRA
        }
        let name = "xl-" + preset.family + "-" + UUID().uuidString + "-" + String(url.deletingPathExtension().lastPathComponent.prefix(28)) + ".safetensors"
        let target = assets.appendingPathComponent(name)
        try FileManager.default.moveItem(at: staged, to: target)
        do { try await DrawThingsAnimaBridge.shared.validateXLAdapter(target) }
        catch { try? FileManager.default.removeItem(at: target); throw error }
        return target
#else
        throw StudioError.unavailableModel
#endif
    }

    func importCivitaiAsset(_ pickedURL: URL, type: String) throws -> URL {
        guard ["checkpoint", "lora"].contains(type) else { throw StudioError.invalidFile }
        let ext = pickedURL.pathExtension.lowercased()
        guard (type == "lora" && ext == "safetensors") ||
              (type == "checkpoint" && ["safetensors", "gguf"].contains(ext)) else {
            throw StudioError.invalidFile
        }
        let scoped = pickedURL.startAccessingSecurityScopedResource()
        defer { if scoped { pickedURL.stopAccessingSecurityScopedResource() } }
        let size = (try FileManager.default.attributesOfItem(atPath: pickedURL.path)[.size] as? NSNumber)?.int64Value ?? 0
        guard size > 100_000 else { throw StudioError.invalidFile }
        try FileManager.default.createDirectory(at: assets, withIntermediateDirectories: true)
        let result = assets.appendingPathComponent("\(type)-import-\(UUID().uuidString).\(ext)")
        try FileManager.default.copyItem(at: pickedURL, to: result)
        return result
    }

    func downloadedAssets() -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: assets, includingPropertiesForKeys: nil)) ?? [])
            .filter { ["safetensors", "gguf", "ckpt", "pt"].contains($0.pathExtension.lowercased()) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    func deleteDownloadedAsset(_ url: URL) throws {
        let resolved = url.standardizedFileURL.resolvingSymlinksInPath()
        guard resolved.deletingLastPathComponent() == assets.standardizedFileURL.resolvingSymlinksInPath(),
              FileManager.default.fileExists(atPath: resolved.path) else { throw StudioError.invalidFile }
        try FileManager.default.removeItem(at: resolved)
    }

    func generate(prompt: String, negative: String, modelURL: URL, steps: Int, guidance: Float, seed: UInt32,
                  aspect: StudioAspectRatio = .square, scheduler: StudioScheduler = .dpm,
                  upscale: Bool = false, safetyCheck: Bool = true,
                  onProgress: @Sendable (Int, Int) -> Void = { _, _ in },
                  onPreview: @escaping @Sendable (URL) -> Void = { _ in }) async throws -> StudioRenderOutput {
        guard !renderInProgress else { throw StudioError.renderBusy }
        renderInProgress = true
        defer { renderInProgress = false }
        guard let resources = Self.resources(in: modelURL), !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw StudioError.unavailableModel }
        try Task.checkCancellation()
        let cropped = try renderCoreML(prompt: prompt, negative: negative, resources: resources,
                                       steps: steps, guidance: guidance, seed: seed,
                                       aspect: aspect, scheduler: scheduler,
                                       safetyCheck: safetyCheck, onProgress: onProgress)
        return try finishImage(cropped, upscale: upscale, onPreview: onPreview)
    }

    private func renderCoreML(prompt: String, negative: String, resources: URL,
                              steps: Int, guidance: Float, seed: UInt32,
                              aspect: StudioAspectRatio, scheduler: StudioScheduler,
                              safetyCheck: Bool,
                              onProgress: @Sendable (Int, Int) -> Void) throws -> CGImage {
        let start = ProcessInfo.processInfo.systemUptime
        let fastPath = StudioCoreMLPerformance.useFastPath(
            physicalBytes: ProcessInfo.processInfo.physicalMemory,
            availableBytes: UInt64(os_proc_available_memory()))
        let configuration = MLModelConfiguration()
        configuration.computeUnits = fastPath ? .all : .cpuAndNeuralEngine
        let pipeline = try StableDiffusionPipeline(resourcesAt: resources, controlNet: [],
            configuration: configuration, disableSafety: !safetyCheck, reduceMemory: !fastPath)
        try pipeline.loadResources()
        defer { pipeline.unloadResources() }
        let loaded = ProcessInfo.processInfo.systemUptime
        var options = PipelineConfiguration(prompt: String(prompt.prefix(1200)))
        options.negativePrompt = String(negative.prefix(1200))
        options.stepCount = max(4, min(40, steps))
        options.guidanceScale = max(1, min(15, guidance))
        options.seed = seed
        options.schedulerType = scheduler == .dpm ? .dpmSolverMultistepScheduler : .pndmScheduler
        // Heavy computation occurs on this actor, outside the UI main actor.
        let images = try pipeline.generateImages(configuration: options) { progress in
            onProgress(progress.step + 1, progress.stepCount)
            return !withUnsafeCurrentTask { $0?.isCancelled ?? false }
        }
        NSLog("[QuickTick Studio] backend=coreml fast=%@ load=%.1fs generation=%.1fs total=%.1fs",
              fastPath ? "yes" : "no", loaded - start,
              ProcessInfo.processInfo.systemUptime - loaded,
              ProcessInfo.processInfo.systemUptime - start)
        try Task.checkCancellation()
        guard let output = images.compactMap({ $0 }).first else { throw StudioError.imageFiltered }
        return aspect.crop(output)
    }

    /// Publish the real diffusion result before the optional (potentially long)
    /// 4× pass. A failed enhancement must never discard a successful render.
    private func finishEncodedImage(_ encoded: URL, upscale: Bool,
                                    onPreview: @Sendable (URL) -> Void) throws -> StudioRenderOutput {
        try Task.checkCancellation()
        try FileManager.default.createDirectory(at: gallery, withIntermediateDirectories: true)
        let originalURL = gallery.appendingPathComponent(UUID().uuidString + ".png")
        // Draw Things already encoded this PNG. Preserve its bytes and iOS
        // file protection instead of decoding and re-encoding under pressure.
        let png = try Data(contentsOf: encoded, options: .mappedIfSafe)
        try png.write(to: originalURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        onPreview(originalURL)
        guard upscale else { return StudioRenderOutput(url: originalURL, enhanced: false, enhancementWarning: nil) }
        do {
            guard hasAnimeUpscaler() else { throw StudioError.unavailableModel }
            try Task.checkCancellation()
            guard let source = CGImageSourceCreateWithURL(originalURL as CFURL, nil),
                  let original = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
                throw StudioError.noImage
            }
            let enlarged = try StudioAnimeUpscaler.upscale(original, using: animeUpscalerURL)
            try Task.checkCancellation()
            let enhancedURL = try saveImage(enlarged)
            try? FileManager.default.removeItem(at: originalURL)
            return StudioRenderOutput(url: enhancedURL, enhanced: true, enhancementWarning: nil)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            return StudioRenderOutput(url: originalURL, enhanced: false,
                                      enhancementWarning: error.localizedDescription)
        }
    }

    /// Publish the real diffusion result before the optional (potentially long)
    /// 4× pass. A failed enhancement must never discard a successful render.
    private func finishImage(_ original: CGImage, upscale: Bool,
                             onPreview: @Sendable (URL) -> Void) throws -> StudioRenderOutput {
        try Task.checkCancellation()
        let originalURL = try saveImage(original)
        onPreview(originalURL)
        guard upscale else { return StudioRenderOutput(url: originalURL, enhanced: false, enhancementWarning: nil) }
        do {
            guard hasAnimeUpscaler() else { throw StudioError.unavailableModel }
            try Task.checkCancellation()
            let enlarged = try StudioAnimeUpscaler.upscale(original, using: animeUpscalerURL)
            try Task.checkCancellation()
            let enhancedURL = try saveImage(enlarged)
            // Keep just the final image in the gallery if enhancement succeeded.
            try? FileManager.default.removeItem(at: originalURL)
            return StudioRenderOutput(url: enhancedURL, enhanced: true, enhancementWarning: nil)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            return StudioRenderOutput(url: originalURL, enhanced: false,
                                      enhancementWarning: error.localizedDescription)
        }
    }

    private func saveImage(_ result: CGImage) throws -> URL {
        let buffer = NSMutableData()
        guard let imageDestination = CGImageDestinationCreateWithData(buffer as CFMutableData, UTType.png.identifier as CFString, 1, nil) else {
            throw StudioError.noImage
        }
        CGImageDestinationAddImage(imageDestination, result, nil)
        guard CGImageDestinationFinalize(imageDestination) else { throw StudioError.noImage }
        try FileManager.default.createDirectory(at: gallery, withIntermediateDirectories: true)
        let destination = gallery.appendingPathComponent(UUID().uuidString + ".png")
        try (buffer as Data).write(to: destination, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        return destination
    }

    func savedImages() -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: gallery, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [])
            .filter { $0.pathExtension.lowercased() == "png" }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
    }

    /// Keep prompts beside their PNGs, not in UserDefaults. Older PNGs remain
    /// viewable and shareable even when they predate this metadata format.
    func saveGenerationMetadata(_ metadata: StudioGenerationMetadata, for image: URL) throws {
        guard image.deletingLastPathComponent().standardizedFileURL == gallery.standardizedFileURL,
              image.pathExtension.lowercased() == "png",
              FileManager.default.fileExists(atPath: image.path) else { return }
        let sidecar = image.deletingPathExtension().appendingPathExtension("json")
        try JSONEncoder().encode(metadata).write(to: sidecar, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    func generationMetadata(for images: [URL]) -> [String: StudioGenerationMetadata] {
        var result: [String: StudioGenerationMetadata] = [:]
        for image in images where image.deletingLastPathComponent().standardizedFileURL == gallery.standardizedFileURL {
            let sidecar = image.deletingPathExtension().appendingPathExtension("json")
            guard let data = try? Data(contentsOf: sidecar),
                  let metadata = try? JSONDecoder().decode(StudioGenerationMetadata.self, from: data) else { continue }
            result[image.lastPathComponent] = metadata
        }
        return result
    }
}
