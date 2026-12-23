import SwiftUI
import AVKit
import Combine
import ImageIO
import UIKit
@preconcurrency import MEGASdk

/// No link, key, decrypted URL, or SDK node is persisted in the download catalog.
struct MegaGalleryItem: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let kind: String
    let fileExtension: String
    let size: Int64
    let handle: UInt64?

    static func kind(for ext: String) -> String? {
        switch ext.lowercased() {
        case "mp4", "m4v", "mov": return "video"
        case "mp3", "m4a", "aac", "wav", "aiff", "aif", "caf", "flac": return "audio"
        case "gif": return "gif"
        case "jpg", "jpeg", "png", "heic", "webp", "bmp", "tiff": return "image"
        default: return nil
        }
    }

    init?(record: DownloadRecord) {
        guard let file = record.exportURL,
              let kind = Self.kind(for: file.pathExtension) else { return nil }
        self.init(id: record.key, name: record.title, kind: kind,
                  fileExtension: file.pathExtension.lowercased(), size: record.fileSize ?? 0, handle: nil)
    }

    init(id: String, name: String, kind: String, fileExtension: String, size: Int64, handle: UInt64?) {
        self.id = id; self.name = name; self.kind = kind
        self.fileExtension = fileExtension; self.size = size; self.handle = handle
    }
}

private enum MegaGalleryFailure: LocalizedError {
    case unavailable, noFolder, noMedia, timeout, transfer, sdk(Int)
    var errorDescription: String? {
        switch self {
        case .unavailable: return "MEGA could not open this shared folder."
        case .noFolder: return "No accessible MEGA folder link was found in the post."
        case .noMedia: return "This folder has no supported video, audio or image files."
        case .timeout: return "MEGA took too long to respond. Try again."
        case .transfer: return "MEGA could not complete the download."
        case .sdk(let code):
            if code == -17 { return "MEGA transfer quota reached. Try again when quota is available." }
            if code == -11 || code == -9 || code == -14 { return "This shared folder or file is unavailable, or its key is invalid." }
            return "MEGA returned an error (\(code)). Try again."
        }
    }
}

/// Single-operation delegates are retained by MEGASdk until its completion.
/// The async streams let callbacks finish safely even after a view is dismissed.
private final class MegaGalleryRequestDelegate: NSObject, MEGARequestDelegate {
    let continuation: AsyncThrowingStream<Void, Error>.Continuation
    init(_ continuation: AsyncThrowingStream<Void, Error>.Continuation) { self.continuation = continuation }
    func onRequestFinish(_ api: MEGASdk, request: MEGARequest, error: MEGAError) {
        if error.type == .apiOk { continuation.finish() }
        else { continuation.finish(throwing: MegaGalleryFailure.sdk(Int(error.type.rawValue))) }
    }
}

private final class MegaGalleryTransferDelegate: NSObject, MEGATransferDelegate {
    let continuation: AsyncThrowingStream<Double, Error>.Continuation
    init(_ continuation: AsyncThrowingStream<Double, Error>.Continuation) { self.continuation = continuation }
    func onTransferUpdate(_ api: MEGASdk, transfer: MEGATransfer) {
        if transfer.totalBytes > 0 {
            continuation.yield(min(1, max(0, Double(transfer.transferredBytes) / Double(transfer.totalBytes))))
        }
    }
    func onTransferFinish(_ api: MEGASdk, transfer: MEGATransfer, error: MEGAError) {
        if error.type == .apiOk { continuation.yield(1); continuation.finish() }
        else { continuation.finish(throwing: MegaGalleryFailure.sdk(Int(error.type.rawValue))) }
    }
}

@MainActor
private final class MegaGalleryModel: ObservableObject {
    @Published private(set) var items: [MegaGalleryItem] = []
    @Published private(set) var folderCount = 0
    @Published private(set) var currentFolder = 0
    @Published private(set) var loading = false
    @Published private(set) var notice: String?
    @Published private(set) var downloadingID: String?
    @Published private(set) var transferProgress = 0.0
    @Published private(set) var truncated = false
    private var folders: [URL] = [] // memory only, contains the share's key
    private var sdk: MEGASdk?
    private var cancelToken: MEGACancelToken?
    private var cancelRequested = false
    private var operation = UUID()

