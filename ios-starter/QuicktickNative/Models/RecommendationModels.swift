import Foundation
import CoreTransferable
import UniformTypeIdentifiers
import SwiftUI

extension UTType {
    static let quicktickProfile = UTType(exportedAs: "app.quicktick.recommendation-profile", conformingTo: .json)
}

/// Explicit, portable interests only. Never a Sync snapshot, credential store,
/// downloaded file, embedding cache or per-post viewing/search history.
struct RecommendationTransfer: Codable, Transferable, Sendable, Identifiable {
    var id: UUID = UUID()
    var format = "QuickTick recommendation profile"
    var version = 1
    var semanticVersion = "bge-micro-v2-3edf6d7-96-v1"
    var preferences: TasteSetup
    var exclusions: [String]
    var profiles: [String: RecommendationProfile]
    var semanticProfiles: [String: SemanticInterest]

    static var transferRepresentation: some TransferRepresentation {
        // AirDrop/Files require a real file, not an opaque Codable payload.
        FileRepresentation(exportedContentType: .quicktickProfile) { profile in
            let folder = FileManager.default.temporaryDirectory
                .appendingPathComponent("quicktick-profile-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let file = folder.appendingPathComponent("QuickTick-Recommendations.quicktickprofile")
            try JSONEncoder().encode(profile.validated()).write(to: file, options: .atomic)
            return SentTransferredFile(file)
        }
    }

    init(preferences: TasteSetup, exclusions: [String], state: RecommendationState, semanticProfiles: [String: SemanticInterest]) {
        self.preferences = preferences; self.exclusions = exclusions
        self.profiles = state.profiles.mapValues { profile in
            var safe = profile
            safe.recentSeen = []; safe.recentQueries = []; safe.stats = RecommendationStats()
            let retained = Set(safe.terms.keys)
            safe.related = safe.related.filter { retained.contains($0.key) }.mapValues { $0.filter { retained.contains($0.key) } }
            safe.negativeThemes = Dictionary(safe.negativeThemes.sorted { $0.value > $1.value }.prefix(512).map { ($0.key, $0.value) }, uniquingKeysWith: { first, _ in first })
            return safe
        }
        self.semanticProfiles = semanticProfiles
    }

    func validated() throws -> Self {
        let providers = Set(Provider.allCases.map(\.rawValue))
        func strings(_ values: [String], limit: Int) -> Bool { values.count <= limit && values.allSatisfy { !$0.isEmpty && $0.count <= 180 } }
        func numbers(_ values: [String: Double], limit: Int) -> Bool {
            values.count <= limit && values.allSatisfy { $0.key.count <= 180 && $0.value.isFinite && abs($0.value) <= 1_000_000 }
        }
        guard format == "QuickTick recommendation profile", version == 1,
              semanticVersion == "bge-micro-v2-3edf6d7-96-v1", (1...2).contains(preferences.version),
              Set(preferences.sources.keys).isSubset(of: providers), Set(profiles.keys).isSubset(of: providers),
              semanticProfiles.keys.allSatisfy({ key in providers.contains(key) || key.split(separator: "|").count == 2 && providers.contains(String(key.split(separator: "|").first ?? "")) && VisualDomain(rawValue: String(key.split(separator: "|").last ?? "")) != nil }), strings(exclusions, limit: 512) else {
            throw APIError.server("This is not a supported QuickTick recommendation profile.")
        }
        for taste in preferences.sources.values {
            guard strings(taste.into, limit: 40), strings(taste.notInto, limit: 40),
                  taste.into.allSatisfy({ $0.count <= 80 }), taste.notInto.allSatisfy({ $0.count <= 80 }),
                  taste.characterTags.count <= 40,
                  taste.characterTags.allSatisfy({ entry in
                      entry.key.count <= 80 && strings(entry.value, limit: 16)
                          && entry.value.allSatisfy { $0.count <= 80 }
                  }) else { throw APIError.invalidResponse }
        }
        for p in profiles.values {
            guard numbers(p.terms, limit: 140), numbers(p.negativeThemes, limit: 512), p.related.count <= 140,
                  p.related.allSatisfy({ $0.key.count <= 180 && numbers($0.value, limit: 140) }), p.termEvidence.count <= 140,
                  p.termEvidence.allSatisfy({ item in
                      item.key.count <= 180 && [item.value.positive, item.value.negative, item.value.search].allSatisfy { $0.isFinite && abs($0) <= 1_000_000 }
                  }) else { throw APIError.invalidResponse }
        }
        for p in semanticProfiles.values {
            guard [p.recent, p.longTerm, p.negative].allSatisfy({ vector in
                (vector.isEmpty || vector.count == 384) && vector.allSatisfy { $0.isFinite && abs($0) <= 100 }
            }), p.creators.count <= 48, p.creators.allSatisfy({ $0.key.count <= 180 && $0.value.isFinite && abs($0.value) <= 1 }),
                  p.updated.timeIntervalSince1970.isFinite, p.updated <= Date.now.addingTimeInterval(86400) else { throw APIError.invalidResponse }
        }
        // Strip any history/counters a foreign JSON file tried to include.
        var state = RecommendationState(); state.profiles = profiles
        return Self(preferences: preferences, exclusions: exclusions, state: state, semanticProfiles: semanticProfiles)
    }
}

/// Explicit Save to Files exporter. It uses the same JSON as AirDrop imports.
struct RecommendationProfileFile: FileDocument {
    static var readableContentTypes: [UTType] { [.quicktickProfile, .json] }
    static var writableContentTypes: [UTType] { [.quicktickProfile] }
    var profile: RecommendationTransfer

