import Foundation

enum DownloadState: String, Codable, Sendable { case queued, downloading, paused, complete, failed, cancelled }
enum DownloadMediaKind: String, Codable, Sendable { case file, hlsPackage }

struct DownloadCatalog: Codable {
    var version = 1
    var records: [DownloadRecord]
}

struct DownloadRecord: Codable, Identifiable, Hashable, Sendable {
    var id: String { key }
    let key: String
    let provider: String
    let postID: String
    var title: String
    var tags: [String]
    var thumbnailRemoteURL: String
    var thumbnailLocalPath: String?
    var localMediaPath: String?
    var kind: DownloadMediaKind
    var state: DownloadState
    var progress: Double
    var createdAt: Date
    var fileSize: Int64?
    var remoteURL: String?
    var errorMessage: String?
    var mediaType: String?
    /// Retain the canonical provider post URL for signed-media retries.
    /// Older saved catalogs decode this optional field as nil.
    var pageURL: String?
    /// Association with the originating post, without the cloud share link/key.
    var linkedPostKey: String?
    var generation: StudioGenerationMetadata?
    /// Only set after a successful HLS task and explicit offline-cache validation.
    var offlineHLSVerified: Bool?
    var offlineHLSValidationVersion: Int?
    var hlsAssetBookmark: Data?
    var videoValidationVersion: Int?
    var mediaWidth: Double?
    var mediaHeight: Double?

    static let standaloneVideoValidationVersion = 3
    static let currentHLSValidationVersion = 1
    var needsStandaloneVideoValidation: Bool {
        Provider.identify(provider) == .hanime && kind == .file &&
            videoValidationVersion != Self.standaloneVideoValidationVersion
    }
    var needsHLSValidation: Bool {
        kind == .hlsPackage && (offlineHLSVerified != true ||
            (Provider.identify(provider) == .hanime && offlineHLSValidationVersion != Self.currentHLSValidationVersion))
    }
    var isHanimeProtectedOfflineFailure: Bool {
        state == .failed && Provider.identify(provider) == .hanime &&
            OfflineHLSReadiness.isProtectedFailure(errorMessage)
    }
    var hanimeSourceURL: URL? {
        guard let pageURL else { return nil }
        return HanimeGeneratedAPI.watchURL(for: Post(key: key, id: postID, provider: provider, pageUrl: pageURL))
    }
    var formattedSize: String {
        guard let fileSize, fileSize >= 0 else { return "Size unavailable" }
        return ByteCountFormatter.string(fromByteCount: fileSize, countStyle: .file)
    }

    // Earlier Hanime builds could mark the poster as a completed video.
    // Treat those entries as needing restoration, never as offline playback.
    var isHanimePosterOnly: Bool {
        guard Provider.identify(provider) == .hanime, kind == .file,
              let path = localMediaPath else { return false }
        return ["jpg", "jpeg", "png", "webp", "avif", "heic", "heif", "gif", "bmp", "tif", "tiff"]
            .contains(URL(fileURLWithPath: path).pathExtension.lowercased())
    }

    // The share sheet exports the existing file/package without decoding or copying it.
    var exportURL: URL? {
        // An HLS package is not an ordinary MP4 file. Never offer it as
        // one in a share sheet, where it may be represented by artwork.
        if needsStandaloneVideoValidation || kind == .hlsPackage || mediaType == "manga" { return nil }
        guard !isHanimePosterOnly,
              state == .complete, let path = localMediaPath,
              FileManager.default.fileExists(atPath: path) else { return nil }
        return URL(fileURLWithPath: path)
    }

    var offlinePost: Post? {
        guard !needsStandaloneVideoValidation, !isHanimePosterOnly, !needsHLSValidation,
              state == .complete, let path = localMediaPath,
              FileManager.default.fileExists(atPath: path) else { return nil }
        let media = URL(fileURLWithPath: path)
        let type: String
        if mediaType == "manga" {
            guard (try? MangaDownload.pages(at: media)) != nil else { return nil }
            type = "manga"
        }
        else if kind == .hlsPackage { type = "video" }
        else if let mediaType, ["image", "video", "gif", "audio"].contains(mediaType.lowercased()) { type = mediaType.lowercased() }
        else {
            switch media.pathExtension.lowercased() {
            case "jpg", "jpeg", "png", "webp", "heic", "avif", "bmp", "tiff": type = "image"
            case "gif": type = "gif"
            case "mp4", "mov", "m4v", "webm", "m3u8": type = "video"
            case "mp3", "m4a", "aac", "wav", "aiff", "aif", "caf", "flac", "ogg", "opus": type = "audio"
            default: return nil
            }
        }
        // Never prefer stale provider art over the image we saved.
        let artwork = thumbnailLocalPath.map { URL(fileURLWithPath: $0).absoluteString } ?? ""
        let thumbnail = type == "image" || type == "gif" ? media.absoluteString : artwork
        var post = Post(key: key, id: postID, provider: provider, tags: tags, mediaUrl: media.absoluteString,
                        previewUrl: type == "image" ? media.absoluteString : thumbnail, thumbUrl: thumbnail, type: type)
        post.caption = title
        if linkedPostKey != nil, let pageURL {
            post.hasMegaFolder = true
            post.pageUrl = pageURL
        }
        post.width = mediaWidth
        post.height = mediaHeight
        return post
    }
}


/// Assemble the offline feed from completed local files only. A downloaded
/// cover never creates a fake audio entry or triggers a remote request.
enum OfflineAttachmentCatalog {
    static func posts(from records: [DownloadRecord]) -> [String: Post] {
        var posts: [String: Post] = [:]
        var playable: [String: [PostAttachmentSummary]] = [:]
        for record in records {
            guard !Task.isCancelled else { return [:] }
            guard let post = record.offlinePost else { continue }
            posts[record.key] = post
            if ["audio", "video"].contains(post.type.lowercased()), let group = post.attachmentGroup {
                let filename = record.remoteURL.flatMap { URL(string: $0)?.lastPathComponent }
                playable[group, default: []].append(PostAttachmentSummary(id: post.stableID,
                    name: filename.flatMap { $0.isEmpty ? nil : $0 } ?? record.title,
                    kind: post.type.lowercased(), mediaURL: post.mediaUrl))
            }
        }
        for key in Array(posts.keys) {
            guard !Task.isCancelled else { return [:] }
            guard var post = posts[key], !post.isAudio, let group = post.attachmentGroup,
                  let siblings = playable[group], !siblings.isEmpty else { continue }
            let attachments = siblings.filter { $0.id != post.stableID &&
                (post.type.lowercased() == "image" || $0.kind == "audio") }
            if !attachments.isEmpty { post.attachmentSummaries = attachments.sorted { $0.id < $1.id } }
            posts[key] = post
        }
        return posts
    }
}

/// Portable, ordered local pages; reject incomplete or escaping manifests.
enum MangaDownload {
    static func pages(at folder: URL) throws -> [URL] {
        guard folder.isFileURL else { throw APIError.invalidResponse }
        let names = try JSONDecoder().decode([String].self, from: Data(contentsOf: folder.appendingPathComponent("pages.json")))
        guard !names.isEmpty, names.count <= 800, Set(names).count == names.count else { throw APIError.invalidResponse }
        return try names.map { name in
            guard !name.isEmpty, !name.contains("/"), !name.contains("\\"), name != ".", name != ".." else { throw APIError.invalidResponse }
            let page = folder.appendingPathComponent(name)
            guard FileManager.default.fileExists(atPath: page.path) else { throw APIError.invalidResponse }
            return page
        }
    }
}