    func load(post: Post, api: QuicktickAPIClient) async {
        guard !loading, downloadingID == nil else { return }
        let ticket = UUID()
        operation = ticket; loading = true; notice = nil
        defer { if operation == ticket { loading = false } }
        do {
            let links = try await api.archiveMegaFolderLinks(for: post)
            try Task.checkCancellation()
            guard operation == ticket else { return }
            folders = links
            folderCount = links.count
            guard !links.isEmpty else { throw MegaGalleryFailure.noFolder }
            try await openFolder(0, for: post, ticket: ticket)
        } catch {
            if operation == ticket, !Task.isCancelled { notice = (error as? MegaGalleryFailure)?.localizedDescription ?? "The linked folder could not be loaded. Try again." }
        }
    }

    func chooseFolder(_ index: Int, for post: Post) async {
        guard !loading, downloadingID == nil, folders.indices.contains(index) else { return }
        let ticket = UUID()
        operation = ticket; loading = true; notice = nil
        defer { if operation == ticket { loading = false } }
        do { try await openFolder(index, for: post, ticket: ticket) }
        catch {
            if operation == ticket, !Task.isCancelled { notice = (error as? MegaGalleryFailure)?.localizedDescription ?? "The linked folder could not be loaded. Try again." }
        }
    }

    private func request(_ start: (MegaGalleryRequestDelegate) -> Void) async throws {
        let (stream, continuation) = AsyncThrowingStream<Void, Error>.makeStream()
        let delegate = MegaGalleryRequestDelegate(continuation)
        start(delegate)
        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask { for try await _ in stream {} }
            group.addTask {
                try await Task.sleep(for: .seconds(45))
                throw MegaGalleryFailure.timeout
            }
            defer { group.cancelAll() }
            _ = try await group.next()
        }
        try Task.checkCancellation()
    }

    private func openFolder(_ index: Int, for post: Post, ticket: UUID) async throws {
        guard let group = post.linkedMediaGroupID, folders.indices.contains(index) else { throw MegaGalleryFailure.noFolder }
        // Never allow the streaming helper to listen on the local network.
        sdk?.httpServerStop()
        sdk?.logout()
        sdk = nil; items = []; truncated = false; currentFolder = index
        // MEGA no longer requires app keys. A separately configured key can
        // still be supplied by a distributing build if that changes.
        let key = Bundle.main.object(forInfoDictionaryKey: "QUICKTICK_MEGA_APP_KEY") as? String ?? ""
        guard let api = MEGASdk(appKey: key, userAgent: "QuickTick") else { throw MegaGalleryFailure.unavailable }
        sdk = api
        do {
            try await request { api.login(toFolderLink: folders[index].absoluteString, delegate: $0) }
            guard operation == ticket else { throw CancellationError() }
            try await request { api.fetchNodes(with: $0) }
            guard operation == ticket, let root = api.rootNode else { throw MegaGalleryFailure.unavailable }
            // Bound traversal and sort filenames naturally (1, 2, 10).
            var pending = [root]
            var discovered: [MegaGalleryItem] = []
            var traversed = 0
            let rootHandle = root.handle
            while let parent = pending.popLast(), traversed < 5_000, discovered.count < 250 {
                try Task.checkCancellation()
                let children = api.children(forParent: parent)
                for i in 0..<children.size {
                    guard traversed < 5_000, discovered.count < 250 else { truncated = true; break }
                    traversed += 1
                    guard let node = children.node(at: i) else { continue }
                    if node.type == .folder { pending.append(node); continue }
                    guard node.type == .file, let name = node.name,
                          let size = node.size?.int64Value, size > 0 else { continue }
                    let ext = (name as NSString).pathExtension.lowercased()
                    guard let kind = MegaGalleryItem.kind(for: ext) else { continue }
                    if ["image", "gif"].contains(kind), size > 30 * 1024 * 1024 { continue }
                    let id = "\(group):mega:\(rootHandle):\(node.handle)"
                    discovered.append(MegaGalleryItem(id: id, name: String(name.prefix(240)),
                        kind: kind, fileExtension: ext, size: size, handle: node.handle))
                }
            }
            if !pending.isEmpty { truncated = true }
            guard !discovered.isEmpty else { throw MegaGalleryFailure.noMedia }
            var started = false
            for _ in 0..<4 {
                if api.httpServerStart(true, port: Int.random(in: 49_152...65_535)) { started = true; break }
            }
            guard started, api.httpServerIsLocalOnly() else {
                api.httpServerStop(); throw MegaGalleryFailure.unavailable
            }
            api.httpServerSetRestrictedMode(1) // only SDK-created node links
            api.httpServerEnableFolderServer(false)
            guard operation == ticket else { throw CancellationError() }
            items = discovered.sorted {
                let order = $0.name.localizedStandardCompare($1.name)
                return order == .orderedSame ? $0.id < $1.id : order == .orderedAscending
            }
        } catch {
            if operation == ticket { api.httpServerStop(); api.logout(); sdk = nil }
            throw error
        }
    }

    func stream(for item: MegaGalleryItem) -> URL? {
        guard let sdk, let handle = item.handle,
              let node = sdk.node(forHandle: handle),
              let url = sdk.httpServerGetLocalLink(node),
              url.scheme == "http", let host = url.host,
              ["127.0.0.1", "localhost", "::1", "[::1]"].contains(host) else { return nil }
        return url
    }

    func download(_ item: MegaGalleryItem, post: Post, manager: DownloadManager) async {
        guard downloadingID == nil, !loading,
              let sdk, let handle = item.handle, let node = sdk.node(forHandle: handle) else { return }
        guard item.size <= 2 * 1024 * 1024 * 1024 else { notice = "Files larger than 2 GB cannot be saved yet."; return }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("quicktick-mega-" + UUID().uuidString, isDirectory: true)
        let destination = directory.appendingPathComponent("media." + item.fileExtension)
        let token = MEGACancelToken()
        cancelRequested = false; cancelToken = token; downloadingID = item.id; transferProgress = 0; notice = nil
        defer {
            cancelToken = nil; downloadingID = nil; cancelRequested = false
            try? FileManager.default.removeItem(at: directory)
        }
        do {
            let capacity = try manager.root.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
                .volumeAvailableCapacityForImportantUsage ?? Int64.max
            guard capacity > item.size else { throw APIError.server("Not enough available storage.") }
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let (stream, continuation) = AsyncThrowingStream<Double, Error>.makeStream(bufferingPolicy: .bufferingNewest(1))
            sdk.startDownloadNode(node, localPath: destination.path, fileName: nil, appData: nil,
                startFirst: true, cancelToken: token, collisionCheck: .fingerprint,
                collisionResolution: .newWithN, delegate: MegaGalleryTransferDelegate(continuation))
            for try await progress in stream { transferProgress = progress }
            try Task.checkCancellation()
            guard !cancelRequested else { throw CancellationError() }
            try await manager.saveMegaMedia(destination, item: item, for: post)
        } catch {
            let wasCancelled = cancelRequested
            token.cancel()
            if !Task.isCancelled, !wasCancelled {
                notice = (error as? LocalizedError)?.errorDescription ?? "The file could not be saved."
            }
        }
    }

    func cancelDownload() { cancelRequested = true; cancelToken?.cancel() }

    func close() {
        operation = UUID(); cancelDownload()
        sdk?.httpServerStop(); sdk?.logout(); sdk = nil
        folders = []; items = []; folderCount = 0; loading = false
    }
}