    init(profile: RecommendationTransfer) { self.profile = profile }
    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        profile = try RecommendationTransferReader.decode(data)
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        try FileWrapper(regularFileWithContents: JSONEncoder().encode(profile.validated()))
    }
}

actor RecommendationTransferReader {
    static func decode(_ data: Data) throws -> RecommendationTransfer {
        guard data.count <= 2 * 1024 * 1024 else { throw APIError.server("Recommendation profile exceeds the 2 MB limit.") }
        return try JSONDecoder().decode(RecommendationTransfer.self, from: data).validated()
    }
    func read(_ url: URL) throws -> RecommendationTransfer {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        guard url.isFileURL else { throw APIError.server("Select a QuickTick profile file.") }
        // iCloud/AirDrop file providers can omit fileSize until opened. Keep
        // the hard 2 MB limit on bytes actually read, not on optional metadata.
        if let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
           size > 2 * 1024 * 1024 {
            throw APIError.server("Select a QuickTick profile smaller than 2 MB.")
        }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        return try Self.decode(file.read(upToCount: 2 * 1024 * 1024 + 1) ?? Data())
    }
}

enum RecommendationEvent: Codable, Sendable, Equatable {
    case impression
    case like
    case unlike
    case less
    case download
    case quickSkip
    case watched(seconds: Double, completion: Double)
    case replay
    case complete
}

struct RecommendationStats: Codable, Sendable, Equatable {
    var impressions = 0
    var likes = 0
    var unlikes = 0
    var downloads = 0
    var less = 0
    var skips = 0
    var replays = 0
    var completions = 0
    var watchSeconds: Double = 0
}

struct RecommendationTermEvidence: Codable, Sendable, Equatable {
    var positive: Double = 0
    var negative: Double = 0
    var search: Double = 0
}

struct RecommendationProfile: Codable, Sendable, Equatable {
    var terms: [String: Double] = [:]
    var related: [String: [String: Double]] = [:]
    var negativeThemes: [String: Double] = [:]
    var termEvidence: [String: RecommendationTermEvidence] = [:]
    var recentQueries: [String] = []
    var recentSeen: [String] = []
    var stats = RecommendationStats()
    init() {}
    enum CodingKeys: String, CodingKey { case terms, related, negativeThemes, termEvidence, recentQueries, recentSeen, stats }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        terms = try c.decodeIfPresent([String: Double].self, forKey: .terms) ?? [:]
        related = try c.decodeIfPresent([String: [String: Double]].self, forKey: .related) ?? [:]
        negativeThemes = try c.decodeIfPresent([String: Double].self, forKey: .negativeThemes) ?? [:]
        termEvidence = try c.decodeIfPresent([String: RecommendationTermEvidence].self, forKey: .termEvidence) ?? [:]
        recentQueries = try c.decodeIfPresent([String].self, forKey: .recentQueries) ?? []
        recentSeen = try c.decodeIfPresent([String].self, forKey: .recentSeen) ?? []
        stats = try c.decodeIfPresent(RecommendationStats.self, forKey: .stats) ?? RecommendationStats()
    }
}

/// Small, fully local novelty model. Persisting what was *offered* (not just
/// watched) prevents page-one refreshes from serving the same cards again.
struct RecommendationNoveltyModel: Codable, Sendable, Equatable {
    var offered: [String] = []
    mutating func record(_ ids: [String]) {
        let incoming = Set(ids)
        offered.removeAll { incoming.contains($0) }
        offered.append(contentsOf: ids)
        if offered.count > 8192 { offered = Array(offered.suffix(8192)) }
    }
    func contains(_ id: String) -> Bool { offered.contains(id) }
}

