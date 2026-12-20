import Foundation

struct ResolvedMedia: Codable, Sendable {
    var mediaUrl: String
    var type: String
    var mediaUrlURL: URL? { URL(string: mediaUrl) }
}

actor MediaResolver {
    let api: QuicktickAPIClient
    private struct Flight {
        let id: UUID
        let task: Task<ResolvedMedia, Error>
        var waiters: Set<UUID> = []
    }
    private var cache: [String: (ResolvedMedia, Date)] = [:]
    private var flights: [String: Flight] = [:]
    init(api: QuicktickAPIClient) { self.api = api }

    private func identity(_ post: Post) -> String { "\(post.stableID)|\(post.mediaUrl)|\(post.type)" }

    func resolve(_ post: Post, refresh: Bool = false,
                 hanimeVariant: Int = 0) async throws -> ResolvedMedia {
        try Task.checkCancellation()
        let key = identity(post)
        var source = post
        if refresh {
            // A retry supersedes any older prewarm, which must not repopulate
            // the cache or remove the replacement request's waiters.
            if Self.canResolveFreshURL(post.providerKey) { source.mediaUrl = "" }
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("--ui-testing"), URL(string: post.mediaUrl)?.isFileURL == true { source = post }
            #endif
            cache.removeValue(forKey: key)
            cache.removeValue(forKey: identity(source))
            flights.removeValue(forKey: key)?.task.cancel()
        } else if let (media, date) = cache[key], Date().timeIntervalSince(date) < 180 {
            return media
        }

        let waiter = UUID()
        let flight: Flight
        if var shared = flights[key] {
            shared.waiters.insert(waiter)
            flights[key] = shared
            flight = shared
        } else {
            let client = api
            let requestPost = source
            let task = Task<ResolvedMedia, Error> {
                #if DEBUG
                if ProcessInfo.processInfo.arguments.contains("--ui-testing"), URL(string: requestPost.mediaUrl)?.isFileURL == true {
                    return ResolvedMedia(mediaUrl: requestPost.mediaUrl, type: requestPost.type)
                }
                #endif
                return try await client.resolveMedia(requestPost, hanimeVariant: hanimeVariant, refreshArchive: refresh)
            }
            flight = Flight(id: UUID(), task: task, waiters: [waiter])
            flights[key] = flight
        }
        let flightID = flight.id
        return try await withTaskCancellationHandler {
            defer { finish(key, flightID: flightID, waiter: waiter, cancel: false) }
            let value = try await flight.task.value
            try Task.checkCancellation()
            guard flights[key]?.id == flightID else { throw CancellationError() }
            cache[key] = (value, .now)
            if cache.count > 40, let oldest = cache.min(by: { $0.value.1 < $1.value.1 })?.key {
                cache.removeValue(forKey: oldest)
            }
            return value
        } onCancel: {
            Task { await self.finish(key, flightID: flightID, waiter: waiter, cancel: true) }
        }
    }

    // Archive metadata refreshes need the original attachment path to select
    // the same file. Unknown sources also retain their only available URL.
    nonisolated static func canResolveFreshURL(_ provider: Provider?) -> Bool {
        guard let provider else { return false }
        return !provider.isArchive && provider != .nhentai
    }

    private func finish(_ key: String, flightID: UUID, waiter: UUID, cancel: Bool) {
        guard var flight = flights[key], flight.id == flightID,
              flight.waiters.remove(waiter) != nil else { return }
        if flight.waiters.isEmpty {
            if cancel { flight.task.cancel() }
            flights.removeValue(forKey: key)
        } else {
            flights[key] = flight
        }
    }
}