struct MegaGalleryView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let post: Post
    let offline: Bool
    @ObservedObject var manager: DownloadManager
    @StateObject private var model = MegaGalleryModel()
    @State private var selected = ""
    @State private var streams: [String: URL] = [:]
    @State private var downloadTask: Task<Void, Never>?

    private var saved: [DownloadRecord] { manager.linkedMedia(for: post) }
    private var items: [MegaGalleryItem] {
        let remote = offline ? [] : model.items
        let ids = Set(remote.map(\.id))
        return remote + saved.filter { !ids.contains($0.key) }.compactMap(MegaGalleryItem.init(record:))
    }
    private var selection: MegaGalleryItem? { items.first { $0.id == selected } }

    private func localURL(_ item: MegaGalleryItem) -> URL? {
        saved.first { $0.key == item.id }?.exportURL
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                if model.folderCount > 1, !offline {
                    Menu {
                        ForEach(0..<model.folderCount, id: \.self) { index in
                            Button("Folder \(index + 1)") {
                                streams = [:]
                                Task { await model.chooseFolder(index, for: post) }
                            }
                        }
                    } label: { Label("Folder \(model.currentFolder + 1) of \(model.folderCount)", systemImage: "folder") }
                    .disabled(model.loading || model.downloadingID != nil)
                }
                if items.isEmpty {
                    ContentUnavailableView(model.loading ? "Opening folder…" : "No media available",
                        systemImage: "folder", description: model.loading ? nil : Text("No playable or saved files are available."))
                    if !offline && !model.loading { Button("Try again") { Task { await model.load(post: post, api: store.api) } } }
                } else {
                    TabView(selection: $selected) {
                        ForEach(items) { item in
                            MegaGalleryPage(item: item, url: localURL(item) ?? streams[item.id],
                                            active: selected == item.id, audio: store.audio)
                                .tag(item.id)
                        }
                    }
                    .tabViewStyle(.page(indexDisplayMode: .never))
                    if let item = selection, let index = items.firstIndex(of: item) {
                        HStack(spacing: 16) {
                            Button { selected = items[index - 1].id } label: { Image(systemName: "chevron.left").frame(width: 44, height: 44) }
                                .disabled(index == 0).accessibilityLabel("Previous media")
                            VStack(spacing: 3) {
                                Text("\(index + 1) of \(items.count)").font(.caption).foregroundStyle(.secondary)
                                Text(item.name).font(.subheadline.weight(.semibold)).lineLimit(2)
                                    .multilineTextAlignment(.center)
                            }.frame(maxWidth: .infinity)
                            Button { selected = items[index + 1].id } label: { Image(systemName: "chevron.right").frame(width: 44, height: 44) }
                                .disabled(index + 1 >= items.count).accessibilityLabel("Next media")
                        }
                        if let url = localURL(item) {
                            ShareLink(item: url) { Label("Saved offline · Export", systemImage: "checkmark.circle") }
                                .buttonStyle(.bordered)
                        } else if model.downloadingID == item.id {
                            ProgressView(value: model.transferProgress).padding(.horizontal)
                            Button("Cancel download") { model.cancelDownload() }
                        } else if !offline {
                            Button {
                                downloadTask = Task { await model.download(item, post: post, manager: manager) }
                            } label: { Label("Download", systemImage: "arrow.down.to.line").frame(maxWidth: .infinity) }
                                .buttonStyle(.borderedProminent).padding(.horizontal)
                                .disabled(model.downloadingID != nil || item.handle == nil || model.loading)
                        }
                    }
                }
                if model.truncated { Text("Showing the first 250 supported files (up to 5,000 folder entries).").font(.caption) }
                if let notice = model.notice {
                    Text(notice).font(.caption).foregroundStyle(.orange).multilineTextAlignment(.center)
                }
            }
            .padding(.bottom, 12)
            .foregroundStyle(.white)
            .background(Color.black.ignoresSafeArea())
            .navigationTitle("Linked media")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) {
                Button("Close") { dismiss() }.disabled(model.downloadingID != nil)
            } }
            .preferredColorScheme(.dark)
        }
        .task {
            store.players.pauseAll()
            if !offline { await model.load(post: post, api: store.api) }
        }
        .onChange(of: items.map(\.id), initial: true) { _, ids in
            streams = streams.filter { ids.contains($0.key) }
            if !ids.contains(selected) {
                selected = ids.contains(post.stableID) ? post.stableID : (ids.first ?? "")
            }
            prepareSelected()
        }
        .onChange(of: selected) { _, _ in prepareSelected() }
        .onChange(of: model.loading) { _, loading in if !loading { prepareSelected() } }
        .interactiveDismissDisabled(model.downloadingID != nil)
        .onDisappear {
            downloadTask?.cancel()
            streams = [:]
            model.close()
        }
    }

    private func prepareSelected() {
        guard let item = selection, !offline, localURL(item) == nil,
              streams[item.id] == nil, let url = model.stream(for: item) else { return }
        streams[item.id] = url
    }
}

