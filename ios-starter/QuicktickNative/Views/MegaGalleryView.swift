import SwiftUI
import AVKit
import Combine
import ImageIO
import UIKit
import ObjectiveC
import os
@preconcurrency import MEGASdk

/// No link, key, decrypted URL, or SDK node is persisted in the download catalog.
struct MegaGalleryItem: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let kind: String
    let fileExtension: String
    let size: Int64
    let handle: UInt64?

    // SDK distinguishes a share/cloud root from an ordinary folder.
    // Both are containers. Incoming and rubbish roots are not part of an
    // authorized folder-link subtree and must not be traversed.
    static func isTraversalContainer(_ rawType: Int) -> Bool {
        rawType == MEGANodeType.folder.rawValue || rawType == MEGANodeType.root.rawValue
    }

    static func kind(for ext: String) -> String? {
        switch ext.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "mp4", "m4v", "mov", "3gp", "3g2", "mpg", "mpeg", "ts", "webm", "mkv", "avi": return "video"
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

/// Bounded breadth-first worklist. A limit includes queued and visited nodes,
/// so even very wide shares cannot allocate an unlimited node array.
struct MegaScanQueue<Element> {
    private var entries: [Element]
    private var offset = 0
    let limit: Int

    init(root: Element, limit: Int = 5_000) {
        entries = [root]; self.limit = max(1, limit)
    }

    var remainingCapacity: Int { max(0, limit - entries.count) }
    var hasPending: Bool { offset < entries.count }

    mutating func next() -> Element? {
        guard hasPending else { return nil }
        defer { offset += 1 }
        return entries[offset]
    }

    @discardableResult mutating func append(_ item: Element) -> Bool {
        guard remainingCapacity > 0 else { return false }
        entries.append(item); return true
    }
}

/// Counts only the user-authorized subtree. No names, handles, URLs or keys
/// enter diagnostics; incomplete scans cannot masquerade as empty folders.
struct MegaFolderScanReport: Equatable, Sendable {
    var visited = 0
    var folders = 0
    var files = 0
    var unreadable = 0
    var unsupported = 0
    var limited = 0
    var truncated = false

    mutating func media(name: String?, size: Int64?, decrypted: Bool) -> (kind: String, ext: String)? {
        files += 1
        guard decrypted, let name, !name.isEmpty, let size, size > 0 else {
            unreadable += 1; return nil
        }
        let ext = (name.trimmingCharacters(in: .whitespacesAndNewlines) as NSString).pathExtension.lowercased()
        guard let kind = MegaGalleryItem.kind(for: ext) else { unsupported += 1; return nil }
        if ["image", "gif"].contains(kind), size > 30 * 1024 * 1024 {
            limited += 1; return nil
        }
        return (kind, ext)
    }

    var emptyMessage: String {
        if truncated { return "The shared folder scan reached its safety limit before finding playable files." }
        if unreadable > 0 { return "MEGA returned \(files) file(s); \(unreadable) entries could not be read or decrypted. Check the share key and try again." }
        if files == 0 { return "MEGA returned no visible files (\(folders) folder(s) scanned). Verify the share in MEGA." }
        return "Found \(files) file(s), but none meet playback requirements (\(unsupported) unsupported, \(limited) above size limits)."
    }
}

enum MegaGalleryFailure: LocalizedError {
    case unavailable, noFolder, noMedia(MegaFolderScanReport), invalidDecryptionKey, streamingUnavailable, timeout, transfer, sdk(Int)
    // MEGA reports an invalid folder key through the FETCH_NODES flag even
    // when its error code is API_OK (megaapi_impl.cpp, fetchnodes_result).
    static func validateFolderFetch(invalidKey: Bool) throws {
        if invalidKey { throw Self.invalidDecryptionKey }
    }

    var errorDescription: String? {
        switch self {
        case .unavailable: return "MEGA could not open this share."
        case .noFolder: return "No complete MEGA share link was found."
        case .noMedia(let report): return report.emptyMessage
        case .invalidDecryptionKey: return "The MEGA folder decryption key is invalid. Verify the complete share link."
        case .streamingUnavailable: return "MEGA found the media, but could not start its local streaming server."
        case .timeout: return "MEGA took too long to respond. Try again."
        case .transfer: return "MEGA could not complete the download."
        case .sdk(let code):
            if code == -17 { return "MEGA transfer quota reached. Try again when quota is available." }
            if code == -22 { return "MEGA rejected this SDK request (−22). Check for a QuickTick update." }
            if code == -13 { return "The MEGA share link is incomplete or its decryption key is missing." }
            if code == -14 { return "The MEGA share could not be decrypted. Verify its key." }
            if code == -9 || code == -8 { return "The MEGA share was removed or expired." }
            if code == -11 { return "MEGA denied access to this share." }
            if code == -2 { return "MEGA rejected the share link or its key." }
            return "MEGA returned an error (\(code)). Try again."
        }
    }
}

/// Single-operation delegates are retained by MEGASdk until its completion.
/// The async streams let callbacks finish safely even after a view is dismissed.
private final class MegaGalleryRequestDelegate: NSObject, MEGARequestDelegate {
    let continuation: AsyncThrowingStream<Void, Error>.Continuation
    let validatesFolderKey: Bool
    init(_ continuation: AsyncThrowingStream<Void, Error>.Continuation, validatesFolderKey: Bool) {
        self.continuation = continuation; self.validatesFolderKey = validatesFolderKey
    }
    func onRequestFinish(_ api: MEGASdk, request: MEGARequest, error: MEGAError) {
        guard error.type == .apiOk else {
            continuation.finish(throwing: MegaGalleryFailure.sdk(Int(error.type.rawValue))); return
        }
        do {
            if validatesFolderKey { try MegaGalleryFailure.validateFolderFetch(invalidKey: request.flag) }
            continuation.finish()
        } catch { continuation.finish(throwing: error) }
    }
}

// The SDK's publicNode property returns an owned node. It is handed off
// once from the callback queue and subsequently used only by the main actor.
private struct MegaPublicNode: @unchecked Sendable { let node: MEGANode }

private final class MegaPublicNodeDelegate: NSObject, MEGARequestDelegate {
    let continuation: AsyncThrowingStream<MegaPublicNode, Error>.Continuation
    init(_ continuation: AsyncThrowingStream<MegaPublicNode, Error>.Continuation) { self.continuation = continuation }
    func onRequestFinish(_ api: MEGASdk, request: MEGARequest, error: MEGAError) {
        guard error.type == .apiOk else {
            continuation.finish(throwing: MegaGalleryFailure.sdk(Int(error.type.rawValue))); return
        }
        guard let node = request.publicNode else {
            continuation.finish(throwing: MegaGalleryFailure.unavailable); return
        }
        continuation.yield(MegaPublicNode(node: node))
        continuation.finish()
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

/// The pinned MegaApi (8775533) ignores appKey, but the iOS binding
/// still takes a nonoptional NSString. A writable database path matters:
/// getChildren_internal returns an empty list without a node table.
final class MegaSessionDirectory {
    let url: URL
    @MainActor private static var lifetimeKey: UInt8 = 0

    private static let root: URL = {
        let manager = FileManager.default
        let folder = manager.temporaryDirectory.appendingPathComponent("QuickTickMegaSessions", isDirectory: true)
        // Runs once before the first session. Drop leftovers from an interrupted launch.
        try? manager.removeItem(at: folder)
        return folder
    }()

    init() throws {
        url = Self.root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true,
            attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
    }

    @MainActor func makeSDK() throws -> MEGASdk {
        guard let api = MEGASdk(appKey: "", userAgent: "QuickTick", basePath: url.path) else {
            throw MegaGalleryFailure.unavailable
        }
        // Retain the directory through outstanding SDK callbacks and database shutdown.
        objc_setAssociatedObject(api, &Self.lifetimeKey, self, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        return api
    }

    deinit { try? FileManager.default.removeItem(at: url) }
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
    private var folders: [MegaShareLink] = [] // memory only, contains the share's key
    private var sdk: MEGASdk?
    private var publicNode: MEGANode?
    private var cancelToken: MEGACancelToken?
    private var cancelRequested = false
    private var operation = UUID()

    func load(post: Post, api: QuicktickAPIClient, allowListing: Bool = false) async {
        guard !loading, downloadingID == nil else { return }
        let ticket = UUID()
        operation = ticket; loading = true; notice = nil
        defer { if operation == ticket { loading = false } }
        do {
            let links: [MegaShareLink]
            if allowListing, let known = RecentMegaLinks.shared.take(post.linkedMediaGroupID) {
                links = known
            } else {
                links = try await api.archiveMegaShareLinks(for: post)
            }
            try Task.checkCancellation()
            guard operation == ticket else { return }
            folders = links
            folderCount = links.count
            guard !links.isEmpty else { throw MegaGalleryFailure.noFolder }
            // Some posts list an empty or non-media share before their media.
            // Only continue on a successfully enumerated but unsupported share.
            var lastEmpty: MegaGalleryFailure?
            for index in links.indices {
                try Task.checkCancellation()
                do {
                    try await openFolder(index, for: post, ticket: ticket)
                    return
                } catch let failure as MegaGalleryFailure {
                    if case .noMedia = failure { lastEmpty = failure }
                    else { throw failure }
                }
            }
            throw lastEmpty ?? MegaGalleryFailure.noMedia(MegaFolderScanReport())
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

    private func request(validatesFolderKey: Bool = false, _ start: (MegaGalleryRequestDelegate) -> Void) async throws {
        let (stream, continuation) = AsyncThrowingStream<Void, Error>.makeStream()
        let delegate = MegaGalleryRequestDelegate(continuation, validatesFolderKey: validatesFolderKey)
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

    private func resolvePublicNode(_ link: MegaShareLink, api: MEGASdk) async throws -> MEGANode {
        let (stream, continuation) = AsyncThrowingStream<MegaPublicNode, Error>.makeStream()
        api.publicNode(forMegaFileLink: link.url.absoluteString, delegate: MegaPublicNodeDelegate(continuation))
        let result = try await withThrowingTaskGroup(of: MegaPublicNode.self) { group in
            group.addTask {
                for try await node in stream { return node }
                throw MegaGalleryFailure.unavailable
            }
            group.addTask {
                try await Task.sleep(for: .seconds(45))
                throw MegaGalleryFailure.timeout
            }
            defer { group.cancelAll() }
            guard let node = try await group.next() else { throw MegaGalleryFailure.unavailable }
            return node
        }
        try Task.checkCancellation()
        return result.node
    }

    private func item(_ node: MEGANode, group: String, rootHandle: UInt64,
                      report: inout MegaFolderScanReport, publicFile: Bool = false) -> MegaGalleryItem? {
        guard node.type == .file else { return nil }
        let size = node.size?.int64Value
        guard let media = report.media(name: node.name, size: size, decrypted: publicFile || node.isNodeKeyDecrypted()),
              let name = node.name, let size else { return nil }
        return MegaGalleryItem(id: "\(group):mega:\(rootHandle):\(node.handle)",
            name: String(name.prefix(240)), kind: media.kind, fileExtension: media.ext, size: size, handle: node.handle)
    }

    /// Breadth-first traversal keeps direct files ahead of large nested trees.
    /// Resolve each folder handle in this SDK session before asking for children.
    private func scan(_ selected: MEGANode, root: MEGANode, group: String, api: MEGASdk,
                      ticket: UUID) async throws -> ([MegaGalleryItem], MegaFolderScanReport) {
        var queue = MegaScanQueue(root: selected)
        var seen = Set<UInt64>()
        var found: [MegaGalleryItem] = []
        var report = MegaFolderScanReport()
        while report.visited < 5_000, found.count < 250, let node = queue.next() {
            try Task.checkCancellation()
            guard operation == ticket else { throw CancellationError() }
            guard seen.insert(node.handle).inserted else { continue }
            report.visited += 1
            if MegaGalleryItem.isTraversalContainer(node.type.rawValue) {
                report.folders += 1
                let fresh = api.node(forHandle: node.handle) ?? node
                let children = api.children(forParent: fresh)
                let count = min(children.size, queue.remainingCapacity)
                if count < children.size { report.truncated = true }
                if count > 0 {
                    for index in 0..<count {
                        if index > 0 && index.isMultiple(of: 64) {
                            await Task.yield()
                            try Task.checkCancellation()
                            guard operation == ticket else { throw CancellationError() }
                        }
                        if let child = children.node(at: index) { queue.append(child) }
                        else { report.unreadable += 1 }
                    }
                }
            } else if node.type == .file {
                if let media = item(node, group: group, rootHandle: root.handle, report: &report) {
                    found.append(media)
                    // Publish the first clip without waiting on nested folders.
                    // Its stable ID keeps the player alive when the list grows.
                    if items.isEmpty, media.kind == "video", queue.hasPending {
                        items = [media]
                        await Task.yield()
                    }
                }
            }
            if report.visited % 64 == 0 { await Task.yield() }
        }
        if queue.hasPending { report.truncated = true }
        return (found, report)
    }

    private func selectedRoot(_ link: MegaShareLink, root: MEGANode, api: MEGASdk) async throws -> MEGANode {
        guard let handle = link.selectedHandle, let kind = link.selectedKind else { return root }
        var pending = [root]
        var traversed = 0
        while let node = pending.popLast(), traversed < 5_000 {
            traversed += 1
            if node.base64Handle == handle {
                guard (kind == .file && node.type == .file) || (kind == .folder && MegaGalleryItem.isTraversalContainer(node.type.rawValue)) else {
                    throw MegaGalleryFailure.unavailable
                }
                return node
            }
            if MegaGalleryItem.isTraversalContainer(node.type.rawValue) {
                let children = api.children(forParent: node)
                let count = min(children.size, 5_000 - traversed - pending.count)
                if count > 0 {
                    for index in 0..<count {
                        if let child = children.node(at: index) { pending.append(child) }
                    }
                }
            }
            if traversed % 64 == 0 { try Task.checkCancellation(); await Task.yield() }
        }
        // Never silently expand a link limited to a child to all root files.
        throw MegaGalleryFailure.unavailable
    }

    private func openFolder(_ index: Int, for post: Post, ticket: UUID) async throws {
        guard let group = post.linkedMediaGroupID, folders.indices.contains(index) else { throw MegaGalleryFailure.noFolder }
        // Never allow the streaming helper to listen on the local network.
        sdk?.httpServerStop()
        sdk?.logout()
        sdk = nil; publicNode = nil; items = []; truncated = false; currentFolder = index
        let api = try MegaSessionDirectory().makeSDK()
        sdk = api
        do {
            let link = folders[index]
            var discovered: [MegaGalleryItem] = []
            var report = MegaFolderScanReport()
            if link.kind == .file {
                let node = try await resolvePublicNode(link, api: api)
                guard operation == ticket else { throw CancellationError() }
                publicNode = node
                report.visited = 1
                if let media = item(node, group: group, rootHandle: node.handle, report: &report, publicFile: true) { discovered.append(media) }
            } else {
                try await request { api.login(toFolderLink: link.url.absoluteString, delegate: $0) }
                guard operation == ticket else { throw CancellationError() }
                // A successful callback alone is not evidence that the link key is valid.
                // On an empty first snapshot, retry once, on this same authorized session.
                for attempt in 0..<2 {
                    try await request(validatesFolderKey: true) { api.fetchNodes(with: $0) }
                    guard operation == ticket, let root = api.rootNode else { throw MegaGalleryFailure.unavailable }
                    guard MegaGalleryItem.isTraversalContainer(root.type.rawValue) else {
                        throw MegaGalleryFailure.unavailable
                    }
                    let selected = try await selectedRoot(link, root: root, api: api)
                    guard operation == ticket else { throw CancellationError() }
                    (discovered, report) = try await scan(selected, root: root, group: group, api: api, ticket: ticket)
                    if !discovered.isEmpty || report.files > 0 || report.truncated || attempt == 1 { break }
                    try await Task.sleep(for: .milliseconds(400))
                }
            }
            truncated = report.truncated
            Logger(subsystem: "QuickTick", category: "MegaDiscovery").info(
                "visited=\(report.visited, privacy: .public) folders=\(report.folders, privacy: .public) files=\(report.files, privacy: .public) supported=\(discovered.count, privacy: .public) unreadable=\(report.unreadable, privacy: .public) unsupported=\(report.unsupported, privacy: .public) limited=\(report.limited, privacy: .public) truncated=\(report.truncated, privacy: .public)")
            guard !discovered.isEmpty else { throw MegaGalleryFailure.noMedia(report) }
            if !ensureLocalServer(api) {
                // Discovery succeeded even if the HTTP proxy did not. Keep
                // the file list so authorized transfers can still be saved.
                notice = MegaGalleryFailure.streamingUnavailable.localizedDescription
            }
            guard operation == ticket else { throw CancellationError() }
            let firstClip = items.first?.id ?? discovered.first(where: { $0.kind == "video" })?.id
            items = discovered.sorted {
                if $0.id != $1.id {
                    if $0.id == firstClip { return true }
                    if $1.id == firstClip { return false }
                }
                let order = $0.name.localizedStandardCompare($1.name)
                return order == .orderedSame ? $0.id < $1.id : order == .orderedAscending
            }
        } catch {
            if operation == ticket { api.httpServerStop(); api.logout(); sdk = nil; publicNode = nil; items = [] }
            throw error
        }
    }

    private func ensureLocalServer(_ api: MEGASdk) -> Bool {
        if api.httpServerIsRunning() > 0, api.httpServerIsLocalOnly() { return true }
        api.httpServerStop()
        for _ in 0..<4 {
            if api.httpServerStart(true, port: Int.random(in: 49_152...65_535)), api.httpServerIsLocalOnly() {
                api.httpServerSetRestrictedMode(1)
                api.httpServerEnableFolderServer(false)
                api.httpServerEnableFileServer(true)
                return true
            }
            api.httpServerStop()
        }
        return false
    }

    func stream(for item: MegaGalleryItem) -> URL? {
        guard let sdk else { return nil }
        guard ensureLocalServer(sdk) else {
            notice = MegaGalleryFailure.streamingUnavailable.localizedDescription; return nil
        }
        if notice == MegaGalleryFailure.streamingUnavailable.localizedDescription { notice = nil }
        guard let handle = item.handle,
              let node = publicNode?.handle == handle ? publicNode : sdk.node(forHandle: handle),
              let url = sdk.httpServerGetLocalLink(node),
              url.scheme == "http", let host = url.host,
              ["127.0.0.1", "localhost", "::1", "[::1]"].contains(host) else { return nil }
        return url
    }

    func download(_ item: MegaGalleryItem, post: Post, manager: DownloadManager) async {
        guard downloadingID == nil, !loading,
              let sdk, let handle = item.handle,
              let node = publicNode?.handle == handle ? publicNode : sdk.node(forHandle: handle) else { return }
        guard item.size <= 2 * 1024 * 1024 * 1024 else { notice = "Files larger than 2 GB cannot be saved yet."; return }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("quicktick-mega-" + UUID().uuidString, isDirectory: true)
        let destination = directory.appendingPathComponent("media." + item.fileExtension)
        let token = MEGACancelToken()
        cancelRequested = false; cancelToken = token; downloadingID = item.id; transferProgress = 0; notice = nil
        defer {
            cancelToken = nil; downloadingID = nil; cancelRequested = false
            if closeAfterTransfer { close() }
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

    private var closeAfterTransfer = false
    func enteredGallery() { closeAfterTransfer = false }

    func leaveGallery() {
        if downloadingID == nil { close() }
        else {
            // Scrolling away stops streaming, but a requested SDK file
            // transfer keeps its session until verification finishes.
            closeAfterTransfer = true
            sdk?.httpServerStop()
        }
    }

    func close() {
        operation = UUID(); cancelDownload()
        sdk?.httpServerStop(); sdk?.logout(); sdk = nil; publicNode = nil
        folders = []; items = []; folderCount = 0; loading = false
        notice = nil; truncated = false
    }
}

enum MegaGalleryStep {
    static func destination(index: Int, count: Int, translation: CGSize) -> Int? {
        guard index >= 0, index < count, abs(translation.width) >= 42,
              abs(translation.width) > abs(translation.height) * 1.4 else { return nil }
        let next = index + (translation.width < 0 ? 1 : -1)
        return next >= 0 && next < count ? next : nil
    }
}

struct MegaGalleryView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let post: Post
    let offline: Bool
    @ObservedObject var manager: DownloadManager
    var inline = false
    var active = true
    var autoplay = true
    var inlineViewport: CGSize? = nil
    var inlinePreviewSize: CGSize? = nil
    @StateObject private var model = MegaGalleryModel()
    @State private var selected = ""
    @State private var streams: [String: URL] = [:]
    @State private var videoSizes: [String: CGSize] = [:]
    @State private var expanded = false
    @State private var expandedPlayer: AVPlayer?
    @State private var expandedWasPlaying = false
    private var galleryActive: Bool { active || expanded }
    private var canvasSize: CGSize? {
        guard inline, let viewport = inlineViewport else { return nil }
        if let selection, let native = videoSizes[selection.id],
           let fit = VideoCardGeometry.fit(native, inside: viewport) { return fit }
        return inlinePreviewSize ?? VideoCardGeometry.fit(CGSize(width: 16, height: 9), inside: viewport)
    }

    private var saved: [DownloadRecord] { manager.linkedMedia(for: post) }
    private var items: [MegaGalleryItem] {
        if inline && !galleryActive { return [] }
        let remote = offline ? [] : model.items
        let local = saved
        guard !local.isEmpty else { return remote }
        let ids = Set(remote.map(\.id))
        return remote + local.filter { !ids.contains($0.key) }.compactMap(MegaGalleryItem.init(record:))
    }
    private var selection: MegaGalleryItem? { items.first { $0.id == selected } }

    private func localURL(_ item: MegaGalleryItem) -> URL? {
        saved.first { $0.key == item.id }?.exportURL
    }

    var body: some View {
        Group {
            if inline { galleryContent }
            else {
                NavigationStack {
                    galleryContent
                        .navigationTitle("Linked media")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar { ToolbarItem(placement: .cancellationAction) {
                            Button("Close") { dismiss() }.disabled(model.downloadingID != nil)
                        } }
                }
            }
        }
        .preferredColorScheme(.dark)
        .fullScreenCover(isPresented: $expanded, onDismiss: { expandedPlayer = nil }) {
            if let expandedPlayer {
                VideoPlayer(player: expandedPlayer).ignoresSafeArea()
                    .onAppear { if expandedWasPlaying { expandedPlayer.play() } }
                    .background(.black)
                    .overlay(alignment: .topTrailing) {
                        Button { expanded = false } label: {
                            Image(systemName: "xmark").font(.title2.weight(.semibold))
                                .frame(width: 48, height: 48).shadow(color: .black, radius: 3)
                        }.buttonStyle(.plain).padding(12).accessibilityLabel("Close full screen video")
                    }
            }
        }
        .task(id: galleryActive) {
            if !galleryActive {
                clearPreparedMedia()
                model.leaveGallery()
                return
            }
            model.enteredGallery()
            if !inline { store.players.pauseAll() }
            if inline {
                do { try await Task.sleep(for: .milliseconds(55)) } catch { return }
            }
            if !offline && model.items.isEmpty { await model.load(post: post, api: store.api, allowListing: true) }
            prepareSelected()
        }
        .onChange(of: items.map(\.id), initial: true) { _, ids in
            streams = streams.filter { ids.contains($0.key) }
            videoSizes = videoSizes.filter { ids.contains($0.key) }
            if !ids.contains(selected) {
                selected = ids.contains(post.stableID) ? post.stableID : (ids.first ?? "")
            }
            prepareSelected()
        }
        .onChange(of: selected) { _, _ in prepareSelected() }
        .onChange(of: model.loading) { _, loading in if !loading { prepareSelected() } }
        .onChange(of: model.downloadingID) { _, id in
            if id == nil, !galleryActive { clearPreparedMedia(); model.close() }
        }
        .interactiveDismissDisabled(model.downloadingID != nil)
        .onDisappear {
            // Presenting fullscreen reuses this player and its SDK session.
            guard !expanded else { return }
            clearPreparedMedia()
            model.leaveGallery()
        }
    }

    private var galleryContent: some View {
        VStack(spacing: inline ? 0 : 12) {
                if model.folderCount > 1, !offline {
                    Menu {
                        ForEach(0..<model.folderCount, id: \.self) { index in
                            Button("Share \(index + 1)") {
                                clearPreparedMedia()
                                Task { await model.chooseFolder(index, for: post) }
                            }
                        }
                    } label: { Label("Share \(model.currentFolder + 1) of \(model.folderCount)", systemImage: "link") }
                    .disabled(model.loading || model.downloadingID != nil)
                }
                if items.isEmpty || (inline && !galleryActive) {
                    if inline {
                        ZStack {
                            if !post.previewImageURLs.isEmpty { PosterView(post: post) { _ in } }
                            else { Color.black.overlay { Image(systemName: "folder").font(.largeTitle).foregroundStyle(.secondary) } }
                            if active, !model.loading, model.notice != nil {
                                Button("Retry linked media") { Task { await model.load(post: post, api: store.api) } }
                                    .buttonStyle(.borderedProminent)
                            }
                        }.frame(width: canvasSize?.width, height: canvasSize?.height)
                    } else {
                        ContentUnavailableView(model.loading ? "Opening shared media…" : "No media available",
                            systemImage: "folder", description: model.loading ? nil : Text("No playable or saved files are available."))
                        if !offline && !model.loading { Button("Try again") { Task { await model.load(post: post, api: store.api) } } }
                    }
                } else {
                    // Mount one page regardless of the number of files in the share.
                    ZStack {
                        Color.black
                        if let item = selection { galleryPage(item).id(item.id) }
                    }
                    .contentShape(Rectangle())
                    .simultaneousGesture(DragGesture(minimumDistance: 18).onEnded { value in
                        let list = items
                        guard let index = list.firstIndex(where: { $0.id == selected }),
                              let target = MegaGalleryStep.destination(index: index, count: list.count,
                                                                      translation: value.translation) else { return }
                        selected = list[target].id
                    })
                    .frame(width: canvasSize?.width, height: canvasSize?.height)
                    .overlay { galleryArrows }
                    .overlay(alignment: .bottom) {
                        if inline {
                            LinearGradient(colors: [.clear, .black.opacity(0.42)],
                                           startPoint: .top, endPoint: .bottom)
                                .frame(height: 62).allowsHitTesting(false)
                            galleryFooter
                        }
                    }
                    if !inline { galleryFooter }
                }
                if model.truncated { Text("Only part of the folder was scanned (up to 250 media files and 5,000 entries).").font(.caption) }
                if let notice = model.notice {
                    Text(notice).font(.caption).foregroundStyle(.orange).multilineTextAlignment(.center)
                }
            }
        .padding(.bottom, inline ? 0 : 12)
        .foregroundStyle(.white)
        .background(Color.black)
    }

    private func clearPreparedMedia() {
        streams = [:]
    }

    private func retryStream(_ item: MegaGalleryItem) {
        streams.removeValue(forKey: item.id)
        prepareSelected()
    }

    private func prepareSelected() {
        guard galleryActive, !offline, let item = selection else { return }
        guard localURL(item) == nil else { streams = [:]; return }
        guard streams[item.id] == nil else { return }
        // Only grant the loopback server the currently selected file.
        if let url = model.stream(for: item) { streams = [item.id: url] }
        else { streams = [:] }
    }

    @ViewBuilder private func galleryPage(_ item: MegaGalleryItem) -> some View {
        if galleryActive, selected == item.id {
            MegaGalleryPage(item: item, previewPost: post, url: localURL(item) ?? streams[item.id],
                            audio: store.audio, autoplay: autoplay, loading: model.loading, inline: inline,
                            expanded: expanded, onRetry: { retryStream(item) },
                            onSize: { size in
                                guard let viewport = inlineViewport,
                                      VideoCardGeometry.fit(size, inside: viewport) != nil else { return }
                                if videoSizes[item.id] != size { videoSizes[item.id] = size }
                            }, onExpand: { player in
                                expandedWasPlaying = player.timeControlStatus != .paused
                                expandedPlayer = player
                                expanded = true
                            })
        } else {
            Color.black
        }
    }

    @ViewBuilder private var galleryArrows: some View {
        let list = items
        if list.count > 1, let index = list.firstIndex(where: { $0.id == selected }) {
            HStack {
                if index > 0 { galleryArrow(list[index - 1].id, previous: true) }
                Spacer()
                if index + 1 < list.count { galleryArrow(list[index + 1].id, previous: false) }
            }
            .padding(.horizontal, 4)
        }
    }

    private func galleryArrow(_ id: String, previous: Bool) -> some View {
        Button { selected = id } label: {
            Image(systemName: previous ? "chevron.left" : "chevron.right")
                .font(.title3.weight(.semibold))
                .foregroundStyle(.white.opacity(0.84))
                .shadow(color: .black, radius: 3, y: 1)
                .frame(width: 48, height: 52).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(previous ? "Previous media" : "Next media")
    }

    @ViewBuilder private var galleryFooter: some View {
        if let item = selection, let index = items.firstIndex(of: item) {
            HStack(spacing: 10) {
                if items.count > 1 {
                    Text("\(index + 1) / \(items.count)").monospacedDigit().font(.caption.weight(.semibold))
                }
                if !inline { Text(item.name).font(.caption).lineLimit(1) }
                Spacer()
                if let url = localURL(item) {
                    ShareLink(item: url) { Image(systemName: "square.and.arrow.up").frame(width: 44, height: 44) }
                        .accessibilityLabel("Saved offline · Export")
                } else if model.downloadingID == item.id {
                    ProgressView(value: model.transferProgress).frame(maxWidth: 100)
                    Button("Cancel") { model.cancelDownload() }.frame(height: 44)
                } else if !offline {
                    Button {
                        Task { [model, post, manager] in await model.download(item, post: post, manager: manager) }
                    } label: {
                        Image(systemName: "arrow.down.to.line").frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("Download selected media")
                    .disabled(model.downloadingID != nil || item.handle == nil || model.loading)
                }
            }
            .padding(.leading, 14).padding(.trailing, inline && item.kind == "video" ? 58 : 6)
            .foregroundStyle(.white).shadow(color: .black, radius: 3)
            .buttonStyle(.plain)
        }
    }

}

private struct MegaGalleryPage: View {
    @EnvironmentObject private var store: AppStore
    let item: MegaGalleryItem
    let previewPost: Post
    let url: URL?
    @ObservedObject var audio: BackgroundAudioPlayer
    let autoplay: Bool
    let loading: Bool
    let inline: Bool
    let expanded: Bool
    let onRetry: () -> Void
    let onSize: (CGSize) -> Void
    let onExpand: (AVPlayer) -> Void
    @State private var player: AVPlayer?
    @State private var videoReady = false
    @State private var fullscreenActive = false
    @State private var wantsPlayback = false
    @State private var localImage: UIImage?
    @State private var failed = false
    @State private var retry = 0
    private var taskID: String { "\(item.id):\(url?.absoluteString ?? ""):\(retry)" }

    private func inlineVideo(_ player: AVPlayer) -> some View {
        NativePlayerSurface(player: player, fill: false, ready: $videoReady)
            .opacity(videoReady ? 1 : 0)
            .contentShape(Rectangle())
            .onTapGesture {
                if videoReady { onExpand(player) }
                else { wantsPlayback = true; player.play() }
            }
            .overlay(alignment: .topTrailing) {
                if videoReady {
                    Button { onExpand(player) } label: {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .font(.headline).frame(width: 44, height: 44)
                            .shadow(color: .black, radius: 3)
                    }.buttonStyle(.plain).padding(8).accessibilityLabel("Open linked video full screen")
                }
            }
            .overlay(alignment: .bottomTrailing) {
                Button {
                    wantsPlayback.toggle()
                    if wantsPlayback { player.play() } else { player.pause() }
                } label: {
                    Image(systemName: wantsPlayback ? "pause.fill" : "play.fill")
                        .font(.headline).frame(width: 44, height: 44)
                        .shadow(color: .black, radius: 3)
                }.buttonStyle(.plain).padding(8)
                    .accessibilityLabel(wantsPlayback ? "Pause linked video" : "Play linked video")
            }
    }

    var body: some View {
        ZStack {
            Color.black
            if inline, item.kind == "video", !videoReady, !previewPost.previewImageURLs.isEmpty {
                PosterView(post: previewPost) { _ in }
            }
            if let url {
                if item.kind == "video" || item.kind == "audio" {
                    if let player {
                        if inline, item.kind == "video" {
                            if !expanded { inlineVideo(player) }
                        } else { VideoPlayer(player: player) }
                    } else { Image(systemName: item.kind == "audio" ? "waveform" : "play.rectangle").font(.system(size: 44)) }
                } else if url.isFileURL, item.kind == "gif" {
                    AnimatedGIFSurface(url: url, playing: true, naturalAspect: true)
                } else if url.isFileURL {
                    if let localImage { Image(uiImage: localImage).resizable().scaledToFit() }
                } else {
                    AsyncImage(url: url) { phase in
                        switch phase {
                        case .success(let image): image.resizable().scaledToFit()
                        case .failure:
                            Button("Retry image", systemImage: "arrow.clockwise") { onRetry(); retry += 1 }
                                .buttonStyle(.borderedProminent)
                        default: Image(systemName: "photo")
                        }
                    }.id(retry)
                }
            } else { Image(systemName: item.kind == "audio" ? "waveform" : "rectangle.stack").font(.system(size: 44)) }
            if !loading, (url == nil || failed) {
                VStack(spacing: 8) {
                    if failed {
                        Text("Playback could not start or advance. Retry the stream or check whether iOS supports this file's codec.")
                            .font(.caption).multilineTextAlignment(.center)
                    } else {
                        Text("MEGA did not provide a playable local stream.").font(.caption)
                    }
                    Button("Retry media") { onRetry(); retry += 1 }
                        .buttonStyle(.borderedProminent)
                }.padding(12).background(.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 12))
            }
        }
        .task(id: taskID) {
            player?.pause(); player = nil; localImage = nil; failed = false
            videoReady = false; wantsPlayback = autoplay
            guard let url else { return }
            if item.kind == "video" || item.kind == "audio" {
                if !url.isFileURL {
                    do { try await Task.sleep(for: .milliseconds(65)) } catch { return }
                }
                guard !Task.isCancelled else { return }
                let mediaItem = AVPlayerItem(url: url)
                mediaItem.preferredForwardBufferDuration = url.isFileURL ? 0 : 8
                let p = AVPlayer(playerItem: mediaItem)
                p.automaticallyWaitsToMinimizeStalling = !url.isFileURL
                p.isMuted = item.kind == "video" && store.muted
                p.volume = item.kind == "video" && audio.isPlaying ? 0.25 : 1
                player = p
                if autoplay && wantsPlayback { p.play() }
                var prior = -1.0, stalled = 0
                var bufferedEnd = 0.0
                while !Task.isCancelled {
                    do { try await Task.sleep(for: .seconds(1)) } catch { break }
                    if p.currentItem?.status == .failed || p.status == .failed { failed = true; p.pause(); break }
                    let position = p.currentTime().seconds
                    let progressing = position.isFinite && prior.isFinite && abs(position - prior) >= 0.05
                    // Native fullscreen controls may pause intentionally. In
                    // the inline custom player we can distinguish that from
                    // a request to play which never advances.
                    let expecting = (inline && !fullscreenActive && item.kind == "video")
                        ? wantsPlayback : p.timeControlStatus != .paused
                    if expecting && !progressing {
                        // The SDK socket is local, but its upstream can still be
                        // filling. Count seconds without data, not buffering time.
                        let end = mediaItem.loadedTimeRanges.map {
                            CMTimeRangeGetEnd($0.timeRangeValue).seconds
                        }.filter { $0.isFinite }.max() ?? 0
                        stalled = end > bufferedEnd + 0.05 ? 0 : stalled + 1
                        bufferedEnd = end
                        if !url.isFileURL && p.timeControlStatus == .waitingToPlayAtSpecifiedRate {
                            mediaItem.preferredForwardBufferDuration = 16
                        }
                        if stalled == 2 && p.timeControlStatus == .paused && inline && !fullscreenActive && wantsPlayback && item.kind == "video" {
                            p.play()
                        }
                    } else { stalled = 0 }
                    if stalled >= 20 { failed = true; p.pause(); break }
                    prior = position
                }
                if !fullscreenActive { p.pause(); p.replaceCurrentItem(with: nil) }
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
        .onReceive(player?.currentItem?.publisher(for: \AVPlayerItem.presentationSize).eraseToAnyPublisher()
                   ?? Empty<CGSize, Never>(completeImmediately: false).eraseToAnyPublisher()) { size in
            if item.kind == "video" { onSize(size) }
        }
        .onReceive(NotificationCenter.default.publisher(for: .AVPlayerItemDidPlayToEndTime)) { note in
            guard let ended = note.object as? AVPlayerItem, let player, ended === player.currentItem else { return }
            if inline, !fullscreenActive, item.kind == "video", wantsPlayback {
                player.seek(to: .zero)
                player.play()
            } else { wantsPlayback = false }
        }
        .onChange(of: expanded, initial: true) { _, value in
            fullscreenActive = value
            if !value, let player { wantsPlayback = player.timeControlStatus != .paused }
        }
        .onChange(of: autoplay) { _, enabled in
            if inline, item.kind == "video" {
                wantsPlayback = enabled
                if enabled { player?.play() } else { player?.pause() }
            }
        }
        .onChange(of: audio.isPlaying) { _, playing in player?.volume = item.kind == "video" && playing ? 0.25 : 1 }
        .onChange(of: store.muted) { _, muted in player?.isMuted = item.kind == "video" && muted }
        .onChange(of: store.isForeground) { _, foreground in if !foreground { player?.pause() } }
        .onDisappear { if !fullscreenActive && !expanded { player?.pause(); player?.replaceCurrentItem(with: nil); player = nil } }
    }
}
