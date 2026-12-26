import XCTest
@testable import QuicktickNative

final class PersistenceTests: XCTestCase {
    @MainActor func testGeneratedDownloadKeepsMetadataAndIndependentLifetime() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let source = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: dir); try? FileManager.default.removeItem(at: source) }
        let manager = DownloadManager(resolver: MediaResolver(api: QuicktickAPIClient()), directory: dir)
        let png = try XCTUnwrap(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII="))
        try png.write(to: source)
        let info = StudioGenerationMetadata(prompt: "lake", negativePrompt: "", steps: 4,
            guidance: 1, seed: 42, aspect: "square", longestEdge: 512,
            model: LightningPreset.pony4.rawValue, adapters: ["style": 0.6])
        try await manager.importLocalMedia(source, generation: info)
        let record = try XCTUnwrap(manager.records.first)
        let encoded = try JSONEncoder().encode(record)
        XCTAssertEqual(try JSONDecoder().decode(DownloadRecord.self, from: encoded).generation, info)
        XCTAssertEqual(record.offlinePost?.type, "image")
        let exported = try XCTUnwrap(record.exportURL)
        XCTAssertEqual(try Data(contentsOf: exported), png)
        manager.delete(record)
        XCTAssertTrue(manager.records.isEmpty)
        XCTAssertEqual(try Data(contentsOf: source), png)
        XCTAssertFalse(FileManager.default.fileExists(atPath: exported.path))
        XCTAssertEqual(LightningPreset.allCases.map(\.steps), [4, 8, 8])
        XCTAssertEqual(Set(LightningPreset.allCases.map(\.key)).count, 3)
    }

    @MainActor func testImportAcceptsRealLocalVideoAndRejectsRenamedInvalidFile() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let fake = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mp4")
        defer { try? FileManager.default.removeItem(at: dir); try? FileManager.default.removeItem(at: fake) }
        let manager = DownloadManager(resolver: MediaResolver(api: QuicktickAPIClient()), directory: dir)
        try Data([1, 2, 3]).write(to: fake)
        do {
            try await manager.importLocalMedia(fake)
            XCTFail("Invalid video must not become a completed download")
        } catch { XCTAssertTrue(manager.records.isEmpty) }
        let posts = try await UITestMediaFactory.shared.posts(sort: "recommended")
        let fixture = try XCTUnwrap(posts.first(where: { $0.type == "video" }))
        let url = try XCTUnwrap(URL(string: fixture.mediaUrl))
        try await manager.importLocalMedia(url)
        let record = try XCTUnwrap(manager.records.first)
        XCTAssertEqual(record.state, .complete)
        XCTAssertEqual(record.provider, "local")
        XCTAssertEqual(record.offlinePost?.type, "video")
        XCTAssertNotEqual(record.localMediaPath, url.path)
        XCTAssertNotNil(record.exportURL)
        for _ in 0..<100 {
            if manager.records.first?.thumbnailLocalPath != nil { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        let frame = try XCTUnwrap(manager.records.first?.thumbnailLocalPath)
        XCTAssertTrue(URL(fileURLWithPath: frame).lastPathComponent.hasPrefix("first-frame-"))
        XCTAssertTrue(try Data(contentsOf: URL(fileURLWithPath: frame)).starts(with: [0xff, 0xd8]))
        let restored = DownloadManager(resolver: MediaResolver(api: QuicktickAPIClient()), directory: dir)
        XCTAssertEqual(restored.records.first?.offlinePost?.stableID, record.key)
        XCTAssertEqual(restored.records.first?.offlinePost?.previewUrl, URL(fileURLWithPath: frame).absoluteString)
        XCTAssertEqual(MegaGalleryItem.kind(for: "GIF"), "gif")
        XCTAssertEqual(MegaGalleryItem.kind(for: "wav"), "audio")
        XCTAssertEqual(MegaGalleryItem.kind(for: "png"), "image")
        XCTAssertNil(MegaGalleryItem.kind(for: "zip"))
    }

    func testDownloadedImageIgnoresOldPosterAndUsesOriginal() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".jpg")
        try Data([1]).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        var record = DownloadRecord(key: "image1", provider: "local", postID: "1", title: "Image",
            tags: [], thumbnailRemoteURL: "", thumbnailLocalPath: "/old/thumbnail.jpg", localMediaPath: file.path,
            kind: .file, state: .complete, progress: 1, createdAt: .now)
        record.mediaType = "image"
        let post = try XCTUnwrap(record.offlinePost)
        XCTAssertEqual(post.previewUrl, post.mediaUrl)
        XCTAssertEqual(post.thumbUrl, post.mediaUrl)
    }

    func testVideoAudioMixPreservesPiPMuteAndRestoresVolume() {
        XCTAssertEqual(VideoAudioMix.feedScale(audioPlaying: true, floatingVideo: false, muteFeed: false), 0.25)
        XCTAssertEqual(VideoAudioMix.feedScale(audioPlaying: false, floatingVideo: false, muteFeed: false), 1)
        XCTAssertEqual(VideoAudioMix.feedScale(audioPlaying: true, floatingVideo: true, muteFeed: true), 0)
        XCTAssertEqual(VideoAudioMix.feedScale(audioPlaying: true, floatingVideo: true, muteFeed: false), 0.15)
        XCTAssertEqual(VideoAudioMix.floatingScale(audioPlaying: true), 0.25)
        XCTAssertEqual(VideoAudioMix.floatingScale(audioPlaying: false), 1)
    }

    func testNativeVideoPlaybackAlternativeDoesNotReplaceOriginal() throws {
        var video = Post(key: "fixture:1", id: "1", provider: "fixture",
                         mediaUrl: "https://example.test/original.webm", type: "video")
        video.nativeVideoURL = "https://example.test/sample.mp4"
        XCTAssertEqual(video.playbackSource.mediaUrl, video.nativeVideoURL)
        XCTAssertTrue(VideoStartupPolicy.directNativeFile(try XCTUnwrap(URL(string: video.playbackSource.mediaUrl))))
        XCTAssertEqual(video.mediaUrl, "https://example.test/original.webm")
        let restored = try JSONDecoder().decode(Post.self, from: JSONEncoder().encode(video))
        XCTAssertEqual(restored.playbackSource.mediaUrl, video.nativeVideoURL)
        video.nativeVideoURL = "https://example.test/poster.jpg"
        XCTAssertEqual(video.playbackSource.mediaUrl, video.mediaUrl)
        XCTAssertFalse(VideoStartupPolicy.directNativeFile(try XCTUnwrap(URL(string: video.mediaUrl))))
        XCTAssertEqual(VideoStartupPolicy.stallRetrySeconds(firstFrame: false), 8)
    }

    func testMixedPostAudioAttachmentUsesSelectedFileAndOfflineCatalog() throws {
        let coverKey = "pawchive:fanbox:42:book:0"
        let audioKey = "pawchive:fanbox:42:book:1"
        let otherKey = "pawchive:fanbox:43:book:1"
        let address = "https://file.pawchive.pw/data/fixture.wav"
        let cover = Post(key: coverKey, id: "book", provider: "pawchive",
                         mediaUrl: "https://file.pawchive.pw/data/cover.jpg",
                         pageUrl: "https://pawchive.pw/fanbox/user/42/post/book", type: "image")
        let attachment = PostAttachmentSummary(id: audioKey, name: "fixture.wav", kind: "audio", mediaURL: address)
        let selected = try XCTUnwrap(cover.audioAttachment(attachment))
        var preview = cover
        preview.attachmentSummaries = [attachment]
        XCTAssertEqual(preview.primaryAudioAttachment?.stableID, audioKey)
        XCTAssertEqual(selected.stableID, audioKey)
        XCTAssertEqual(selected.mediaUrl, address)
        XCTAssertEqual(selected.pageUrl, cover.pageUrl)
        XCTAssertTrue(selected.isAudio)
        XCTAssertNil(cover.audioAttachment(PostAttachmentSummary(id: otherKey, name: "other.wav", kind: "audio")))
        // Backward-compatible summaries can still resolve by stable attachment key.
        let legacy = try JSONDecoder().decode(PostAttachmentSummary.self,
            from: Data(#"{"id":"pawchive:fanbox:42:book:1","name":"fixture.wav","kind":"audio"}"#.utf8))
        XCTAssertEqual(cover.audioAttachment(legacy)?.mediaUrl, "")

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let coverFile = folder.appendingPathComponent("cover.jpg")
        let audioFile = folder.appendingPathComponent("fixture.wav")
        try Data([1]).write(to: coverFile)
        try Data([2]).write(to: audioFile)
        func record(_ key: String, _ path: URL) -> DownloadRecord {
            DownloadRecord(key: key, provider: "pawchive", postID: "book", title: path.lastPathComponent,
                tags: [], thumbnailRemoteURL: "", localMediaPath: path.path, kind: .file,
                state: .complete, progress: 1, createdAt: .now)
        }
        let imageRecord = record(coverKey, coverFile)
        let audioRecord = record(audioKey, audioFile)
        let otherRecord = record(otherKey, audioFile)
        let offline = OfflineAttachmentCatalog.posts(from: [imageRecord, audioRecord, otherRecord])
        let offlineCover = try XCTUnwrap(offline[coverKey])
        let summaries = try XCTUnwrap(offlineCover.attachmentSummaries)
        XCTAssertEqual(summaries.map(\.id), [audioKey])
        let saved = try XCTUnwrap(offlineCover.audioAttachment(try XCTUnwrap(summaries.first)))
        XCTAssertEqual(offlineCover.primaryAudioAttachment?.mediaUrl, audioFile.absoluteString)
        XCTAssertEqual(saved.mediaUrl, audioFile.absoluteString)
        XCTAssertEqual(saved.pageUrl, "")
        XCTAssertTrue(saved.isAudio)
        XCTAssertNil(offlineCover.audioAttachment(attachment))
        try FileManager.default.removeItem(at: audioFile)
        XCTAssertNil(OfflineAttachmentCatalog.posts(from: [imageRecord, audioRecord])[coverKey]?.attachmentSummaries)
    }

    func testMixedPostVideoAttachmentUsesExactFileOffline() throws {
        let coverKey = "pawchive:fanbox:42:book:0"
        let videoKey = "pawchive:fanbox:42:book:1"
        let cover = Post(key: coverKey, id: "book", provider: "pawchive",
            mediaUrl: "https://file.pawchive.pw/data/cover.jpg",
            pageUrl: "https://pawchive.pw/fanbox/user/42/post/book", type: "image")
        let attachment = PostAttachmentSummary(id: videoKey, name: "clip.mp4", kind: "video",
            mediaURL: "https://file.pawchive.pw/data/clip.mp4")
        var withPreview = cover
        withPreview.attachmentSummaries = [attachment]
        XCTAssertEqual(withPreview.primaryVideoAttachment?.stableID, videoKey)
        XCTAssertEqual(withPreview.primaryVideoAttachment?.mediaUrl, attachment.mediaURL)
        XCTAssertEqual(withPreview.primaryVideoAttachment?.type, "video")
        let legacy = PostAttachmentSummary(id: videoKey, name: "clip.mp4", kind: "video")
        XCTAssertEqual(cover.videoAttachment(legacy)?.stableID, videoKey)
        XCTAssertNil(cover.videoAttachment(PostAttachmentSummary(id: videoKey, name: "clip.mp4",
            kind: "video", mediaURL: "https://example.com/clip.mp4")))
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let image = folder.appendingPathComponent("cover.jpg")
        let movie = folder.appendingPathComponent("clip.mp4")
        try Data([1]).write(to: image)
        try Data([2]).write(to: movie)
        func record(_ key: String, _ path: URL) -> DownloadRecord {
            DownloadRecord(key: key, provider: "pawchive", postID: "book", title: path.lastPathComponent,
                tags: [], thumbnailRemoteURL: "", localMediaPath: path.path, kind: .file,
                state: .complete, progress: 1, createdAt: .now)
        }
        let records = [record(coverKey, image), record(videoKey, movie)]
        let offline = try XCTUnwrap(OfflineAttachmentCatalog.posts(from: records)[coverKey])
        XCTAssertEqual(offline.primaryVideoAttachment?.mediaUrl, movie.absoluteString)
        XCTAssertEqual(offline.primaryVideoAttachment?.pageUrl, "")
        try FileManager.default.removeItem(at: movie)
        XCTAssertNil(OfflineAttachmentCatalog.posts(from: records)[coverKey]?.primaryVideoAttachment)
    }

    func testMangaDownloadCompletesOnlyWithAllLocalPages() async throws {
        let fixtures = try await UITestMediaFactory.shared.posts(sort: "recommended")
        let page = try XCTUnwrap(fixtures.first { $0.type == "image" }.flatMap { URL(string: $0.mediaUrl) })
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let finished = expectation(description: "All manga pages saved")
        let manager = await MainActor.run {
            let manager = DownloadManager(resolver: MediaResolver(api: QuicktickAPIClient()), directory: directory,
                loadMangaPages: { id in XCTAssertEqual(id, "123"); return [page, page] })
            manager.onCompleted = { _ in finished.fulfill() }
            manager.download(Post(key: "nhentai:123", id: "123", provider: "nhentai", type: "manga"))
            return manager
        }
        await fulfillment(of: [finished], timeout: 10)
        try await MainActor.run {
            let record = try XCTUnwrap(manager.records.first)
            XCTAssertEqual(record.state, .complete)
            let local = try XCTUnwrap(record.offlinePost.flatMap { URL(string: $0.mediaUrl) })
            XCTAssertEqual(try MangaDownload.pages(at: local).count, 2)
            let restored = DownloadManager(resolver: MediaResolver(api: QuicktickAPIClient()), directory: directory)
            XCTAssertEqual(restored.records.first?.offlinePost?.type, "manga")
        }
    }
    func testOfflineMangaPreservesPageOrderAndRejectsMissingPages() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let names = ["0001.image", "0002.image"]
        for name in names { try Data([1]).write(to: folder.appendingPathComponent(name)) }
        let manifest = folder.appendingPathComponent("pages.json")
        try JSONEncoder().encode(names).write(to: manifest)
        XCTAssertEqual(try MangaDownload.pages(at: folder).map(\.lastPathComponent), names)
        var record = DownloadRecord(key: "nhentai:123", provider: "nhentai", postID: "123", title: "Book",
            tags: [], thumbnailRemoteURL: "", localMediaPath: folder.path, kind: .file, state: .complete,
            progress: 1, createdAt: .now)
        record.mediaType = "manga"
        XCTAssertEqual(record.offlinePost?.type, "manga")
        try FileManager.default.removeItem(at: folder.appendingPathComponent(names[1]))
        XCTAssertThrowsError(try MangaDownload.pages(at: folder))
        XCTAssertNil(record.offlinePost)
        try JSONEncoder().encode(["../outside.image"]).write(to: manifest)
        XCTAssertThrowsError(try MangaDownload.pages(at: folder))
    }
    @MainActor func testExportOnlyUsesExistingLocalFiles() throws {
        let local = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mp4")
        defer { try? FileManager.default.removeItem(at: local) }
        XCTAssertNil(DownloadExporter.localFileURL(local.absoluteString))
        XCTAssertNil(DownloadExporter.localFileURL("https://example.com/video.mp4"))
        try Data([0, 1, 2]).write(to: local)
        XCTAssertEqual(DownloadExporter.localFileURL(local.absoluteString), local)
    }

    func testLegacyHanimePosterIsNotAnOfflineVideo() throws {
        let poster = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString + ".jpg")
        try Data([0xFF, 0xD8, 0xFF]).write(to: poster)
        defer { try? FileManager.default.removeItem(at: poster) }
        var record = DownloadRecord(key: "hanime:sample", provider: "Hanime", postID: "sample",
                                    title: "Sample", tags: [], thumbnailRemoteURL: "",
                                    localMediaPath: poster.path, kind: .file,
                                    state: .complete, progress: 1, createdAt: .now)
        record.mediaType = "video"
        XCTAssertNil(record.offlinePost)
        XCTAssertNil(record.exportURL)
    }

    func testHanimePackageRequiresCurrentOfflineValidationAndCannotExport() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".movpkg")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        var record = DownloadRecord(key: "hanime:fixture", provider: "Hanime", postID: "fixture",
            title: "Fixture", tags: [], thumbnailRemoteURL: "", localMediaPath: directory.path,
            kind: .hlsPackage, state: .complete, progress: 1, createdAt: .now)
        record.offlineHLSVerified = true
        record.videoValidationVersion = DownloadRecord.standaloneVideoValidationVersion
        XCTAssertNil(record.offlinePost, "Old cache flags alone must not publish a Hanime package")
        XCTAssertNil(record.exportURL)
        record.offlineHLSValidationVersion = DownloadRecord.currentHLSValidationVersion
        XCTAssertEqual(record.offlinePost?.type, "video")
        XCTAssertNil(record.exportURL, "Native HLS is not a standalone export")
        record.offlineHLSVerified = false
        XCTAssertNil(record.offlinePost)
    }

    @MainActor func testEmptyHLSPackageFailsActualAssetVerification() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".movpkg")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let verified = await DownloadManager.verifiedOfflineHLS(directory)
        XCTAssertFalse(verified)
        let reason = await DownloadManager.offlineHLSFailure(directory, attempts: 1)
        XCTAssertEqual(reason, "The local package contains no saved media bytes.")
    }

    @MainActor func testStandaloneVideoVerifierUsesRealLocalClipAndRejectsDisguisedPoster() async throws {
        let posts = try await UITestMediaFactory.shared.posts(sort: "recommended")
        let clip = try XCTUnwrap(URL(string: posts[0].mediaUrl))
        let valid = await DownloadManager.verifyStandaloneVideo(clip)
        XCTAssertTrue(valid, "The checked-in H.264/AAC fixture must be independently playable")
        let fake = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mp4")
        defer { try? FileManager.default.removeItem(at: fake) }
        try Data([0xFF, 0xD8, 0xFF]).write(to: fake)
        let invalid = await DownloadManager.verifyStandaloneVideo(fake)
        XCTAssertFalse(invalid)
        let remote = URL(string: "https://example.invalid/movie.mp4")!
        let remoteValid = await DownloadManager.verifyStandaloneVideo(remote)
        XCTAssertFalse(remoteValid)
    }

    func testHanimeWebsiteDownloadLimitsImportsToFirstPartyVideoResponses() throws {
        func response(_ url: String, _ mime: String, status: Int = 200) throws -> HTTPURLResponse {
            try XCTUnwrap(HTTPURLResponse(url: try XCTUnwrap(URL(string: url)), statusCode: status,
                                         httpVersion: nil, headerFields: ["Content-Type": mime]))
        }
        let direct = try response("https://cdn.hanime.tv/episode.mp4", "video/mp4")
        XCTAssertEqual(HanimeWebsiteDownloadPolicy.extensionForVideo(response: direct, filename: "episode.mp4"), "mp4")
        let playlist = try response("https://hanime.tv/hls/episode.m3u8", "application/vnd.apple.mpegurl")
        XCTAssertNil(HanimeWebsiteDownloadPolicy.extensionForVideo(response: playlist, filename: "episode.mp4"))
        let denied = try response("https://cdn.hanime.tv/episode.mp4", "video/mp4", status: 403)
        XCTAssertNil(HanimeWebsiteDownloadPolicy.extensionForVideo(response: denied, filename: "episode.mp4"))
        let external = try response("https://cdn.hanime.tv.example.invalid/episode.mp4", "video/mp4")
        XCTAssertNil(HanimeWebsiteDownloadPolicy.extensionForVideo(response: external, filename: "episode.mp4"))
        XCTAssertFalse(HanimeWebsiteDownloadPolicy.permits(URL(string: "https://hanime.tv:8443/episode.mp4")))
        XCTAssertFalse(HanimeWebsiteDownloadPolicy.permits(URL(string: "http://hanime.tv/episode.mp4")))
    }

    @MainActor func testHanimeWebsiteImportRejectsNonVideoAndPersistsLocalClip() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let fake = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mp4")
        defer {
            try? FileManager.default.removeItem(at: directory)
            try? FileManager.default.removeItem(at: fake)
        }
        let manager = DownloadManager(resolver: MediaResolver(api: QuicktickAPIClient()), directory: directory)
        var post = Post(key: "hanime:sample", id: "sample", provider: "Hanime",
                        pageUrl: "https://hanime.tv/videos/hentai/sample", type: "video")
        post.caption = "Sample episode"
        try Data([0xFF, 0xD8, 0xFF]).write(to: fake)
        do {
            try await manager.importHanimeWebsiteVideo(fake, for: post)
            XCTFail("A renamed image must not be added to Downloads.")
        } catch { XCTAssertTrue(manager.records.isEmpty) }

        let posts = try await UITestMediaFactory.shared.posts(sort: "recommended")
        let clip = try XCTUnwrap(URL(string: posts[0].mediaUrl))
        try await manager.importHanimeWebsiteVideo(clip, for: post)
        let record = try XCTUnwrap(manager.records.first)
        XCTAssertEqual(record.state, .complete)
        XCTAssertEqual(record.title, "Sample episode")
        XCTAssertEqual(record.offlinePost?.stableID, post.stableID)
        XCTAssertNotEqual(record.localMediaPath, clip.path)
        XCTAssertNotNil(record.exportURL)
        let restored = DownloadManager(resolver: MediaResolver(api: QuicktickAPIClient()), directory: directory)
        XCTAssertEqual(restored.records.first?.offlinePost?.stableID, post.stableID)
    }

    func testLocalMediaDimensionsPersistIntoOfflinePost() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mp4")
        try Data([0, 1, 2]).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        var record = DownloadRecord(key: "fixture:1", provider: "Fixture", postID: "1",
            title: "Fixture", tags: [], thumbnailRemoteURL: "", localMediaPath: file.path,
            kind: .file, state: .complete, progress: 1, createdAt: .now)
        record.mediaWidth = 720; record.mediaHeight = 1280; record.mediaType = "video"
        let restored = try JSONDecoder().decode(DownloadRecord.self, from: JSONEncoder().encode(record))
        XCTAssertEqual(restored.offlinePost?.width, 720)
        XCTAssertEqual(restored.offlinePost?.height, 1280)
    }

    func testReferenceSimilarityPrefersMatchingMetadata() {
        let references: [Set<String>] = [["alpha", "beta"], ["gamma", "delta"]]
        XCTAssertEqual(RecommendationEngine.referenceSimilarity(["alpha", "beta"], references: references), 1)
        XCTAssertEqual(RecommendationEngine.referenceSimilarity(["unrelated"], references: references), 0)
        XCTAssertGreaterThan(RecommendationEngine.referenceSimilarity(["alpha"], references: references),
                             RecommendationEngine.referenceSimilarity(["alpha", "other", "different"], references: references))
    }

    func testSeriesPosterNeverUsesRandomEpisodePreview() throws {
        var later = Post(key: "hanime:series-3", id: "series-3", provider: "Hanime",
                         thumbUrl: "https://example.invalid/preview.jpg", type: "video")
        later.episodePosterURL = "https://example.invalid/episode3.jpg"
        XCTAssertEqual(Post.hanimeShowPoster(in: [later]), "")
        var first = Post(key: "hanime:series-1", id: "series-1", provider: "Hanime", type: "video")
        first.episodePosterURL = "https://example.invalid/poster.jpg"
        XCTAssertEqual(Post.hanimeShowPoster(in: [later, first]), "https://example.invalid/poster.jpg")
        later.seriesPosterURL = "https://example.invalid/series.jpg"
        later.seriesTitle = "Series title"
        XCTAssertEqual(Post.hanimeShowPoster(in: [first, later]), "https://example.invalid/series.jpg")
        let decoded = try JSONDecoder().decode(Post.self, from: JSONEncoder().encode(later))
        XCTAssertEqual(decoded.seriesPosterURL, later.seriesPosterURL)
        XCTAssertEqual(decoded.hanimeShowTitle, "Series title")
        XCTAssertEqual(ShowsGridLayout(availableWidth: 390).columns, 2)
        XCTAssertGreaterThan(ShowsGridLayout(availableWidth: 390).cardWidth, 165)
    }

    func testHanimeEpisodeArtworkUsesTitlePosterNeverWidePreview() {
        let series = "https://example.invalid/series-title.jpg"
        let poster = "https://example.invalid/episode-title.jpg"
        let scene = "https://example.invalid/wide-scene.jpg"
        var episode = Post(key: "hanime:series-2", id: "series-2", provider: "Hanime",
                           mediaUrl: "https://example.invalid/play.m3u8", previewUrl: scene,
                           thumbUrl: scene, type: "video")
        episode.episodeCoverURL = scene
        episode.episodePosterURL = poster
        XCTAssertEqual(episode.hanimeEpisodeArtwork(showPoster: series), poster)
        episode.episodePosterURL = scene
        XCTAssertEqual(episode.hanimeEpisodeArtwork(showPoster: series), series)
        episode.episodePosterURL = episode.mediaUrl
        XCTAssertEqual(episode.hanimeEpisodeArtwork(showPoster: ""), "")
        episode.seriesPosterURL = scene
        XCTAssertEqual(Post.hanimeShowPoster(in: [episode]), "")
        XCTAssertEqual(episode.mediaUrl, "https://example.invalid/play.m3u8")
    }

    func testArtistPredictionUsesCanonicalCreatorIdentity() {
        let creators = [
            ArchiveCreator(name: "Example Artist", service: "fanbox", id: "AbC42", favorites: 1),
            ArchiveCreator(name: "Other Example Artist", service: "patreon", id: "99", favorites: 100)
        ]
        XCTAssertEqual(ArchiveCreator.suggestions(in: creators, query: "example_artist").first?.value, "creator:fanbox:AbC42")
        XCTAssertEqual(ArchiveCreator.suggestions(in: creators, query: "abc42").first?.value, "creator:fanbox:AbC42")
    }

    func testHanimeDownloadSeparatesVideoFilesFromPlaylistsAndPosters() throws {
        let post = Post(key: "hanime:fixture", id: "fixture", provider: "Hanime", type: "video")
        let mp4 = try DownloadSourcePolicy.validate(media: ResolvedMedia(
            mediaUrl: "https://hanime.tv/hls/episode.mp4?token=fixture", type: "hls"), for: post)
        XCTAssertFalse(mp4.isHLS)
        let playlist = try DownloadSourcePolicy.validate(media: ResolvedMedia(
            mediaUrl: "https://hanime.tv/hls/signed-episode?token=fixture", type: "hls"), for: post)
        XCTAssertTrue(playlist.isHLS)
        XCTAssertThrowsError(try DownloadSourcePolicy.validate(media: ResolvedMedia(
            mediaUrl: "https://hanime.tv/hls/poster.webp", type: "hls"), for: post))
    }

    func testHanimeUsesAdvertisedFirstPartyHLSOrVideoButNeverPosterOrWatchPage() throws {
        var post = Post(key: "hanime:fixture", id: "fixture", provider: "Hanime", type: "video")
        for (address, expectsHLS) in [
            ("https://hanime.tv/hls/episode?token=fixture", true),
            ("https://cdn.hanime.tv/videos/episode.m3u8", true),
            ("https://cdn.hanime.tv/videos/episode.mp4", false)
        ] {
            post.mediaUrl = address
            let media = try XCTUnwrap(DownloadSourcePolicy.advertisedHanimeMedia(for: post))
            XCTAssertEqual(media.mediaUrl, address)
            XCTAssertEqual(try DownloadSourcePolicy.validate(media: media, for: post).isHLS, expectsHLS)
        }
        for address in [
            "https://cdn.hanime.tv/poster.webp",
            "https://hanime.tv/videos/hentai/episode",
            "https://example.test/episode.m3u8"
        ] {
            post.mediaUrl = address
            XCTAssertNil(DownloadSourcePolicy.advertisedHanimeMedia(for: post))
        }
    }

    func testHanimeCancellationAllowsImmediateRetryDuringResolution() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let started = expectation(description: "Initial preparation")
        let cancelled = expectation(description: "Initial resolver cancelled")
        let retryStarted = expectation(description: "Replacement preparation")
        let manager = await MainActor.run {
            DownloadManager(resolver: MediaResolver(api: QuicktickAPIClient()), directory: directory, resolveSource: {
                post, refresh, _ in
                XCTAssertTrue(refresh)
                if post.caption == "Original request" {
                    started.fulfill()
                    do { try await Task.sleep(for: .seconds(15)) }
                    catch {
                        cancelled.fulfill()
                        throw error
                    }
                } else {
                    retryStarted.fulfill()
                    try await Task.sleep(for: .seconds(15))
                }
                // No network access: any accidental continuation fails locally.
                throw URLError(.badURL)
            })
        }
        await MainActor.run {
            var post = Post(key: "hanime:fixture", id: "fixture", provider: "Hanime", type: "video")
            post.caption = "Original request"
            manager.download(post)
        }
        await fulfillment(of: [started], timeout: 2)
        try await MainActor.run {
            manager.cancel(try XCTUnwrap(manager.records.first))
            XCTAssertEqual(manager.records.first?.state, .cancelled)
            manager.retry(try XCTUnwrap(manager.records.first))
            XCTAssertEqual(manager.records.first?.state, .queued)
        }
        await fulfillment(of: [cancelled, retryStarted], timeout: 2)
        try await MainActor.run {
            XCTAssertEqual(manager.records.first?.state, .queued, "Old cancellation must not affect the retry.")
            manager.cancel(try XCTUnwrap(manager.records.first))
        }
    }

    func testPawchiveDownloadRetryKeepsOriginalAttachment() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let retried = expectation(description: "Retry received the saved attachment")
        let address = "https://file.pawchive.pw/data/ab/clip.mp4"
        let manager = await MainActor.run {
            DownloadManager(resolver: MediaResolver(api: QuicktickAPIClient()), directory: directory, resolveSource: {
                post, refresh, _ in
                XCTAssertEqual(post.providerKey, .pawchive)
                XCTAssertEqual(post.mediaUrl, address)
                XCTAssertEqual(post.pageUrl, "https://pawchive.pw/patreon/user/42/post/100")
                XCTAssertTrue(refresh)
                retried.fulfill()
                // Stop before any transfer; this test exercises the retry handoff.
                throw URLError(.badURL)
            })
        }
        await MainActor.run {
            var record = DownloadRecord(key: "pawchive:patreon:42:100:0", provider: "Pawchive", postID: "100",
                title: "Clip", tags: [], thumbnailRemoteURL: "", kind: .file, state: .failed,
                progress: 0, createdAt: .now)
            record.remoteURL = address
            record.pageURL = "https://pawchive.pw/patreon/user/42/post/100"
            record.mediaType = "video"
            manager.retry(record)
        }
        await fulfillment(of: [retried], timeout: 2)
        await MainActor.run {
            if let pending = manager.records.first { manager.cancel(pending) }
        }
    }

    func testDownloadRetryStopsAfterOneAttemptAndNeverRetriesDenial() {
        XCTAssertTrue(HanimeTransferRetryPolicy.canRetry(reason: "Network connection lost", attempts: 0))
        XCTAssertFalse(HanimeTransferRetryPolicy.canRetry(reason: "Network connection lost", attempts: 1))
        XCTAssertFalse(HanimeTransferRetryPolicy.canRetry(reason: "HTTP 403", attempts: 0))
        XCTAssertFalse(HanimeTransferRetryPolicy.canRetry(reason: "HTTP 451", attempts: 0))
        XCTAssertFalse(HanimeTransferRetryPolicy.canRetry(reason: "Access denied", attempts: 0))
        XCTAssertFalse(HanimeTransferRetryPolicy.canRetry(reason: "Offline HLS verification failed", attempts: 0))
    }

    func testShowsGridFitsPhoneAndTabletWidths() {
        for width: CGFloat in [320, 375, 430, 600, 768, 1024, 1366] {
            let layout = ShowsGridLayout(availableWidth: width)
            XCTAssertGreaterThan(layout.cardWidth, 0)
            XCTAssertLessThanOrEqual(layout.columns, 6)
            XCTAssertEqual(CGFloat(layout.columns) * layout.cardWidth + CGFloat(layout.columns - 1) * 12,
                           layout.contentWidth, accuracy: 0.01)
            XCTAssertLessThanOrEqual(layout.contentWidth + 32, width + 0.01)
        }
    }

    func testProtectedHanimeDownloadOffersOnlyItsOriginalSource() {
        var record = DownloadRecord(key: "hanime:sample", provider: Provider.hanime.rawValue,
            postID: "sample", title: "Test animation", tags: [], thumbnailRemoteURL: "",
            kind: .hlsPackage, state: .failed, progress: 0.99, createdAt: .now)
        record.pageURL = "https://hanime.tv/videos/hentai/sample"
        record.errorMessage = "Offline video was not saved: " + OfflineHLSReadiness.protectedContentReason
        XCTAssertTrue(record.isHanimeProtectedOfflineFailure)
        XCTAssertEqual(record.hanimeSourceURL?.absoluteString, record.pageURL)
        XCTAssertNil(record.offlinePost)
        XCTAssertNil(record.exportURL)

        record.errorMessage = OfflineHLSReadiness.hanimeProtectedMessage
        XCTAssertTrue(record.isHanimeProtectedOfflineFailure)
        record.pageURL = "https://hanime.tv.invalid/videos/hentai/sample"
        XCTAssertNil(record.hanimeSourceURL)

        record.errorMessage = "Offline video was not saved: AVAssetCache reports that the video is not playable offline."
        XCTAssertFalse(record.isHanimeProtectedOfflineFailure)
        XCTAssertNil(record.offlinePost)
    }

    func testHLSOfflineReadinessRequiresExplicitPositiveCacheStatus() {
        XCTAssertFalse(OfflineHLSReadiness.isVerified(playable: true, duration: 60, cacheReady: nil))
        XCTAssertFalse(OfflineHLSReadiness.isVerified(playable: true, duration: 60, cacheReady: false))
        XCTAssertFalse(OfflineHLSReadiness.isVerified(playable: false, duration: 60, cacheReady: true))
        XCTAssertFalse(OfflineHLSReadiness.isVerified(playable: true, duration: 0, cacheReady: true))
        XCTAssertTrue(OfflineHLSReadiness.isVerified(playable: true, duration: 60, cacheReady: true))
    }

    func testUnverifiedHLSPackageCannotAppearAsOfflineMedia() throws {
        let package = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".movpkg")
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: package) }
        var record = DownloadRecord(key: "sample:1", provider: "sample", postID: "1",
                                    title: "Fixture", tags: [], thumbnailRemoteURL: "",
                                    localMediaPath: package.path, kind: .hlsPackage,
                                    state: .complete, progress: 1, createdAt: .now)
        XCTAssertNil(record.offlinePost)
        XCTAssertNil(record.exportURL)
        record.offlineHLSVerified = true
        record.mediaType = "image"
        XCTAssertEqual(record.offlinePost?.type, "video")
    }

    func testVideoDownloadRejectsNonVideoPayloads() {
        let response = HTTPURLResponse(url: URL(string: "https://example.invalid/video.mp4")!,
                                       statusCode: 200, httpVersion: nil,
                                       headerFields: ["Content-Type": "application/octet-stream"])!
        let bad = [Data(), Data([0xFF, 0xD8, 0xFF]),
                   Data("RIFF1234WEBP".utf8), Data("1234ftypavif".utf8),
                   Data("#EXTM3U\n#EXTINF:5".utf8), Data("<html>error</html>".utf8)]
        for header in bad {
            XCTAssertNotNil(DownloadResponseValidator.failure(response: response, header: header, expectedVideo: true))
        }
        XCTAssertNil(DownloadResponseValidator.failure(response: response,
            header: Data("1234ftypisom".utf8), expectedVideo: true))
    }

    @MainActor func testFavoritesNewestFirstUsesLikeTimeAcrossProviders() {
        let posts = [
            Post(key: "rule34:900", id: "900", provider: "Rule34"),
            Post(key: "kemono:1", id: "1", provider: "Kemono"),
            Post(key: "coomer:7", id: "7", provider: "Coomer"),
            Post(key: "hhaven:old", id: "old", provider: "hhaven")
        ]
        let collection = Dictionary(uniqueKeysWithValues: posts.map { ($0.stableID, $0) })
        let dates: [String: FavoriteMeta] = [
            "rule34:900": .init(liked: true, updatedAt: 100),
            "kemono:1": .init(liked: true, updatedAt: 300),
            "coomer:7": .init(liked: true, updatedAt: 200)
        ]
        let ordered = AppStore.sortFavoritesNewestFirst(collection, metadata: dates)
        XCTAssertEqual(ordered.map(\.stableID), ["kemono:1", "coomer:7", "rule34:900", "hhaven:old"])
    }
    func testCoreMLFastPathRequiresRealMemoryHeadroom() {
        let gib = UInt64(1_024 * 1_024 * 1_024)
        XCTAssertFalse(StudioCoreMLPerformance.useFastPath(physicalBytes: 4 * gib, availableBytes: 4 * gib))
        XCTAssertFalse(StudioCoreMLPerformance.useFastPath(physicalBytes: 8 * gib, availableBytes: 2 * gib))
        XCTAssertTrue(StudioCoreMLPerformance.useFastPath(physicalBytes: 16 * gib, availableBytes: 6 * gib))
    }
    @MainActor func testDownloadsRestoreNewestFirstAcrossProviders() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let oldest = DownloadRecord(key: "rule34:1", provider: "Rule34", postID: "1", title: "oldest", tags: [], thumbnailRemoteURL: "", localMediaPath: "", kind: .file, state: .complete, progress: 1, createdAt: Date(timeIntervalSince1970: 100))
        let newest = DownloadRecord(key: "kemono:3", provider: "Kemono", postID: "3", title: "newest", tags: [], thumbnailRemoteURL: "", localMediaPath: "", kind: .file, state: .complete, progress: 1, createdAt: Date(timeIntervalSince1970: 300))
        let middle = DownloadRecord(key: "coomer:2", provider: "Coomer", postID: "2", title: "middle", tags: [], thumbnailRemoteURL: "", localMediaPath: "", kind: .file, state: .complete, progress: 1, createdAt: Date(timeIntervalSince1970: 200))
        try JSONEncoder().encode([oldest, newest, middle]).write(to: dir.appendingPathComponent("downloads.json"))
        let manager = DownloadManager(resolver: MediaResolver(api: QuicktickAPIClient()), directory: dir)
        XCTAssertEqual(manager.records.map(\.key), [newest.key, middle.key, oldest.key])
    }

    func testDownloadShuffleKeepsItsDeckThroughProgressAndCatalogUpdates() {
        let records = (1...4).reversed().map { id in
            DownloadRecord(key: "rule34:\(id)", provider: "Rule34", postID: "\(id)",
                title: "Saved \(id)", tags: [], thumbnailRemoteURL: "",
                kind: .file, state: .complete, progress: 1,
                createdAt: Date(timeIntervalSince1970: Double(id)))
        }
        var order = DownloadShuffleOrder()
        XCTAssertEqual(order.ordered(records).map(\.key), records.map(\.key))

        order.shuffle(records: records)
        let shuffled = order.ordered(records).map(\.key)
        XCTAssertTrue(order.isShuffled)
        XCTAssertEqual(Set(shuffled), Set(records.map(\.key)))

        var progressUpdate = records
        progressUpdate[0].progress = 0.75
        XCTAssertEqual(order.ordered(progressUpdate).map(\.key), shuffled,
                       "Background download progress must never reshuffle saved posts")

        let addition = DownloadRecord(key: "erome:new", provider: "Erome", postID: "new",
            title: "New download", tags: [], thumbnailRemoteURL: "", kind: .file,
            state: .complete, progress: 1, createdAt: .now)
        let expanded = [addition] + records
        order.reconcile(records: expanded)
        XCTAssertEqual(order.ordered(expanded).map(\.key), shuffled + [addition.key],
                       "New downloads should join the end of an existing shuffled deck")

        let removed = expanded.filter { $0.key != shuffled[1] }
        order.reconcile(records: removed)
        XCTAssertEqual(order.ordered(removed).map(\.key),
                       (shuffled + [addition.key]).filter { $0 != shuffled[1] })

        order.restoreOriginalOrder()
        XCTAssertFalse(order.isShuffled)
        XCTAssertEqual(order.ordered(removed).map(\.key), removed.map(\.key))
    }

    func testLocalStateRoundTripAndUnknownVersionIsPreserved() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let storage = LocalStateStore(directory: dir)
        var state = LocalAppState(); state.resumePositions["rule34:1"] = 43
        state.snapshot.favoriteMeta["rule34:1"] = .init(liked: false, updatedAt: 12)
        try storage.save(state)
        XCTAssertEqual(try storage.load().resumePositions["rule34:1"], 43)
        state.version = 100; try storage.save(state)
        XCTAssertThrowsError(try storage.load())
        XCTAssertTrue(FileManager.default.fileExists(atPath: storage.url.path))
    }

    @MainActor func testDownloadMetadataReloadAndDeleteOnlyOwnedMedia() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let media = dir.appendingPathComponent("test.mp4")
        let untouched = dir.appendingPathComponent("another.mp4")
        try Data([1,2,3]).write(to: media); try Data([4]).write(to: untouched)
        let record = DownloadRecord(key: "rule34:1", provider: "Rule34", postID: "1", title: "fixture", tags: [], thumbnailRemoteURL: "", localMediaPath: media.path, kind: .file, state: .complete, progress: 1, createdAt: .now)
        try JSONEncoder().encode([record]).write(to: dir.appendingPathComponent("downloads.json"))
        let manager = DownloadManager(resolver: MediaResolver(api: QuicktickAPIClient()), directory: dir)
        XCTAssertEqual(manager.records.count, 1)
        manager.delete(record)
        XCTAssertFalse(FileManager.default.fileExists(atPath: media.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: untouched.path))
        XCTAssertTrue(DownloadManager(resolver: MediaResolver(api: QuicktickAPIClient()), directory: dir).records.isEmpty)
    }

    @MainActor func testBatchDeleteKeepsUnselectedDownloadsAndPersistsOnce() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        var fixtures: [DownloadRecord] = []
        for id in 1...3 {
            let media = root.appendingPathComponent("media-\(id).mp4")
            try Data([1, 2, 3]).write(to: media)
            fixtures.append(DownloadRecord(key: "rule34:\(id)", provider: "Rule34", postID: "\(id)",
                title: "File \(id)", tags: [], thumbnailRemoteURL: "", localMediaPath: media.path,
                kind: .file, state: .complete, progress: 1,
                createdAt: Date(timeIntervalSince1970: Double(id))))
        }
        try JSONEncoder().encode(fixtures).write(to: root.appendingPathComponent("downloads.json"))
        let manager = DownloadManager(resolver: MediaResolver(api: QuicktickAPIClient()), directory: root)
        manager.delete(keys: ["rule34:1", "rule34:3"])
        for _ in 0..<50 where manager.records.count != 1 {
            try await Task.sleep(for: .milliseconds(40))
        }
        XCTAssertEqual(manager.records.map(\.key), ["rule34:2"])
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("media-2.mp4").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("media-1.mp4").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("media-3.mp4").path))
        XCTAssertEqual(DownloadManager(resolver: MediaResolver(api: QuicktickAPIClient()), directory: root).records.map(\.key), ["rule34:2"])
    }

    @MainActor func testLegacyDownloadPathsSurviveRepeatedAppContainerChanges() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: base) }
        let first = base.appendingPathComponent("original/Downloads")
        let second = base.appendingPathComponent("updated/Downloads")
        let third = base.appendingPathComponent("updated-again/Downloads")
        let folder = first.appendingPathComponent("rule34_42")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let media = folder.appendingPathComponent("media.jpg")
        let thumbnail = folder.appendingPathComponent("thumbnail.jpg")
        try Data([0xFF, 0xD8, 0xFF]).write(to: media)
        try Data([0xFF, 0xD8]).write(to: thumbnail)
        var old = DownloadRecord(key: "rule34:42", provider: "Rule34", postID: "42", title: "Old image", tags: [], thumbnailRemoteURL: "", localMediaPath: media.path, kind: .file, state: .complete, progress: 1, createdAt: .now)
        old.thumbnailLocalPath = thumbnail.path
        try JSONEncoder().encode([old]).write(to: first.appendingPathComponent("downloads.json"))

        try FileManager.default.createDirectory(at: second.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: first, to: second)
        let restored = DownloadManager(resolver: MediaResolver(api: QuicktickAPIClient()), directory: second)
        XCTAssertEqual(restored.records.first?.localMediaPath, second.appendingPathComponent("rule34_42/media.jpg").path)
        XCTAssertEqual(restored.records.first?.thumbnailLocalPath, second.appendingPathComponent("rule34_42/thumbnail.jpg").path)
        XCTAssertNotNil(restored.records.first?.offlinePost)
        XCTAssertNotNil(restored.records.first?.exportURL)

        // Migration writes relative locations. A subsequent update works without
        // having to recognize the first installation's absolute sandbox path.
        let catalog = try JSONDecoder().decode(DownloadCatalog.self, from: Data(contentsOf: second.appendingPathComponent("downloads.json")))
        XCTAssertEqual(catalog.records.first?.localMediaPath, "quicktick-downloads:rule34_42/media.jpg")
        XCTAssertEqual(catalog.records.first?.thumbnailLocalPath, "quicktick-downloads:rule34_42/thumbnail.jpg")

        try FileManager.default.createDirectory(at: third.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: second, to: third)
        let restoredAgain = DownloadManager(resolver: MediaResolver(api: QuicktickAPIClient()), directory: third)
        XCTAssertEqual(restoredAgain.records.first?.localMediaPath, third.appendingPathComponent("rule34_42/media.jpg").path)
        XCTAssertNotNil(restoredAgain.records.first?.offlinePost)
    }

    @MainActor func testMissingCompletedDownloadRemainsInCatalogForRecovery() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let missing = DownloadRecord(key: "rule34:missing", provider: "Rule34", postID: "missing", title: "Missing file", tags: [], thumbnailRemoteURL: "", localMediaPath: "/old/container/media.jpg", kind: .file, state: .complete, progress: 1, createdAt: .now)
        try JSONEncoder().encode([missing]).write(to: dir.appendingPathComponent("downloads.json"))
        let manager = DownloadManager(resolver: MediaResolver(api: QuicktickAPIClient()), directory: dir)
        XCTAssertEqual(manager.records.count, 1)
        XCTAssertNil(manager.records[0].offlinePost)
        XCTAssertEqual(manager.records[0].state, .complete)
    }

    func testSystemManagedHLSPathsRebaseWithoutMovingPackage() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: base) }
        let home = base.appendingPathComponent("container-two")
        let package = home.appendingPathComponent("Library/com.apple.assets/clip.movpkg")
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        let formerID = UUID().uuidString
        let obsolete = "/var/mobile/Containers/Data/Application/\(formerID)/Library/com.apple.assets/clip.movpkg"
        let record = DownloadRecord(key: "video:42", provider: "Rule34", postID: "42", title: "HLS", tags: [], thumbnailRemoteURL: "", localMediaPath: obsolete, kind: .hlsPackage, state: .complete, progress: 1, createdAt: .now)
        let storage = DownloadPathStorage(root: home.appendingPathComponent("Library/Application Support/Quicktick/Downloads"), container: home)
        let recovered = storage.restore(record)
        XCTAssertEqual(recovered.localMediaPath, package.path)
        XCTAssertEqual(storage.persist(recovered).localMediaPath, "quicktick-container:Library/com.apple.assets/clip.movpkg")

        let nextHome = base.appendingPathComponent("container-three")
        try FileManager.default.moveItem(at: home, to: nextHome)
        let nextStorage = DownloadPathStorage(root: nextHome.appendingPathComponent("Library/Application Support/Quicktick/Downloads"), container: nextHome)
        XCTAssertEqual(nextStorage.restore(storage.persist(recovered)).localMediaPath,
                       nextHome.appendingPathComponent("Library/com.apple.assets/clip.movpkg").path)
    }
}