private struct MegaGalleryPage: View {
    let item: MegaGalleryItem
    let url: URL?
    let active: Bool
    @ObservedObject var audio: BackgroundAudioPlayer
    @State private var player: AVPlayer?
    @State private var localImage: UIImage?
    @State private var failed = false
    @State private var retry = 0
    private var taskID: String { "\(active):\(url?.absoluteString ?? ""):\(retry)" }

    var body: some View {
        ZStack {
            Color.black
            if active, let url {
                if item.kind == "video" || item.kind == "audio" {
                    if let player { VideoPlayer(player: player) }
                    else { Image(systemName: item.kind == "audio" ? "waveform" : "play.rectangle").font(.system(size: 44)) }
                } else if url.isFileURL, item.kind == "gif" {
                    AnimatedGIFSurface(url: url, playing: active, naturalAspect: true)
                } else if url.isFileURL {
                    if let localImage { Image(uiImage: localImage).resizable().scaledToFit() }
                } else {
                    AsyncImage(url: url) { phase in
                        switch phase {
                        case .success(let image): image.resizable().scaledToFit()
                        case .failure: Image(systemName: "photo.badge.exclamationmark")
                        default: Image(systemName: "photo")
                        }
                    }
                }
            } else { Image(systemName: item.kind == "audio" ? "waveform" : "rectangle.stack").font(.system(size: 44)) }
            if failed {
                Button("Retry playback") { retry += 1 }
                    .buttonStyle(.borderedProminent)
            }
        }
        .task(id: taskID) {
            player?.pause(); player = nil; localImage = nil; failed = false
            guard active, let url else { return }
            if item.kind == "video" || item.kind == "audio" {
                let p = AVPlayer(url: url)
                p.automaticallyWaitsToMinimizeStalling = !url.isFileURL
                p.volume = audio.isPlaying ? 0.25 : 1
                player = p; p.play()
                var prior = -1.0, stalled = 0
                while !Task.isCancelled {
                    do { try await Task.sleep(for: .seconds(1)) } catch { break }
                    if p.currentItem?.status == .failed { failed = true; p.pause(); break }
                    let position = p.currentTime().seconds
                    if p.timeControlStatus == .waitingToPlayAtSpecifiedRate && abs(position - prior) < 0.05 {
                        stalled += 1
                    } else { stalled = 0 }
                    if stalled >= 20 { failed = true; p.pause(); break }
                    prior = position
                }
                p.pause()
            } else if url.isFileURL, item.kind != "gif" {
                if let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                   let image = CGImageSourceCreateThumbnailAtIndex(source, 0,
                        [kCGImageSourceCreateThumbnailFromImageAlways: true,
                         kCGImageSourceCreateThumbnailWithTransform: true,
                         kCGImageSourceThumbnailMaxPixelSize: 1600] as CFDictionary) {
                    localImage = UIImage(cgImage: image)
                } else { failed = true }
            }
        }
        .onChange(of: audio.isPlaying) { _, playing in player?.volume = playing ? 0.25 : 1 }
        .onDisappear { player?.pause(); player = nil }
    }
}