/// Explicitly reversible negative feedback from fast vertical scrolling.
/// It is intentionally separate from irreversible thumbs-down and event-based
/// learning so scrolling back never produces a contradictory positive signal.
struct ReversibleSkipModel: Codable, Sendable, Equatable {
    struct Evidence: Codable, Sendable, Equatable {
        let id: String
        let provider: String
        let terms: [String]
    }
    var evidence: [Evidence] = []
    mutating func mark(_ sample: Evidence) {
        evidence.removeAll { $0.id == sample.id }
        evidence.append(sample)
        if evidence.lazy.filter({ $0.provider == sample.provider }).count > 128,
           let oldest = evidence.firstIndex(where: { $0.provider == sample.provider }) {
            evidence.remove(at: oldest)
        }
    }
    @discardableResult
    mutating func neutralize(_ id: String) -> Bool {
        let old = evidence.count
        evidence.removeAll { $0.id == id }
        return evidence.count != old
    }
    func contains(_ id: String) -> Bool { evidence.contains { $0.id == id } }
}

struct RecommendationState: Codable, Sendable, Equatable {
    static let currentVersion = 6
    var version: Int = currentVersion
    var profiles: [String: RecommendationProfile] = [:]
    var candidatePages: [String: Int] = [:]
    var contextualProfiles: [String: ContextTasteProfile] = [:]
    var scopedProfiles: [String: RecommendationProfile] = [:]
    var feedbackLedger: [String] = []
    var novelty = RecommendationNoveltyModel()
    var reversibleSkips = ReversibleSkipModel()
    init() {}
    enum CodingKeys: String, CodingKey { case version, profiles, candidatePages, contextualProfiles, scopedProfiles, feedbackLedger, novelty, reversibleSkips }
    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        version = try fields.decodeIfPresent(Int.self, forKey: .version) ?? 3
        profiles = try fields.decodeIfPresent([String: RecommendationProfile].self, forKey: .profiles) ?? [:]
        candidatePages = try fields.decodeIfPresent([String: Int].self, forKey: .candidatePages) ?? [:]
        contextualProfiles = try fields.decodeIfPresent([String: ContextTasteProfile].self, forKey: .contextualProfiles) ?? [:]
        scopedProfiles = try fields.decodeIfPresent([String: RecommendationProfile].self, forKey: .scopedProfiles) ?? [:]
        feedbackLedger = try fields.decodeIfPresent([String].self, forKey: .feedbackLedger) ?? []
        novelty = try fields.decodeIfPresent(RecommendationNoveltyModel.self, forKey: .novelty) ?? RecommendationNoveltyModel()
        reversibleSkips = try fields.decodeIfPresent(ReversibleSkipModel.self, forKey: .reversibleSkips) ?? ReversibleSkipModel()
    }

    func upgradedForCurrentRanking() -> Self {
        guard version < Self.currentVersion else { return self }
        var result = self
        result.version = Self.currentVersion
        return result.rebuildingCandidates()
    }

    func rebuildingCandidates() -> Self {
        var result = self
        // Invalidate only acquisition/candidate exposure. User intent,
        // explicit dislikes, watched history and visual profiles survive.
        result.candidatePages.removeAll()
        result.novelty.offered.removeAll()
        return result
    }
}

struct RecommendationItemPayload: Codable, Sendable, Equatable {
    var itemId: String
    var source: String
    var title: String
    var tags: [String]
    var type: String
    var timestamp: Int64
}

struct RecommendationRankResponse: Codable, Sendable, Equatable {
    var enabled: Bool?
    var available: Bool?
    var fallback: Bool?
    var order: [String]?
    var scores: [String: Double]?
    var error: String?
}

struct RecommendationFeedbackResponse: Codable, Sendable, Equatable {
    var enabled: Bool?
    var available: Bool?
    var fallback: Bool?
    var recorded: Bool?
    var feedbackType: String?
    var deleted: Bool?
    var reset: Bool?
    var error: String?
}


/// On-device RedGIFs niche discovery. Explicit saved Likes provide anchors;
/// co-occurrence among real RedGIFs posts suggests adjacent communities.
/// No user history leaves the device and an unliked niche never counts as a Like.
struct RedgifsNicheAffinity {
    private var liked: [String: Double] = [:]
    private var appearances: [String: Int] = [:]
    private var overlaps: [String: [String: Int]] = [:]

    var hasLikes: Bool { !liked.isEmpty }

    init(liked favorites: [Post], observed: [Post]) {
        let saved = Array(favorites.filter { $0.providerKey == .redgifs }.suffix(240))
        for post in saved {
            for term in Self.terms(post) { liked[term, default: 0] += 1 }
            if let niche = post.category, !niche.isEmpty {
                liked[Self.canonical(niche), default: 0] += 2
            }
        }
        var encountered = Set<String>()
        for post in saved + Array(observed.suffix(200)) where post.providerKey == .redgifs {
            guard encountered.insert(post.stableID).inserted else { continue }
            let terms = Self.terms(post)
            for term in terms { appearances[term, default: 0] += 1 }
            for (index, first) in terms.enumerated() {
                for second in terms.dropFirst(index + 1) {
                    overlaps[first, default: [:]][second, default: 0] += 1
                    overlaps[second, default: [:]][first, default: 0] += 1
                }
            }
        }
    }

    private static func canonical(_ raw: String) -> String {
        raw.lowercased().replacingOccurrences(
            of: #"[^a-z0-9]+"#, with: "", options: .regularExpression)
    }

    private static func terms(_ post: Post) -> [String] {
        let ignored: Set<String> = ["redgifs", "video", "videos", "gif", "gifs", "popular", "trending"]
        var result: [String] = [], seen = Set<String>()
        let raw = (post.category.map { [$0] } ?? []) + post.tags
        for value in raw.prefix(36) {
            let term = canonical(value)
            guard term.count >= 3, term.count <= 60,
                  !ignored.contains(term), seen.insert(term).inserted else { continue }
            result.append(term)
            if result.count == 16 { break }
        }
        return result
    }

    private func signals(for raw: String) -> (direct: Double, related: Double) {
        let key = Self.canonical(raw)
        let direct = 3.0 * log1p(liked[key] ?? 0)
        let frequency = Double(max(1, appearances[key] ?? 1))
        var related = 0.0
        for (neighbor, support) in overlaps[key] ?? [:] {
            guard let affinity = liked[neighbor], affinity > 0 else { continue }
            let neighborFrequency = Double(max(1, appearances[neighbor] ?? 1))
            let shared = Double(support)
            let strength = min(1.0, shared / 2) * shared / sqrt(frequency * neighborFrequency)
            related += log1p(affinity) * min(1, strength) * 1.8
        }
        return (direct, min(7.0, related))
    }

    func rankNiches(_ niches: [RedgifsNiche]) -> [RedgifsNiche] {
        guard hasLikes else { return niches }
        let rows = niches.enumerated().map { index, niche in
            let id = signals(for: niche.id)
            let title = signals(for: niche.name)
            return (index: index, niche: niche, direct: max(id.direct, title.direct),
                    related: max(id.related, title.related))
        }
        func ordered(_ items: [(index: Int, niche: RedgifsNiche, direct: Double, related: Double)]) -> [RedgifsNiche] {
            items.sorted {
                let lhs = $0.direct + $0.related
                let rhs = $1.direct + $1.related
                return lhs == rhs ? $0.index < $1.index : lhs > rhs
            }.map(\.niche)
        }
        var favorites = ordered(rows.filter { $0.direct > 0 })
        var discoveries = ordered(rows.filter { $0.direct == 0 && $0.related > 0 })
        let other = ordered(rows.filter { $0.direct == 0 && $0.related == 0 })
        var result: [RedgifsNiche] = []
        // Two familiar communities followed by one related new one prevents
        // recommendations from becoming a loop of already liked niches.
        while !favorites.isEmpty || !discoveries.isEmpty {
            for _ in 0..<2 where !favorites.isEmpty { result.append(favorites.removeFirst()) }
            if !discoveries.isEmpty { result.append(discoveries.removeFirst()) }
        }
        return result + other
    }

    /// Related tags not directly liked yet. Search these as ordinary public
    /// RedGIFs text queries; only the real niche catalog uses niche: routes.
    func relatedSearchTerms(limit: Int = 8) -> [String] {
        guard hasLikes, limit > 0 else { return [] }
        return Array(overlaps.keys.filter { liked[$0] == nil && signals(for: $0).related > 0 }
            .sorted { left, right in
                let a = signals(for: left).related
                let b = signals(for: right).related
                return a == b ? left < right : a > b
            }.prefix(limit))
    }

    func rankPosts(_ posts: [Post]) -> [Post] {
        guard hasLikes else { return posts }
        let rows = posts.enumerated().map { index, post -> (index: Int, post: Post, score: Double) in
            let strengths = Self.terms(post)
                .map { term -> Double in let result = signals(for: term); return result.direct + result.related }
                .sorted(by: >)
            var score = 0.0
            for (position, value) in strengths.prefix(5).enumerated() {
                score += value / (1 + Double(position) * 0.7)
            }
            return (index, post, score)
        }
        return rows.sorted { left, right in
            let l = left.score - Double(left.index) * 0.025
            let r = right.score - Double(right.index) * 0.025
            return l == r ? left.index < right.index : l > r
        }.map(\.post)
    }
}
