import SwiftUI
import AVFoundation
import Combine
import SafariServices
import UIKit

struct CommentsView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let post: Post
    @State private var page: CommentPage?
    @State private var error: String?
    @State private var writeInApp = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Image(systemName: "bubble.left.and.bubble.right.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 35, height: 35)
                        .background(AppTheme.gradient, in: RoundedRectangle(cornerRadius: 12))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Comments")
                            .font(.system(size: 19, weight: .bold, design: .rounded))
                        if let page, page.available {
                            Text("\(page.items.count) replies")
                                .font(.caption)
                                .foregroundStyle(AppTheme.secondaryLabel)
                        }
                    }
                    Spacer()
                    Button { dismiss() } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(AppTheme.secondaryLabel)
                            .frame(width: 32, height: 32)
                            .background(AppTheme.elevatedSurface, in: Circle())
                    }
                    .accessibilityLabel("Close comments")
                }
                .padding(.horizontal, 19)
                .padding(.top, 21)
                .padding(.bottom, 12)

                Rectangle().fill(AppTheme.border).frame(height: 1)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        if let error {
                            statusView(icon: "wifi.exclamationmark", title: "Comments unavailable", detail: error)
                        } else if let page {
                            if !page.available {
                                statusView(icon: "bubble.left", title: "Comments unavailable",
                                           detail: page.message ?? "This source does not provide comments.")
                            } else if page.items.isEmpty {
                                statusView(icon: "bubble.left", title: "No comments yet",
                                           detail: "There are no comments to show.")
                            }
                            ForEach(page.items) { comment in
                                HStack(alignment: .top, spacing: 11) {
                                    Text(String(comment.author.prefix(1)).uppercased())
                                        .font(.system(size: 14, weight: .bold, design: .rounded))
                                        .foregroundStyle(AppTheme.accent)
                                        .frame(width: 35, height: 35)
                                        .background(AppTheme.accent.opacity(0.12), in: Circle())
                                    VStack(alignment: .leading, spacing: 6) {
                                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                                            Text(comment.author.isEmpty ? "Anonymous" : comment.author)
                                                .font(.system(size: 13, weight: .bold, design: .rounded))
                                                .lineLimit(1)
                                            Spacer(minLength: 5)
                                            Text(comment.createdAt)
                                                .font(.system(size: 10, weight: .medium))
                                                .foregroundStyle(AppTheme.secondaryLabel)
                                                .lineLimit(1)
                                        }
                                        Text(comment.body)
                                            .font(.system(size: 14))
                                            .foregroundStyle(.white.opacity(0.9))
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                }
                                .padding(13)
                                .background(AppTheme.surface, in: RoundedRectangle(cornerRadius: 17, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 17).stroke(AppTheme.border, lineWidth: 1))
                            }
                        } else {
                            HStack(spacing: 12) {
                                ProgressView().tint(AppTheme.accent)
                                Text("Loading comments…")
                                    .font(.subheadline)
                                    .foregroundStyle(AppTheme.secondaryLabel)
                            }
                            .frame(maxWidth: .infinity, minHeight: 130)
                        }
                    }
                    .frame(maxWidth: 650)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 13)
                }
                .scrollIndicators(.hidden)
                // Only Rule34 comments are intended as public source-site
                // replies. Its documented DAPI offers read-only comments;
                // publishing still requires Rule34's authenticated form.
                if post.providerKey == .rule34,
                   let source = URL(string: post.pageUrl), source.scheme == "https",
                   Provider.identifyPage(post.pageUrl) == .rule34 {
                    Button { writeInApp = true } label: {
                        Label("Write a public Rule34 comment", systemImage: "square.and.pencil")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 48)
                    }
                    .buttonStyle(.borderedProminent)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 4)
                    Text("Uses Rule34's own sign-in and posting form inside QuickTick. The public comments API does not support submitting replies.")
                        .font(.caption2).foregroundStyle(AppTheme.secondaryLabel)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 20)
                        .padding(.bottom, 10)
                    .sheet(isPresented: $writeInApp) { SourceWebsiteView(url: source).ignoresSafeArea() }
                }
            }
            .background(ThemeBackdrop())
            .toolbar(.hidden, for: .navigationBar)
        }
        .presentationDetents([.fraction(0.38), .large])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(28)
        .presentationBackground(AppTheme.canvas)
        .task {
            do { page = try await store.api.comments(post) }
            catch { self.error = error.localizedDescription }
        }
    }

    private func statusView(icon: String, title: String, detail: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 25, weight: .light))
                .foregroundStyle(AppTheme.accent)
            Text(title).font(.headline)
            Text(detail).font(.caption).foregroundStyle(AppTheme.secondaryLabel)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, minHeight: 150)
        .padding(22)
    }
}

/// The provider handles its own sign-in and comment submission. Safari's
/// in-app controller supports the provider's real web forms and cookie flows;
/// QuickTick does not store passwords or synthesize successful submissions.
struct SourceWebsiteView: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> SFSafariViewController {
        let settings = SFSafariViewController.Configuration()
        settings.entersReaderIfAvailable = false
        let browser = SFSafariViewController(url: url, configuration: settings)
        browser.dismissButtonStyle = .close
        return browser
    }

    func updateUIViewController(_ uiViewController: SFSafariViewController, context: Context) { }
}

struct TasteOnboardingView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var into = Set<String>()
    @State private var notInto = Set<String>()
    @State private var suggestedTags: [String] = []
    @State private var wdSuggestedTags = Set<String>()
    @State private var artistDraft = ""
    @State private var creditedArtists: [String] = []
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HStack(alignment: .center, spacing: 15) {
                        Image(systemName: "slider.horizontal.3")
                            .font(.system(size: 23, weight: .semibold))
                            .frame(width: 58, height: 58)
                            .background(AppTheme.gradient, in: RoundedRectangle(cornerRadius: 19))
                        VStack(alignment: .leading, spacing: 5) {
                            Text("Make QuickTick yours")
                                .font(.system(size: 27, weight: .bold, design: .rounded))
                            Text("Fine-tune what you love, without resetting what QuickTick has learned.")
                                .font(.subheadline).foregroundStyle(AppTheme.secondaryLabel)
                        }
                    }
                    .padding(.bottom, 4)
                    Label("Tuning \(store.selectedProvider.displayName)", systemImage: "sparkles")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppTheme.accent)
                        .padding(.horizontal, 12).padding(.vertical, 8)
                        .background(AppTheme.accent.opacity(0.13), in: Capsule())
                    TasteTagSection(preferred: true, selected: $into, opposite: $notInto,
                                    candidates: suggestedTags, provider: store.selectedProvider,
                                    wdCandidates: wdSuggestedTags)
                    artistPreferences
                    TasteTagSection(preferred: false, selected: $notInto, opposite: $into,
                                    candidates: suggestedTags, provider: store.selectedProvider,
                                    wdCandidates: wdSuggestedTags)
                    Label("Suggestions come from this source's own catalog and on-device visual learning. Your history remains private on this device.",
                          systemImage: "lock.shield")
                        .font(.caption).foregroundStyle(AppTheme.secondaryLabel)
                        .padding(.horizontal, 4)
                }
                .frame(maxWidth: 740).frame(maxWidth: .infinity)
                .padding(20)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(ThemeBackdrop())
            .navigationTitle("Your interests")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        store.setTaste(into: into.sorted(), notInto: notInto.sorted(), artists: creditedArtists)
                        dismiss()
                    }
                        .fontWeight(.semibold)
                        .accessibilityIdentifier("save-taste")
                }
            }
        }
        .presentationBackground(AppTheme.canvas)
        .onAppear {
            let taste = store.tasteChoice(for: store.selectedProvider)
            into = Set(taste.into); notInto = Set(taste.notInto)
            creditedArtists = taste.artists
            suggestedTags = TasteTagSuggestions.rank(learned: store.learnedInterests,
                favorites: Array(store.favorites.values.prefix(250)), posts: Array(store.posts.prefix(80)),
                provider: store.selectedProvider)
        }
        .task(id: store.selectedProvider) { await loadProviderInterests() }
    }

    @MainActor private func loadProviderInterests() async {
        let provider = store.selectedProvider
        let visualTags = await store.visual.discoveryTerms(provider: provider)
        let catalogPosts: [Post]
        if provider == .hanime {
            // Immersive may currently be empty even though the first-party
            // Hanime catalog contains usable categories and genres.
            let page = try? await store.api.posts(provider: .hanime,
                query: ParsedQuery(included: [], excluded: []),
                page: 1, sort: "popular")
            catalogPosts = page?.items ?? []
        } else { catalogPosts = [] }
        let niches: [RedgifsNiche]
        if provider == .redgifs {
            niches = (try? await store.api.redgifsNiches(limit: 24)) ?? []
        } else { niches = [] }
        guard !Task.isCancelled, store.selectedProvider == provider else { return }
        wdSuggestedTags = provider == .hanime ? Set(visualTags) : []
        suggestedTags = TasteTagSuggestions.rank(
            learned: store.learnedInterests,
            favorites: Array(store.favorites.values.prefix(250)),
            posts: Array(store.posts.prefix(80)) + catalogPosts, provider: provider,
            visual: visualTags, niches: niches)
    }

    private var artistPreferences: some View {
        VStack(alignment: .leading, spacing: 11) {
            Label(store.selectedProvider == .rule34 ? "Favorite artists" : "Artists & creators", systemImage: "paintbrush.pointed.fill")
                .font(.headline)
            Text("Enter credited artists you like. QuickTick compares their saved posts for recurring poses, actions and styles, while still exploring new creators.")
                .font(.caption).foregroundStyle(AppTheme.secondaryLabel)
            HStack(spacing: 8) {
                TextField("Artist or creator name", text: $artistDraft)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .onSubmit(addArtist)
                    .accessibilityIdentifier("taste-artist-input")
                Button("Add", action: addArtist)
                    .disabled(artistDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .buttonStyle(.borderedProminent)
            }
            if !creditedArtists.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(creditedArtists, id: \.self) { artist in
                            Button { creditedArtists.removeAll { $0 == artist } } label: {
                                Label(artist.replacingOccurrences(of: "_", with: " "), systemImage: "xmark.circle.fill")
                                    .font(.caption.weight(.semibold))
                                    .padding(.horizontal, 11).padding(.vertical, 9)
                                    .background(AppTheme.accent.opacity(0.16), in: Capsule())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Remove artist \(artist)")
                        }
                    }
                }
                Text(artistInsight)
                    .font(.caption).foregroundStyle(AppTheme.secondaryLabel)
            }
        }
        .padding(14)
        .background(AppTheme.surface, in: RoundedRectangle(cornerRadius: 18))
    }

    private func addArtist() {
        let name = TasteConcepts.canonical(artistDraft)
        guard !name.isEmpty, name.count <= 80, !creditedArtists.contains(name) else { return }
        creditedArtists.append(name)
        artistDraft = ""
    }

    private var artistInsight: String {
        let selected = Set(creditedArtists)
        let matches = store.favorites.values.filter { post in
            post.providerKey == store.selectedProvider &&
            !Set(ArtistAttribution.credited(in: post)).isDisjoint(with: selected)
        }
        guard !matches.isEmpty else {
            return "No saved likes from these credited artists yet. Their posts will help QuickTick learn the overlap."
        }
        var counts: [String: Int] = [:]
        for post in matches.prefix(180) {
            for facet in ActionSemantics.facets(post) { counts[facet, default: 0] += 1 }
            if let features = VisualFeatures.metadata(post) {
                for feature in features.attributes.keys where ["pose:", "style:", "clothing:", "setting:", "appearance:"].contains(where: feature.hasPrefix) {
                    counts[feature, default: 0] += 1
                }
            }
        }
        let common = counts.keys.sorted {
            counts[$0, default: 0] == counts[$1, default: 0] ? $0 < $1 : counts[$0, default: 0] > counts[$1, default: 0]
        }.prefix(3)
        return "\(matches.count) liked posts match. Common tagged traits: \(common.isEmpty ? "still learning" : common.joined(separator: ", "))."
    }
}

private struct TasteTagSection: View {
    @EnvironmentObject private var store: AppStore
    let preferred: Bool
    @Binding var selected: Set<String>
    @Binding var opposite: Set<String>
    let candidates: [String]
    let provider: Provider
    let wdCandidates: Set<String>
    @State private var draft = ""
    @State private var remote: [TagSuggestion] = []
    private var hue: Color { preferred ? AppTheme.accent : Color.orange }
    private var normalizedDraft: String {
        draft.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().replacingOccurrences(of: " ", with: "_")
    }
    private var matches: [String] {
        let pool = remote.map(\.value) + candidates
        var seen = Set<String>()
        let available = pool.filter { value in
            let tag = value.lowercased()
            guard !selected.contains(tag), !opposite.contains(tag), seen.insert(tag).inserted else { return false }
            return normalizedDraft.isEmpty || tag.contains(normalizedDraft)
        }
        if normalizedDraft.isEmpty { return Array(available.prefix(12)) }
        let starts = available.filter { $0.lowercased().hasPrefix(normalizedDraft) }
        let contains = available.filter { !$0.lowercased().hasPrefix(normalizedDraft) }
        return Array((starts + contains).prefix(12))
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(preferred ? "More like this" : "See less of this", systemImage: preferred ? "heart.fill" : "hand.thumbsdown.fill")
                .font(.headline).foregroundStyle(hue)
            Text(provider == .hanime
                 ? "Hanime catalog categories and WD Tagger visual attributes."
                 : provider == .redgifs
                 ? "RedGIFs communities (niches), clip tags and visual attributes."
                 : preferred ? "Choose subjects, characters, styles or scenes."
                 : "De-emphasize topics you dislike. Exact Rule34 tags can also be excluded.")
                .font(.caption).foregroundStyle(AppTheme.secondaryLabel)
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(AppTheme.secondaryLabel)
                TextField(preferred ? "Find an interest or tag" : "Find an unwanted tag", text: $draft)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .submitLabel(.done).onSubmit(addTyped)
                    .accessibilityIdentifier(preferred ? "positive-interest-input" : "negative-interest-input")
                Button(action: addTyped) {
                    Image(systemName: "plus").font(.subheadline.weight(.bold))
                        .frame(width: 38, height: 38)
                        .background(hue.opacity(0.18), in: RoundedRectangle(cornerRadius: 12))
                }
                .buttonStyle(.plain)
                .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityLabel(preferred ? "Add interest" : "Add exclusion")
            }
            .padding(.horizontal, 12).frame(minHeight: 54)
            .background(AppTheme.canvas, in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(AppTheme.border))

            if !selected.isEmpty {
                Text("YOUR \(preferred ? "INTERESTS" : "EXCLUSIONS")")
                    .font(.system(size: 10, weight: .bold, design: .rounded))
                    .tracking(1.3).foregroundStyle(AppTheme.secondaryLabel)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 135), spacing: 8)], spacing: 8) {
                    ForEach(selected.sorted(), id: \.self) { tag in
                        Button { selected.remove(tag) } label: {
                            HStack(spacing: 6) {
                                Text(label(for: tag))
                                    .lineLimit(1)
                                Image(systemName: "xmark.circle.fill")
                            }
                            .font(.caption.weight(.medium))
                            .foregroundStyle(hue)
                            .frame(maxWidth: .infinity, minHeight: 37)
                            .padding(.horizontal, 8)
                            .background(hue.opacity(0.12), in: Capsule())
                        }
                        .buttonStyle(.plain).accessibilityLabel("Remove \(tag)")
                    }
                }
            }
            if !matches.isEmpty {
                Text(normalizedDraft.isEmpty
                     ? (provider == .redgifs ? "NICHES & ATTRIBUTES" : provider == .hanime ? "HANIME TOPICS & WD TAGS" : "SUGGESTED FOR YOU")
                     : "MATCHING TAGS")
                    .font(.system(size: 10, weight: .bold, design: .rounded))
                    .tracking(1.3).foregroundStyle(AppTheme.secondaryLabel)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 145), spacing: 8)], spacing: 8) {
                    ForEach(matches, id: \.self) { tag in
                        Button { add(tag) } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "plus.circle.fill").foregroundStyle(hue)
                                Text(label(for: tag)).lineLimit(1)
                                Spacer(minLength: 0)
                            }
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 11)
                            .frame(minHeight: 39)
                            .background(AppTheme.canvas, in: Capsule())
                            .overlay(Capsule().stroke(AppTheme.border))
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("taste-suggestion-\(tag)")
                    }
                }
            }
        }
        .padding(16)
        .background(AppTheme.elevatedSurface, in: RoundedRectangle(cornerRadius: 22))
        .overlay(RoundedRectangle(cornerRadius: 22).stroke(AppTheme.border))
        .task(id: "\(provider.rawValue):\(draft)") {
            remote = []
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("--ui-testing") { return }
            #endif
            guard provider == .rule34, normalizedDraft.count >= 2 else { return }
            do {
                try await Task.sleep(for: .milliseconds(260))
                let values = try await store.api.suggestions(provider: provider, query: normalizedDraft)
                guard !Task.isCancelled else { return }
                remote = values
            } catch { if !Task.isCancelled { remote = [] } }
        }
    }
    private func addTyped() {
        let words = draft.components(separatedBy: CharacterSet(charactersIn: ",;\n"))
        for tag in TasteChoice.normalized(words) {
            add(provider == .rule34 ? tag.replacingOccurrences(of: " ", with: "_") : tag)
        }
        draft = ""
    }
    private func add(_ tag: String) {
        guard let normal = TasteChoice.normalized([tag]).first else { return }
        opposite.remove(normal)
        if selected.count < 40 { selected.insert(normal) }
    }
    private func label(for tag: String) -> String {
        if provider == .redgifs, let id = NativeProviderAPI.redgifsNicheID(tag) {
            return "Niche · " + id.replacingOccurrences(of: "-", with: " ").capitalized
        }
        let label = tag.replacingOccurrences(of: "_", with: " ")
        return provider == .hanime && wdCandidates.contains(tag)
            ? "WD · " + label : label
    }
}

enum TasteTagSuggestions {
    private static let lowSignal: Set<String> = [
        "1girl", "1girls", "2girls", "1boy", "2boys", "solo", "solo_focus", "multiple_girls",
        "highres", "absurdres", "score", "rating", "image", "video", "commentary_request",
        "artist_request", "tagme", "translation_request", "uncensored", "large_breasts",
        "breasts", "looking_at_viewer", "smile", "open_mouth", "simple_background",
        "white_background", "black_background", "blush", "long_hair", "short_hair",
        "16:9", "9:16", "1:1", "4:3", "2d", "3d", "animated_gif", "hires"
    ]

    static func isUseful(_ raw: String) -> Bool {
        let tag = raw.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        return tag.count >= 3 && tag.count <= 80 && !lowSignal.contains(tag)
            && !tag.hasPrefix("rating:") && !tag.hasPrefix("score:")
    }

    static func rank(learned: [String], favorites: [Post], posts: [Post], provider: Provider,
                     visual: [String] = [], niches: [RedgifsNiche] = []) -> [String] {
        var weights: [String: Int] = [:]
        func add(_ words: [String], weight: Int) {
            for raw in Set(words) {
                let tag = raw.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
                guard isUseful(tag) else { continue }
                weights[tag, default: 0] += weight
            }
        }
        add(learned, weight: 15)
        add(visual, weight: 12)
        for post in favorites where post.providerKey == provider {
            add(post.tags, weight: 5)
            if provider == .redgifs, let niche = post.category,
               let id = NativeProviderAPI.redgifsNicheID("niche:" + niche) {
                add(["niche:" + id], weight: 10)
            }
        }
        for post in posts where post.providerKey == provider {
            add(post.tags, weight: 1)
            if provider == .redgifs, let niche = post.category,
               let id = NativeProviderAPI.redgifsNicheID("niche:" + niche) {
                add(["niche:" + id], weight: 3)
            }
        }
        if provider == .redgifs { add(niches.map { "niche:" + $0.id }, weight: 8) }
        if provider == .rule34 {
            add(StarterTastePick.characters.flatMap(\.tags), weight: 2)
        } else if provider != .hanime && provider != .redgifs {
            add(StarterTastePick.keywords.flatMap(\.tags), weight: 2)
        }
        return weights.keys.sorted { lhs, rhs in
            weights[lhs] == weights[rhs] ? lhs < rhs : weights[lhs, default: 0] > weights[rhs, default: 0]
        }.prefix(120).map { $0 }
    }
}


/// A one-time native welcome flow. Credential secrets go to Keychain through
/// AppStore; only the non-secret completion flag goes to UserDefaults.

// Stable identities; previews must match the exact character and be non-explicit.
struct StarterTastePick: Identifiable, Sendable {
    let id: String
    let title: String
    let context: String
    let query: String
    let tags: [String]
    let symbol: String
    var suggestedAttributes: [String] = []
    static let characters: [Self] = [
        .init(id: "mario", title: "Mario", context: "Super Mario", query: "mario_(mario)", tags: ["mario_(mario)", "super_mario_bros"], symbol: "gamecontroller"),
        .init(id: "sonic", title: "Sonic", context: "Sonic", query: "sonic_the_hedgehog", tags: ["sonic_the_hedgehog"], symbol: "hare"),
        .init(id: "link", title: "Link", context: "Zelda", query: "link_(zelda)", tags: ["link_(zelda)", "the_legend_of_zelda"], symbol: "shield"),
        .init(id: "tifa", title: "Tifa Lockhart", context: "Final Fantasy", query: "tifa_lockhart", tags: ["tifa_lockhart", "final_fantasy"], symbol: "star.circle"),
        .init(id: "aerith", title: "Aerith Gainsborough", context: "Final Fantasy", query: "aerith_gainsborough", tags: ["aerith_gainsborough", "final_fantasy"], symbol: "star.circle"),
        .init(id: "rouge", title: "Rouge the Bat", context: "Sonic", query: "rouge_the_bat", tags: ["rouge_the_bat", "sonic_the_hedgehog"], symbol: "gamecontroller", suggestedAttributes: ["furry", "wings", "bodysuit"]),
        .init(id: "samus", title: "Samus Aran", context: "Metroid", query: "samus_aran", tags: ["samus_aran", "metroid"], symbol: "shield.lefthalf.filled"),
        .init(id: "bayonetta", title: "Bayonetta", context: "Bayonetta", query: "bayonetta", tags: ["bayonetta"], symbol: "crown"),
        .init(id: "lara", title: "Lara Croft", context: "Tomb Raider", query: "lara_croft", tags: ["lara_croft", "tomb_raider"], symbol: "mountain.2"),
        .init(id: "peach", title: "Princess Peach", context: "Super Mario", query: "princess_peach", tags: ["princess_peach", "super_mario_bros"], symbol: "crown"),
        .init(id: "shelly", title: "Shelly", context: "Brawl Stars", query: "shelly_brawl_stars", tags: ["shelly_brawl_stars", "brawl_stars"], symbol: "bolt"),
        .init(id: "colette", title: "Colette", context: "Brawl Stars", query: "colette_brawl_stars", tags: ["colette_brawl_stars", "brawl_stars"], symbol: "heart"),
        .init(id: "fishstick", title: "Fishstick", context: "Fortnite", query: "fishstick_fortnite", tags: ["fishstick_fortnite", "fortnite"], symbol: "fish"),
        .init(id: "knuckles", title: "Knuckles", context: "Sonic", query: "knuckles_the_echidna", tags: ["knuckles_the_echidna", "sonic_the_hedgehog"], symbol: "hare"),
        .init(id: "shadow", title: "Shadow", context: "Sonic", query: "shadow_the_hedgehog", tags: ["shadow_the_hedgehog", "sonic_the_hedgehog"], symbol: "moon.stars"),
        .init(id: "kratos", title: "Kratos", context: "God of War", query: "kratos", tags: ["kratos", "god_of_war"], symbol: "shield", suggestedAttributes: ["muscular_male", "beard", "armor"]),
        .init(id: "bowser", title: "Bowser", context: "Super Mario", query: "bowser", tags: ["bowser", "super_mario_bros"], symbol: "flame"),
        .init(id: "mercy", title: "Mercy", context: "Overwatch", query: "mercy_(overwatch)", tags: ["mercy_(overwatch)", "overwatch"], symbol: "cross.case"),
        .init(id: "chunli", title: "Chun-Li", context: "Street Fighter", query: "chun-li", tags: ["chun-li", "street_fighter"], symbol: "bolt"),
        .init(id: "jill", title: "Jill Valentine", context: "Resident Evil", query: "jill_valentine", tags: ["jill_valentine", "resident_evil"], symbol: "shield"),
        .init(id: "ahri", title: "Ahri", context: "League of Legends", query: "ahri", tags: ["ahri", "league_of_legends"], symbol: "sparkles"),
        .init(id: "twob", title: "2B", context: "NieR", query: "2b_(nier_automata)", tags: ["2b_(nier_automata)", "nier_automata"], symbol: "moon.stars"),
        .init(id: "shepard", title: "Commander Shepard", context: "Mass Effect", query: "commander_shepard", tags: ["commander_shepard", "mass_effect"], symbol: "star.circle"),
        .init(id: "yor", title: "Yor Forger", context: "Spy × Family", query: "yor_forger", tags: ["yor_forger", "spy_x_family"], symbol: "star"),
        .init(id: "robin", title: "Nico Robin", context: "One Piece", query: "nico_robin", tags: ["nico_robin", "one_piece"], symbol: "book"),
        .init(id: "motoko", title: "Motoko Kusanagi", context: "Ghost in the Shell", query: "kusanagi_motoko", tags: ["kusanagi_motoko", "ghost_in_the_shell"], symbol: "bolt"),
        .init(id: "faye", title: "Faye Valentine", context: "Cowboy Bebop", query: "faye_valentine", tags: ["faye_valentine", "cowboy_bebop"], symbol: "star"),
        .init(id: "riza", title: "Riza Hawkeye", context: "Fullmetal Alchemist", query: "riza_hawkeye", tags: ["riza_hawkeye", "fullmetal_alchemist"], symbol: "shield"),
        .init(id: "jaina", title: "Jaina Proudmoore", context: "Warcraft", query: "jaina_proudmoore", tags: ["jaina_proudmoore", "warcraft"], symbol: "snowflake"),
        .init(id: "leia", title: "Leia Organa", context: "Star Wars", query: "leia_organa", tags: ["leia_organa", "star_wars"], symbol: "star.circle"),
        .init(id: "storm", title: "Storm", context: "X-Men", query: "storm_(marvel)", tags: ["storm_(marvel)", "x-men"], symbol: "cloud.bolt"),
        .init(id: "widowmaker", title: "Widowmaker", context: "Overwatch", query: "widowmaker", tags: ["widowmaker", "overwatch"], symbol: "scope"),
        .init(id: "cammy", title: "Cammy", context: "Street Fighter", query: "cammy_white", tags: ["cammy_white", "street_fighter"], symbol: "bolt"),
        .init(id: "ada", title: "Ada Wong", context: "Resident Evil", query: "ada_wong", tags: ["ada_wong", "resident_evil"], symbol: "shield"),
        .init(id: "missfortune", title: "Miss Fortune", context: "League of Legends", query: "miss_fortune", tags: ["miss_fortune", "league_of_legends"], symbol: "star"),
        .init(id: "a2", title: "A2", context: "NieR", query: "a2_(nier_automata)", tags: ["a2_(nier_automata)", "nier_automata"], symbol: "moon.stars"),
        .init(id: "liara", title: "Liara T'Soni", context: "Mass Effect", query: "liara_t'soni", tags: ["liara_t'soni", "mass_effect"], symbol: "sparkles"),
        .init(id: "loid", title: "Loid Forger", context: "Spy × Family", query: "loid_forger", tags: ["loid_forger", "spy_x_family"], symbol: "person"),
        .init(id: "hancock", title: "Boa Hancock", context: "One Piece", query: "boa_hancock", tags: ["boa_hancock", "one_piece"], symbol: "crown"),
        .init(id: "yoruichi", title: "Yoruichi Shihōin", context: "Bleach", query: "shihouin_yoruichi", tags: ["shihouin_yoruichi", "bleach"], symbol: "bolt"),
        .init(id: "nina", title: "Nina Williams", context: "Tekken", query: "nina_williams", tags: ["nina_williams", "tekken"], symbol: "bolt")
    ]
    // Never use a different character, an unrated item or a video as a card.
    func preferredPreview(in posts: [Post]) -> Post? {
        posts.filter { post in
            guard post.providerKey == .rule34,
                  let rating = post.contentRating?.lowercased(),
                  ["g", "general", "s", "safe"].contains(rating),
                  ["image", "gif"].contains(post.type.lowercased()),
                  post.tags.contains(where: { $0.lowercased() == query.lowercased() })
            else { return false }
            return !post.previewImageURLs.isEmpty ||
                (post.type.lowercased() == "gif" && URL(string: post.mediaUrl)?.scheme == "https")
        }.sorted { a, b in
            a.score == b.score ? a.stableID < b.stableID : a.score > b.score
        }.first
    }

    // Suggestions are *options*, never personality assumptions derived from a
    // character's name. Only manually selected pairs influence rankings.
    static let dynamics: [(label: String, tag: String)] = [
        ("Femdom", "femdom"), ("Male dom", "male_dom"), ("Mommy", "mommy_dom"),
        ("Daddy", "daddy_dom"), ("Praise", "praise_kink"),
        ("Gentle femdom", "gentle_femdom"),
        ("Male sub", "male_submissive"), ("Female sub", "female_submissive")
    ]
    static let presentations: [(label: String, tag: String)] = [
        ("2D art", "2d"), ("3D", "3d"), ("Cosplay", "cosplay"),
        ("Animation", "animation"), ("Sketch", "sketch"), ("Pixel art", "pixel_art")
    ]
    static let keywords: [Self] = [
        .init(id: "cosplay", title: "Cosplay", context: "Characters and costumes", query: "cosplay", tags: ["cosplay"], symbol: "theatermasks"),
        .init(id: "animation", title: "Animation", context: "Animated videos", query: "animation", tags: ["animation"], symbol: "film"),
        .init(id: "dance", title: "Dance", context: "Dance videos", query: "dance", tags: ["dance"], symbol: "figure.dance"),
        .init(id: "roleplay", title: "Roleplay", context: "Themed scenes", query: "roleplay", tags: ["roleplay"], symbol: "sparkles.tv"),
        .init(id: "fitness", title: "Fitness", context: "Sports and movement", query: "fitness", tags: ["fitness"], symbol: "figure.strengthtraining.traditional"),
        .init(id: "lingerie", title: "Lingerie", context: "Style and outfits", query: "lingerie", tags: ["lingerie"], symbol: "hanger"),
        .init(id: "gaming", title: "Gaming", context: "Game-related clips", query: "gaming", tags: ["gaming"], symbol: "gamecontroller"),
        .init(id: "art", title: "Art", context: "Visual styles", query: "art", tags: ["art"], symbol: "paintpalette")
    ]
}


// General-audience reference artwork is independent of adult-provider credentials
// and is never used as a recommendation signal. Keep explicit source identity.
struct StarterReferenceArtwork: Sendable {
    let imageURL: URL
    let sourceURL: URL
    let credit: String
}

enum StarterReferenceCatalog {
    private static let articleTitles: [String: String] = [
        "mario": "Mario",
        "sonic": "Sonic the Hedgehog (character)",
        "link": "Link (The Legend of Zelda)",
        "tifa": "Tifa Lockhart",
        "aerith": "Aerith Gainsborough",
        "rouge": "Rouge the Bat",
        "samus": "Samus Aran",
        "bayonetta": "Bayonetta (character)",
        "lara": "Lara Croft",
        "peach": "Princess Peach",
        "knuckles": "Knuckles the Echidna",
        "shadow": "Shadow the Hedgehog",
        "kratos": "Kratos (God of War)",
        "bowser": "Bowser",
        "mercy": "Mercy (Overwatch)",
        "chunli": "Chun-Li",
        "jill": "Jill Valentine",
        "ahri": "Ahri",
        "twob": "2B (Nier: Automata)",
        "shepard": "Commander Shepard",
        "yor": "Yor Forger",
        "robin": "Nico Robin",
        "motoko": "Motoko Kusanagi",
        "faye": "Faye Valentine",
        "riza": "Riza Hawkeye",
        "jaina": "Jaina Proudmoore",
        "leia": "Princess Leia",
        "storm": "Storm (Marvel Comics)",
        "widowmaker": "Widowmaker (Overwatch)",
        "cammy": "Cammy",
        "ada": "Ada Wong",
        "missfortune": "Miss Fortune (League of Legends)",
        "a2": "A2 (Nier: Automata)",
        "liara": "Liara T'Soni",
        "loid": "Loid Forger",
        "hancock": "Boa Hancock",
        "yoruichi": "Yoruichi Shihōin",
        "nina": "Nina Williams"
    ]

    static func publisherArtwork(for id: String) -> StarterReferenceArtwork? {
        let image: String, page: String, credit: String
        switch id {
        case "tifa":
            image = "https://fyre.cdn.sewest.net/ffvii-hub/656a7b5c98774a5fd6a03324/tifa-headshot-xaaqZRyR2.png"
            page = "https://www.square-enix.com/ffvii/en-us/games/rebirth/characters/tifa-lockhart/"
            credit = "Square Enix"
        case "aerith":
            image = "https://fyre.cdn.sewest.net/ffvii-hub/656a7be9aed7bb35a2d07c8e/aerith-headshot-tu-jbMW8p.png"
            page = "https://www.square-enix.com/ffvii/en-us/games/rebirth/characters/aerith-gainsborough/"
            credit = "Square Enix"
        case "mario":
            image = "https://www.smashbros.com/assets_v2/img/fighter/mario/main.png"
            page = "https://www.smashbros.com/en_US/fighter/01.html"
            credit = "Nintendo"
        case "link":
            image = "https://www.smashbros.com/assets_v2/img/fighter/link/main.png"
            page = "https://www.smashbros.com/en_US/fighter/03.html"
            credit = "Nintendo"
        case "samus":
            image = "https://www.smashbros.com/assets_v2/img/fighter/samus/main.png"
            page = "https://www.smashbros.com/en_US/fighter/04.html"
            credit = "Nintendo"
        case "peach":
            image = "https://www.smashbros.com/assets_v2/img/fighter/peach/main.png"
            page = "https://www.smashbros.com/en_US/fighter/13.html"
            credit = "Nintendo"
        case "bowser":
            image = "https://www.smashbros.com/assets_v2/img/fighter/bowser/main.png"
            page = "https://www.smashbros.com/en_US/fighter/14.html"
            credit = "Nintendo"
        case "sonic":
            image = "https://www.smashbros.com/assets_v2/img/fighter/sonic/main.png"
            page = "https://www.smashbros.com/en_US/fighter/38.html"
            credit = "Nintendo"
        case "bayonetta":
            image = "https://www.smashbros.com/assets_v2/img/fighter/bayonetta/main.png"
            page = "https://www.smashbros.com/en_US/fighter/63.html"
            credit = "Nintendo"
        case "ahri":
            image = "https://ddragon.leagueoflegends.com/cdn/img/champion/loading/Ahri_0.jpg"
            page = "https://www.leagueoflegends.com/en-us/champions/ahri/"
            credit = "Riot Games"
        case "missfortune":
            image = "https://ddragon.leagueoflegends.com/cdn/img/champion/loading/MissFortune_0.jpg"
            page = "https://www.leagueoflegends.com/en-us/champions/missfortune/"
            credit = "Riot Games"
        default:
            return nil
        }
        guard let imageURL = URL(string: image), let sourceURL = URL(string: page) else { return nil }
        return StarterReferenceArtwork(imageURL: imageURL, sourceURL: sourceURL, credit: credit)
    }

    static func articleURL(for id: String) -> URL? {
        guard let title = articleTitles[id] else { return nil }
        var components = URLComponents()
        components.scheme = "https"
        components.host = "en.wikipedia.org"
        components.path = "/wiki/" + title.replacingOccurrences(of: " ", with: "_")
        return components.url
    }

    static func lookupURL(for id: String) -> URL? {
        guard let title = articleTitles[id] else { return nil }
        var components = URLComponents()
        components.scheme = "https"
        components.host = "en.wikipedia.org"
        components.path = "/w/api.php"
        components.queryItems = [
            .init(name: "action", value: "query"),
            .init(name: "format", value: "json"),
            .init(name: "formatversion", value: "2"),
            .init(name: "prop", value: "pageimages|pageprops"),
            .init(name: "piprop", value: "thumbnail|name"),
            .init(name: "pithumbsize", value: "640"),
            .init(name: "pilicense", value: "free"),
            .init(name: "titles", value: title)
        ]
        return components.url
    }

    // Reject redirects, franchise pages, disambiguation, non-image URLs,
    // obvious cosplay/merchandise photographs and unidentified pages.
    static func decode(_ data: Data, for id: String) -> StarterReferenceArtwork? {
        guard let title = articleTitles[id], let source = articleURL(for: id),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let query = root["query"] as? [String: Any],
              let pages = query["pages"] as? [[String: Any]],
              pages.count == 1, let page = pages.first,
              page["title"] as? String == title,
              page["missing"] == nil, page["redirect"] == nil,
              (page["pageprops"] as? [String: Any])?["disambiguation"] == nil,
              let name = page["pageimage"] as? String,
              !["cosplay", "cosplayer", "costume", "statue", "figurine", "amiibo", "logo", "icon"].contains(where: { name.lowercased().contains($0) }),
              let thumbnail = page["thumbnail"] as? [String: Any],
              let raw = thumbnail["source"] as? String, let url = URL(string: raw),
              url.scheme == "https", url.host == "upload.wikimedia.org",
              url.user == nil, url.password == nil, url.port == nil,
              ["png", "jpg", "jpeg", "webp"].contains(url.pathExtension.lowercased()) else { return nil }
        return StarterReferenceArtwork(imageURL: url, sourceURL: source, credit: "Wikimedia")
    }

    static func lookup(for id: String) async -> StarterReferenceArtwork? {
        guard let url = lookupURL(for: id) else { return nil }
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }
        var request = URLRequest(url: url)
        request.timeoutInterval = 10
        request.setValue("QuickTick/1.4 (character reference preview)", forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        guard let (data, response) = try? await session.data(for: request),
              !Task.isCancelled, data.count <= 256 * 1024,
              let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode),
              http.url?.host == "en.wikipedia.org" else { return nil }
        return decode(data, for: id)
    }
}

struct FirstRunSetupView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("quicktick-first-run-completed-v2") private var completed = false
    @State private var step = 0
    @State private var provider: Provider = .rule34
    @State private var rule34User = ""
    @State private var rule34Key = ""
    @State private var characters = ""
    @State private var artists = ""
    @State private var attributes = ""
    @State private var interests = ""
    @State private var avoid = ""
    @State private var saving = false
    @State private var setupMode: SetupMode = .simple
    @State private var selectedPicks: Set<String> = []
    @State private var selectedAttributes: Set<String> = []
    @State private var characterPairings: [String: Set<String>] = [:]
    @State private var focusedPick: String?
    @State private var cardExamples: [String: Post] = [:]
    @State private var checkedPreviewIDs = Set<String>()
    @State private var previewRetry = 0
    @State private var galleryFranchise: String?
    @State private var galleryLimit = 12
    private enum SetupMode: String, CaseIterable, Hashable, Sendable { case simple = "Simple", advanced = "Advanced" }
    private var suggestions: [StarterTastePick] {
        isRule34 ? StarterTastePick.characters : StarterTastePick.keywords
    }
    private var previewPick: StarterTastePick? {
        suggestions.first(where: { $0.id == focusedPick })
    }

    private var franchiseNames: [String] {
        Array(Set(suggestions.map(\.context))).sorted()
    }
    private var orderedGallery: [StarterTastePick] {
        guard isRule34 else { return suggestions }
        if let galleryFranchise { return suggestions.filter { $0.context == galleryFranchise } }
        // Round-robin worlds so the first screen is not dominated by one franchise.
        var order: [String] = []
        for pick in suggestions where !order.contains(pick.context) { order.append(pick.context) }
        let groups = Dictionary(grouping: suggestions, by: \.context)
        let rounds = groups.values.map(\.count).max() ?? 0
        var result: [StarterTastePick] = []
        for index in 0..<rounds {
            for name in order {
                if let group = groups[name], index < group.count { result.append(group[index]) }
            }
        }
        return result
    }
    private var galleryPicks: [StarterTastePick] {
        Array(orderedGallery.prefix(galleryLimit))
    }
    private var previewLoadPicks: [StarterTastePick] {
        var result = galleryPicks
        if let focused = previewPick, !result.contains(where: { $0.id == focused.id }) {
            result.insert(focused, at: 0)
        }
        return result
    }
    private var isRule34: Bool { provider == .rule34 }
    private let steps = 4
    private let spring = Animation.spring(response: 0.38, dampingFraction: 0.84)

    var body: some View {
        GeometryReader { geometry in
            VStack(spacing: 0) {
                HStack {
                    Label("QuickTick", systemImage: "sparkles")
                        .font(.system(.headline, design: .rounded, weight: .bold))
                    Spacer()
                    Text("\(step + 1) / \(steps)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }.padding(.horizontal, 24).padding(.top, 20)
                HStack(spacing: 6) {
                    ForEach(0..<steps, id: \.self) { index in
                        Capsule()
                            .fill(index <= step ? AnyShapeStyle(AppTheme.gradient) : AnyShapeStyle(Color.white.opacity(0.14)))
                            .frame(height: 4)
                    }
                }.padding(.horizontal, 24).padding(.top, 14)
                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        Group {
                            switch step {
                            case 0: welcome
                            case 1: access
                            case 2:
                                if setupMode == .simple { simpleInterests }
                                else { interestsPage }
                            default: finishPage
                            }
                        }
                        .id(step)
                        .transition(reduceMotion ? .opacity : .asymmetric(
                            insertion: .move(edge: .trailing).combined(with: .opacity),
                            removal: .move(edge: .leading).combined(with: .opacity)))
                    }
                    .frame(maxWidth: 560, alignment: .leading)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 24)
                    .padding(.top, 28)
                    .padding(.bottom, 28)
                }
                HStack(spacing: 12) {
                    if step > 0 {
                        Button("Back") { navigate(step - 1) }
                            .frame(minWidth: 88, minHeight: 52)
                            .buttonStyle(.bordered)
                    }
                    Button {
                        if step < steps - 1 {
                            if step == 1 && isRule34 && !rule34User.isEmpty && !rule34Key.isEmpty {
                                Task {
                                    saving = true
                                    await store.saveCredentials(user: rule34User, key: rule34Key,
                                                                session: "", remember: true)
                                    saving = false
                                    navigate(step + 1)
                                }
                            } else { navigate(step + 1) }
                        } else { Task { await finish() } }
                    } label: {
                        HStack(spacing: 8) {
                            if saving { ProgressView().tint(.white) }
                            Text(step == steps - 1 ? "Start QuickTick" : "Continue")
                            Image(systemName: step == steps - 1 ? "checkmark" : "arrow.right")
                        }
                        .font(.system(.headline, design: .rounded))
                        .frame(maxWidth: .infinity, minHeight: 52)
                        .foregroundStyle(.white)
                        .background(AppTheme.gradient, in: RoundedRectangle(cornerRadius: 18))
                    }
                    .buttonStyle(.plain)
                    .disabled(saving)
                    .accessibilityIdentifier("first-run-continue")
                }.padding(.horizontal, 24).padding(.vertical, 14)
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            .background(AppTheme.canvas.ignoresSafeArea())
        }
        .interactiveDismissDisabled()
        .preferredColorScheme(.dark)
        .onAppear { provider = store.selectedProvider }
    }

    private func navigate(_ next: Int) {
        withAnimation(reduceMotion ? nil : spring) { step = next }
    }

    private var welcome: some View {
        VStack(alignment: .leading, spacing: 22) {
            Image(systemName: "sparkles.tv")
                .font(.system(size: 58, weight: .light))
                .foregroundStyle(.white)
                .frame(width: 104, height: 104)
                .background(AppTheme.gradient, in: RoundedRectangle(cornerRadius: 28))
                .symbolEffect(.pulse, options: .repeating, isActive: !reduceMotion)
                .accessibilityHidden(true)
            Text("Your feed.\nYour taste.")
                .font(.system(size: 42, weight: .bold, design: .rounded))
                .tracking(-1.4)
            Text("A fast, private way to discover, watch, and save content from the sources you choose.")
                .foregroundStyle(.secondary)
            featureRow("sparkles", title: "Recommended", detail: "Learns characters, artist credits, style and what you avoid.")
            featureRow("play.rectangle.on.rectangle", title: "Immersive", detail: "Swipe through videos with previews and playback controls.")
            featureRow("heart.square", title: "Favorites", detail: "Save posts and shuffle your likes whenever you want.")
            featureRow("hand.draw", title: "Your controls", detail: "Tap videos to expand. Swipe down to close standard full screen; Immersive keeps vertical paging.")
            Text("Choose how to start")
                .font(.headline)
                .padding(.top, 4)
            Picker("Setup mode", selection: $setupMode) {
                ForEach(SetupMode.allCases, id: \.self) { mode in Text(mode.rawValue).tag(mode) }
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("first-run-mode")
            Text(setupMode == .simple
                ? "Simple: choose examples you like. See the important tags behind each pick."
                : "Advanced: enter characters, artists, attributes, interests and exclusions yourself.")
                .font(.subheadline).foregroundStyle(.secondary)
        }
    }

    private func featureRow(_ icon: String, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: icon).font(.title3)
                .frame(width: 44, height: 44)
                .background(AppTheme.elevatedSurface, in: RoundedRectangle(cornerRadius: 14))
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline)
                Text(detail).font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }

    private var access: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Choose your source")
                .font(.system(.largeTitle, design: .rounded, weight: .bold))
            Text("Each source uses its own search format. You can change this later.")
                .foregroundStyle(.secondary)
            Picker("Source", selection: $provider) {
                ForEach(Provider.allCases) { source in
                    Text(source.displayName).tag(source)
                }
            }
            .pickerStyle(.menu)
            .tint(AppTheme.accent)
            .padding(12)
            .background(AppTheme.elevatedSurface, in: RoundedRectangle(cornerRadius: 16))
            if isRule34 {
                VStack(alignment: .leading, spacing: 14) {
                    Label("Rule34 access", systemImage: "key.horizontal").font(.headline)
                    TextField("Rule34 user ID", text: $rule34User)
                        .textContentType(.username).textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .accessibilityIdentifier("first-run-rule34-user")
                    SecureField("Rule34 API key", text: $rule34Key)
                        .textContentType(.password)
                        .accessibilityIdentifier("first-run-rule34-key")
                    Text("Stored in iOS Keychain. Sent directly to Rule34 for API access, not to QuickTick recommendations.")
                        .font(.caption).foregroundStyle(.secondary)
                    if rule34User.isEmpty || rule34Key.isEmpty {
                        Label("You can continue without a key, but Rule34 posts will not load until you add credentials in Settings.", systemImage: "info.circle")
                            .font(.caption).foregroundStyle(.orange)
                    }
                }
                .textFieldStyle(.roundedBorder)
                .padding(16)
                .background(AppTheme.elevatedSurface, in: RoundedRectangle(cornerRadius: 20))
            } else {
                Label("This source uses keyword and title search. Rule34 credentials are not needed.", systemImage: "text.magnifyingglass")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }

    private var simpleInterests: some View {
        VStack(alignment: .leading, spacing: 17) {
            Text(isRule34 ? "Choose your characters" : "Which topics interest you?")
                .font(.system(.largeTitle, design: .rounded, weight: .heavy))
            Text(isRule34
                ? "Explore different worlds. Pick characters you recognize. Artwork loads automatically."
                : "Choose starter keywords for this source, or add your own words below.")
                .foregroundStyle(.secondary)
            if let focused = previewPick {
                simpleExample(focused)
                if isRule34, selectedPicks.contains(focused.id) {
                    DisclosureGroup("Character preferences") {
                        characterPairingSection(for: focused)
                    }
                    .tint(AppTheme.accent)
                }
            } else if isRule34 {
                if let featured = galleryPicks.first {
                    simpleExample(featured)
                }
            }
            HStack {
                Text(isRule34 ? "Character gallery" : "Explore topics")
                    .font(.headline)
                Spacer()
                Text("\(selectedPicks.count) selected")
                    .font(.caption.monospacedDigit().weight(.medium))
                    .foregroundStyle(AppTheme.accent)
            }
            if isRule34 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        franchiseFilter("All worlds", value: nil)
                        ForEach(franchiseNames, id: \.self) { name in
                            franchiseFilter(name, value: name)
                        }
                    }
                }
                .accessibilityIdentifier("simple-franchise-filters")
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 145), spacing: 12)], spacing: 12) {
                ForEach(galleryPicks) { pick in
                    Button {
                        if selectedPicks.contains(pick.id) { selectedPicks.remove(pick.id) }
                        else { selectedPicks.insert(pick.id) }
                        focusedPick = pick.id
                    } label: {
                        ZStack(alignment: .bottomLeading) {
                            StarterCinematicArtwork(pick: pick, post: cardExamples[pick.id], animate: false, retry: previewRetry)
                            LinearGradient(colors: [.clear, .black.opacity(0.35), .black.opacity(0.96)],
                                           startPoint: .center, endPoint: .bottom)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(pick.context.uppercased())
                                    .font(.system(size: 9, weight: .semibold)).tracking(1)
                                    .foregroundStyle(.white.opacity(0.75))
                                    .lineLimit(1)
                                Text(pick.title).font(.system(.headline, design: .rounded, weight: .bold))
                                    .foregroundStyle(.white).lineLimit(2)
                            }
                            .padding(12)
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: isRule34 ? 232 : 160)
                        .clipShape(RoundedRectangle(cornerRadius: 18))
                        .overlay(alignment: .topTrailing) {
                            Image(systemName: selectedPicks.contains(pick.id) ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 23, weight: .semibold))
                                .foregroundStyle(selectedPicks.contains(pick.id) ? AppTheme.accent : .white)
                                .padding(8)
                                .background(.black.opacity(0.55), in: Circle())
                                .padding(8)
                        }
                        .overlay(RoundedRectangle(cornerRadius: 18)
                            .stroke(selectedPicks.contains(pick.id) ? AppTheme.accent : AppTheme.border,
                                    lineWidth: selectedPicks.contains(pick.id) ? 2 : 1))
                    }
                    .buttonStyle(QuicktickPressStyle())
                    .accessibilityLabel(pick.title + ", " + pick.context)
                    .accessibilityAddTraits(selectedPicks.contains(pick.id) ? .isSelected : [])
                    .accessibilityIdentifier("simple-pick-\(pick.id)")
                }
            }
            .task(id: provider.rawValue + ":" + previewLoadPicks.map(\.id).joined(separator: ",") + ":\(previewRetry)") {
                await loadCardExamples(previewLoadPicks)
            }
            if isRule34 && galleryPicks.count < orderedGallery.count {
                Button {
                    galleryLimit += 12
                } label: {
                    Label("Show more characters", systemImage: "chevron.down")
                        .frame(maxWidth: .infinity, minHeight: 34)
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("simple-show-more-characters")
            }
            if isRule34 {
                if !selectedPicks.isEmpty {
                    Text("Related characters from the same franchises")
                        .font(.headline)
                    let selectedContexts = Set(suggestions.filter { selectedPicks.contains($0.id) }.map(\.context))
                    let related = suggestions.filter {
                        selectedContexts.contains($0.context) && !selectedPicks.contains($0.id)
                    }
                    if related.isEmpty {
                        Text("Choose more examples to see related characters.")
                            .font(.caption).foregroundStyle(.secondary)
                    } else {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 118), spacing: 8)], spacing: 8) {
                            ForEach(related) { pick in
                                Button("+ " + pick.title) {
                                    selectedPicks.insert(pick.id)
                                    focusedPick = pick.id
                                }
                                .buttonStyle(.bordered)
                            }
                        }
                    }
                }
                Text("Styles and attributes").font(.headline)
                Text("Choose only styles you actually prefer.")
                    .font(.caption).foregroundStyle(.secondary)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 118), spacing: 8)], spacing: 8) {
                    ForEach(["2d", "3d", "sketch", "pixel_art", "cosplay", "qipao", "3d_animation"], id: \.self) { tag in
                        Button {
                            if selectedAttributes.contains(tag) { selectedAttributes.remove(tag) }
                            else { selectedAttributes.insert(tag) }
                        } label: {
                            Label(tag.replacingOccurrences(of: "_", with: " "),
                                  systemImage: selectedAttributes.contains(tag) ? "checkmark.circle.fill" : "circle")
                        }
                        .buttonStyle(.bordered)
                        .tint(selectedAttributes.contains(tag) ? AppTheme.accent : .gray)
                    }
                }
            }
            input("Your own " + (isRule34 ? "tags and interests" : "keywords"),
                  subtitle: "Comma-separated; you can always change these later.",
                  placeholder: isRule34 ? "artist:your_favorite, character, attribute" : "Additional keywords or phrases",
                  text: $interests)
            input("Not into", subtitle: "Always exclude these tags or keywords from Recommended.",
                  placeholder: "Things to avoid", text: $avoid)
        }
    }

    private func franchiseFilter(_ title: String, value: String?) -> some View {
        Button {
            galleryFranchise = value
            galleryLimit = 12
            focusedPick = nil
        } label: {
            Text(title)
                .font(.subheadline.weight(.medium))
                .padding(.horizontal, 12).padding(.vertical, 9)
                .foregroundStyle(galleryFranchise == value ? Color.white : Color.secondary)
                .background(galleryFranchise == value ? AppTheme.accent : AppTheme.elevatedSurface, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(galleryFranchise == value ? .isSelected : [])
    }

    private func loadCardExamples(_ picks: [StarterTastePick]) async {
        guard isRule34, store.rememberedProviderAccess || (!rule34User.isEmpty && !rule34Key.isEmpty) else { return }
        let api = store.api
        let pending = picks.filter { !checkedPreviewIDs.contains($0.id) }
        for start in stride(from: 0, to: pending.count, by: 3) {
            guard !Task.isCancelled else { return }
            let batch = pending[start..<min(start + 3, pending.count)]
            await withTaskGroup(of: (String, Post?, Bool).self) { group in
                for pick in batch {
                    group.addTask {
                        guard !Task.isCancelled else { return (pick.id, nil, false) }
                        do {
                            let page = try await api.posts(provider: .rule34,
                                query: ParsedQuery(included: [pick.query, "rating:safe"], excluded: []),
                                page: 1, sort: "popular")
                            return (pick.id, pick.preferredPreview(in: page.items), true)
                        } catch { return (pick.id, nil, false) }
                    }
                }
                for await (id, preview, completed) in group {
                    guard !Task.isCancelled else { group.cancelAll(); return }
                    if completed { checkedPreviewIDs.insert(id) }
                    if let preview { cardExamples[id] = preview }
                }
            }
        }
    }

    private func characterPairingSection(for pick: StarterTastePick) -> some View {
        let looks = pick.suggestedAttributes.map { tag in
            (label: tag.replacingOccurrences(of: "_", with: " ").capitalized, tag: tag)
        }
        return VStack(alignment: .leading, spacing: 12) {
            Text("Pair tags with \(pick.title)").font(.headline)
            Text("Optional preferences for this character only. Dynamics such as femdom, mommy or praise aren't assumed from identity.")
                .font(.caption).foregroundStyle(.secondary)
            pairingChips(for: pick, title: "Dynamics", options: StarterTastePick.dynamics)
            pairingChips(for: pick, title: "Presentation", options: StarterTastePick.presentations)
            if !looks.isEmpty { pairingChips(for: pick, title: "Character-related attributes", options: looks) }
        }
        .padding(14)
        .background(AppTheme.elevatedSurface, in: RoundedRectangle(cornerRadius: 18))
        .accessibilityIdentifier("simple-character-pairings")
    }

    private func pairingChips(for pick: StarterTastePick, title: String,
                              options: [(label: String, tag: String)]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 7)], spacing: 7) {
                ForEach(options.indices, id: \.self) { index in
                    let option = options[index]
                    let isSelected = characterPairings[pick.query]?.contains(option.tag) == true
                    Button {
                        var selected = characterPairings[pick.query] ?? []
                        if isSelected { selected.remove(option.tag) }
                        else {
                            // Don't let one character request contradictory
                            // power directions or personas simultaneously.
                            if let facet = ActionSemantics.facet(option.tag),
                               ["power", "persona"].contains(ActionSemantics.axis(facet)) {
                                selected = selected.filter { tag in
                                    guard let other = ActionSemantics.facet(tag) else { return true }
                                    return ActionSemantics.axis(other) != ActionSemantics.axis(facet)
                                        || other == facet
                                }
                            }
                            selected.insert(option.tag)
                        }
                        characterPairings[pick.query] = selected
                    } label: {
                        Label(option.label, systemImage: isSelected ? "checkmark.circle.fill" : "plus.circle")
                            .font(.caption.weight(.medium))
                            .frame(maxWidth: .infinity, minHeight: 34)
                    }
                    .buttonStyle(.bordered)
                    .tint(isSelected ? AppTheme.accent : .gray)
                    .accessibilityIdentifier("simple-pair-\(pick.id)-\(option.tag)")
                }
            }
        }
    }

    private func simpleExample(_ pick: StarterTastePick) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            ZStack(alignment: .bottomLeading) {
                StarterCinematicArtwork(pick: pick, post: cardExamples[pick.id], animate: !reduceMotion, retry: previewRetry)
                LinearGradient(colors: [.clear, .black.opacity(0.25), .black.opacity(0.95)],
                               startPoint: .center, endPoint: .bottom)
                VStack(alignment: .leading, spacing: 5) {
                    Text("CHARACTER SPOTLIGHT")
                        .font(.caption2.weight(.bold)).tracking(2)
                        .foregroundStyle(.white.opacity(0.7))
                    Text(pick.title).font(.system(.largeTitle, design: .rounded, weight: .heavy))
                        .foregroundStyle(.white)
                    Text(pick.context).font(.subheadline.weight(.medium)).foregroundStyle(.white.opacity(0.8))
                }.padding(20)
            }
            .frame(height: 285)
            .clipShape(RoundedRectangle(cornerRadius: 22))
            HStack {
                Button {
                    if selectedPicks.contains(pick.id) { selectedPicks.remove(pick.id) }
                    else { selectedPicks.insert(pick.id) }
                    focusedPick = pick.id
                } label: {
                    Label(selectedPicks.contains(pick.id) ? "Selected" : "Select character",
                          systemImage: selectedPicks.contains(pick.id) ? "checkmark" : "plus")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 34)
                }
                .buttonStyle(.borderedProminent)
                .tint(AppTheme.accent)
                .accessibilityIdentifier("simple-featured-select")
            }
            if isRule34 {
                HStack {
                    if let source = StarterReferenceCatalog.publisherArtwork(for: pick.id)?.sourceURL
                        ?? StarterReferenceCatalog.articleURL(for: pick.id) {
                        Link("Character reference", destination: source)
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Retry previews", systemImage: "arrow.clockwise") {
                        checkedPreviewIDs = Set(cardExamples.keys)
                        previewRetry += 1
                    }.font(.caption).buttonStyle(.borderless)
                    .accessibilityIdentifier("simple-preview-retry")
                }
            }
            Text(pick.tags.map { "#" + $0 }.joined(separator: "  "))
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .background(AppTheme.elevatedSurface, in: RoundedRectangle(cornerRadius: 24))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("simple-example-post")
    }

    private var interestsPage: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Teach QuickTick your taste")
                .font(.system(.largeTitle, design: .rounded, weight: .bold))
            Text("Separate entries with commas. You can edit everything in Settings later.")
                .foregroundStyle(.secondary)
            if isRule34 {
                input("Characters", subtitle: "The fictional identities you like, not their animal names",
                    placeholder: "mario_(mario), sonic_the_hedgehog", text: $characters)
                input("Artists", subtitle: "Especially artists you trust for 3D",
                    placeholder: "artist_one, artist_two", text: $artists)
                input("Attributes", subtitle: "Visual styles and details",
                    placeholder: "2d, qipao, sketch", text: $attributes)
            }
            input("Interests and kinks", subtitle: isRule34 ? "Tag-based interests" : "Keywords, scenes and topics",
                placeholder: isRule34 ? "Your preferred tags" : "Your preferred keywords or phrases", text: $interests)
            input("Not into", subtitle: "Things you don't want recommended",
                placeholder: "Unwanted tags or keywords", text: $avoid)
        }
    }

    private func input(_ title: String, subtitle: String, placeholder: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title).font(.headline)
            Text(subtitle).font(.caption).foregroundStyle(.secondary)
            TextField(placeholder, text: text, axis: .vertical)
                .lineLimit(2...4)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .padding(12)
                .background(AppTheme.elevatedSurface, in: RoundedRectangle(cornerRadius: 14))
        }
    }

    private var finishPage: some View {
        VStack(alignment: .leading, spacing: 18) {
            Image(systemName: "checkmark.seal.fill")
                .font(.system(size: 64)).foregroundStyle(AppTheme.accent)
                .symbolEffect(.bounce, value: step)
            Text("You're ready")
                .font(.system(.largeTitle, design: .rounded, weight: .bold))
            Text("QuickTick starts with the interests you entered and learns from your likes, explicit dislikes, and browsing. Visual analysis runs in the background while the device is idle.")
                .foregroundStyle(.secondary)
            featureRow("hand.point.up.left", title: "Find something new", detail: "Search tags on Rule34; search words and titles on other providers.")
            featureRow("slider.horizontal.3", title: "Fine-tune", detail: "Change your interests, exclusions and provider access in Settings.")
            featureRow("square.and.arrow.up", title: "Bring your taste along", detail: "On your old device, open Settings → Transfer recommendations → Share / AirDrop profile, or export a .quicktickprofile file. On your new device, open the file with QuickTick or choose Import in Settings, then confirm.")
            featureRow("lock.shield", title: "Private by default", detail: "Your interests stay on this device until you deliberately share a profile file. Logins, downloads and browsing history are not included.")
        }
    }

    private func values(_ input: String) -> [String] {
        TasteChoice.normalized(input.components(separatedBy: CharacterSet(charactersIn: ",;\n")))
    }

    private func finish() async {
        guard !saving else { return }
        saving = true
        store.selectedProvider = provider
        if isRule34 && !rule34User.isEmpty && !rule34Key.isEmpty {
            await store.saveCredentials(user: rule34User, key: rule34Key,
                                        session: "", remember: true)
        }
        // A chosen character is an explicit character preference, not consent
        // to recommend every item from its franchise. Keep the parent tags
        // solely as contextual previews and optional related suggestions.
        let picks = suggestions.filter { selectedPicks.contains($0.id) }.map(\.query)
        let advanced = isRule34 ? values(characters) + values(artists) + values(attributes) : []
        let positive = setupMode == .simple
            ? (picks + (isRule34 ? Array(selectedAttributes) : []) + values(interests))
            : (advanced + values(interests))
        let selectedContexts = Dictionary(uniqueKeysWithValues: suggestions.compactMap { pick -> (String, [String])? in
            guard selectedPicks.contains(pick.id), let paired = characterPairings[pick.query], !paired.isEmpty else { return nil }
            return (pick.query, paired.sorted())
        })
        store.setTaste(into: Array(NSOrderedSet(array: positive).compactMap { $0 as? String }),
                       notInto: values(avoid), characterTags: selectedContexts)
        completed = true
        saving = false
    }
}

/// Coalesce collection geometry notifications without invalidating the list
/// at display refresh frequency. The cached timestamps are deliberately not
/// observable SwiftUI state.
private final class CollectionScrollSampling {
    var lastAnalysis = Date.distantPast
    var lastMotion = Date.distantPast
}

struct FavoritesView: View {
    @EnvironmentObject private var store: AppStore
    var scrollToTopRevision = 0
    var onImmersiveChange: (Bool) -> Void = { _ in }
    @State private var immersive = false
    @State private var rhythm = false
    @State private var activeID: String?
    @State private var shuffleLikes = false
    @State private var selectedProviderID: String?
    @State private var sortByProvider = false
    @State private var randomizedIDs: [String] = []
    @State private var searchText = ""
    @State private var orderedLikes: [Post] = []
    @State private var saved: [Post] = []
    @State private var matchingLikes: [Post] = []
    @State private var searching = false
    @State private var searchRevision = 0
    @State private var searchTask: Task<Void, Never>?
    @State private var scrollSampling = CollectionScrollSampling()
    private var availableProviders: [String] {
        CollectionProviderOrder.available(orderedLikes.map(\.provider))
    }
    private var collectionSubtitle: String {
        if searching { return "Searching your likes…" }
        if searchText.isEmpty && selectedProviderID == nil { return "\(saved.count) posts you love" }
        return "\(matchingLikes.count) of \(saved.count) liked posts"
    }
    private func refreshSavedLikes() {
        orderedLikes = store.newestFavorites
        let providerLikes = selectedProviderID.map { providerID in
            orderedLikes.filter { CollectionProviderOrder.key($0.provider) == providerID }
        } ?? orderedLikes
        if shuffleLikes {
            let byID = Dictionary(uniqueKeysWithValues: providerLikes.map { ($0.stableID, $0) })
            let alreadyShuffled = Set(randomizedIDs)
            saved = randomizedIDs.compactMap { byID[$0] }
                + providerLikes.filter { !alreadyShuffled.contains($0.stableID) }
        } else if sortByProvider {
            saved = providerLikes.enumerated().sorted { lhs, rhs in
                let a = CollectionProviderOrder.name(CollectionProviderOrder.key(lhs.element.provider))
                let b = CollectionProviderOrder.name(CollectionProviderOrder.key(rhs.element.provider))
                let comparison = a.localizedStandardCompare(b)
                return comparison == .orderedSame ? lhs.offset < rhs.offset : comparison == .orderedAscending
            }.map { $0.element }
        } else { saved = providerLikes }
        scheduleSearch()
    }
    private func scheduleSearch() {
        searchTask?.cancel()
        searchRevision &+= 1
        let revision = searchRevision
        let query = searchText
        let snapshot = saved
        guard !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            searching = false
            matchingLikes = snapshot
            return
        }
        searching = true
        searchTask = Task { @MainActor in
            do { try await Task.sleep(for: .milliseconds(90)) } catch { return }
            let result = await Task.detached(priority: .userInitiated) {
                CollectionSearch.filter(snapshot, query: query)
            }.value
            guard !Task.isCancelled, revision == searchRevision else { return }
            matchingLikes = result
            searching = false
        }
    }
    private func shuffleFavorites() {
        randomizedIDs = orderedLikes.map(\.stableID).shuffled()
        shuffleLikes = true
        sortByProvider = false
        activeID = nil
        refreshSavedLikes()
    }
    var body: some View {
        ZStack {
                GeometryReader { geometry in
                    ScrollViewReader { scrollProxy in
                    ScrollView {
                        LazyVStack(spacing: 18) {
                            HStack(spacing: 12) {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("Your collection")
                                        .font(.system(size: 30, weight: .bold, design: .rounded))
                                        .tracking(-1)
                                    Text(collectionSubtitle)
                                        .font(.subheadline).foregroundStyle(AppTheme.secondaryLabel)
                                }
                                Spacer()
                                Image(systemName: "heart.text.square.fill")
                                    .font(.system(size: 23))
                                    .foregroundStyle(.white)
                                    .frame(width: 48, height: 48)
                                    .background(AppTheme.gradient, in: RoundedRectangle(cornerRadius: 16))
                            }
                            .padding(.horizontal, 16)
                            .padding(.top, 14)
                            .id("favorites-feed-top")
                            CollectionSearchField(text: $searchText, placeholder: "Search likes",
                                                  identifier: "favorites-search", isSearching: searching)
                                .padding(.horizontal, 16)
                            HStack(spacing: 10) {
                                Menu {
                                    Button("All providers", systemImage: selectedProviderID == nil ? "checkmark" : "square.grid.2x2") {
                                        selectedProviderID = nil
                                        activeID = nil
                                        refreshSavedLikes()
                                    }
                                    ForEach(availableProviders, id: \.self) { id in
                                        Button(CollectionProviderOrder.name(id),
                                               systemImage: selectedProviderID == id ? "checkmark" : "square.grid.2x2") {
                                            selectedProviderID = id
                                            activeID = nil
                                            refreshSavedLikes()
                                        }
                                    }
                                } label: {
                                    Label(selectedProviderID.map(CollectionProviderOrder.name) ?? "All providers",
                                          systemImage: "line.3.horizontal.decrease")
                                        .font(.caption.weight(.semibold))
                                        .padding(.horizontal, 12).padding(.vertical, 9)
                                        .background(AppTheme.elevatedSurface, in: Capsule())
                                        .overlay(Capsule().stroke(AppTheme.border))
                                }
                                .accessibilityIdentifier("favorites-provider-filter")
                                Spacer()
                                if sortByProvider {
                                    Text("Provider A–Z").font(.caption).foregroundStyle(AppTheme.secondaryLabel)
                                }
                            }
                            .padding(.horizontal, 16)
                            if orderedLikes.isEmpty {
                                ContentUnavailableView("Save what you love", systemImage: "heart", description:
                                    Text("Your liked posts will stay here and help personalize Recommended and Create."))
                            } else if matchingLikes.isEmpty && !searching {
                                ContentUnavailableView("No matching likes", systemImage: "magnifyingglass", description:
                                    Text("Try a different title, artist, tag, or provider."))
                            }
                            ForEach(matchingLikes, id: \.stableID) { post in
                                FavoriteCachedCardRow(post: post,
                                    available: CGSize(width: min(680, geometry.size.width), height: geometry.size.height))
                                    .equatable()
                            }
                        }.frame(maxWidth: .infinity).padding(.bottom, 18)
                    }.coordinateSpace(name: "home-viewport")
                        .onPreferenceChange(HomeVisibleFrames.self) { frames in
                            guard store.activeTab == 2, store.isForeground, !immersive else { return }
                            let now = Date()
                            guard now.timeIntervalSince(scrollSampling.lastAnalysis) >= 0.10 else { return }
                            scrollSampling.lastAnalysis = now
                            if now.timeIntervalSince(scrollSampling.lastMotion) >= 0.3 {
                                scrollSampling.lastMotion = now
                                store.noteFeedMotion()
                            }
                            let bounds = CGRect(origin: .zero, size: geometry.size)
                            for (id, frame) in frames {
                                if let post = store.favorites[id], frame.height > 0,
                                   frame.intersection(bounds).height >= min(frame.height * 0.5, bounds.height * 0.5) {
                                    store.recordImpression(post)
                                }
                            }
                            if store.fullScreenPlaybackID == nil {
                                let playable = Set(frames.keys.filter { store.favorites[$0]?.isImmersiveMedia == true })
                                let key = VisiblePostSelector.select(frames: frames, viewport: bounds, current: store.inlinePlaybackID, eligible: playable)
                                if key != store.inlinePlaybackID { store.inlinePlaybackID = key }
                            }
                        }
                        .onChange(of: scrollToTopRevision) { _, _ in
                            immersive = false
                            activeID = nil
                            withAnimation(.easeOut(duration: 0.22)) {
                                scrollProxy.scrollTo("favorites-feed-top", anchor: .top)
                            }
                        }
                    }
                }
                .opacity(immersive ? 0 : 1)
                .allowsHitTesting(!immersive)
            if immersive {
                ImmersiveFeedView(posts: matchingLikes, offline: false, activePostID: $activeID,
                                  onClose: { immersive = false }, collectionTab: 2)
                    .transition(.move(edge: .trailing))
            }
        }
        .scrollContentBackground(.hidden)
        .background(ThemeBackdrop())
        .navigationTitle("Favorites")
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button { rhythm = true } label: { Label("Rhythm", systemImage: "waveform.path") }
                    .disabled(!matchingLikes.contains(where: { $0.providerKey == .rule34 }))
                    .accessibilityIdentifier("favorites-rhythm")
                Menu {
                    Button("Shuffle likes", systemImage: "shuffle") { shuffleFavorites() }
                    Button("Original order", systemImage: "list.bullet") {
                        shuffleLikes = false
                        sortByProvider = false
                        activeID = nil
                        refreshSavedLikes()
                    }
                    .disabled(!shuffleLikes && !sortByProvider)
                    Button("Provider A–Z", systemImage: "square.grid.2x2") {
                        shuffleLikes = false
                        sortByProvider = true
                        activeID = nil
                        refreshSavedLikes()
                    }
                    .disabled(sortByProvider)
                } label: {
                    Image(systemName: sortByProvider ? "line.3.horizontal.decrease.circle.fill" :
                                            (shuffleLikes ? "shuffle.circle.fill" : "shuffle"))
                        .frame(minWidth: 44, minHeight: 44)
                }
                .disabled(orderedLikes.isEmpty)
                .accessibilityLabel("Browse likes randomly")
                .accessibilityIdentifier("favorites-shuffle")
                Button(immersive ? "Feed" : "Immersive") {
                    activeID = nil
                    immersive.toggle()
                }
                .disabled(matchingLikes.isEmpty)
                .accessibilityIdentifier("favorites-immersive")
            }
        }
        .fullScreenCover(isPresented: $rhythm) {
            RhythmSessionView(posts: matchingLikes.filter { $0.providerKey == .rule34 }, offline: false)
        }
        .onAppear {
            refreshSavedLikes()
            onImmersiveChange(immersive)
        }
        .onReceive(store.$favorites) { _ in
            // @Published delivers its new value before didSet completes.
            // Advance one main-actor turn so newestFavorites reads the new
            // saved order and updated like timestamps.
            Task { @MainActor in
                await Task.yield()
                refreshSavedLikes()
            }
        }
        .onChange(of: immersive) { _, value in onImmersiveChange(value) }
        .onChange(of: searchText) { _, _ in activeID = nil; scheduleSearch() }
        .onDisappear { searchTask?.cancel(); onImmersiveChange(false) }
    }
}

/// A keyboard search or a scroll-impression update must not recreate every
/// unchanged favorite's decoded image and video surface.
private struct FavoriteCachedCardRow: View, Equatable {
    let post: Post
    let available: CGSize

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.post == rhs.post && lhs.available == rhs.available
    }

    var body: some View {
        PostCardView(post: post, available: available, playbackTab: 2)
    }
}

/// A local, reproducible snapshot of explicit favorite metadata. Never infer
/// a person's identity, a fictional character or a power dynamic from pixels.
struct TasteWrappedMoment: Identifiable {
    let id: String
    let label: String
    let appearances: Int
    let sample: Post
}

struct TasteWrappedCategory: Identifiable {
    let id: String
    let heading: String
    let symbol: String
    let moments: [TasteWrappedMoment]
}

enum TasteWrappedSummary {
    static func make(from favorites: [Post]) -> [TasteWrappedCategory] {
        let posts = Array(favorites.prefix(1_000))
        let sections: [(id: String, title: String, symbol: String)] = [
            ("tags", "These were your favorite tags", "tag.fill"),
            ("source", "Your favorite providers", "square.stack.3d.up"),
            ("creator", "Favorite creators", "person.crop.circle"),
            ("character", "Favorite characters", "person.crop.square"),
            ("franchise", "Favorite worlds", "globe.europe.africa"),
            ("artist", "Favorite artists", "paintbrush.pointed"),
            ("performer", "Tagged performers", "person.crop.rectangle"),
            ("theme", "Favorite scenes & styles", "photo.on.rectangle"),
            ("power", "Favorite dynamics", "bolt.heart"),
            ("action", "Favorite actions & poses", "figure.dance")
        ]
        var count: [String: Int] = [:]
        var sample: [String: Post] = [:]
        for post in posts {
            let features = VisualFeatures.metadata(post)
            let facets = ActionSemantics.facets(post)
            let attributes = features?.attributes.keys.map { $0 } ?? []
            let creditedCreator = post.creator?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let recognized: [String: [String]] = [
                "tags": Array(post.tags.prefix(128)),
                "source": [post.providerKey?.rawValue ?? post.provider],
                "creator": creditedCreator.isEmpty || creditedCreator.count > 80 ? [] : [creditedCreator],
                "character": (features?.subjects ?? []).filter { !$0.hasPrefix("performer:") },
                "franchise": features?.franchises ?? [],
                "artist": features?.artists ?? [],
                "performer": (features?.subjects ?? []).filter { $0.hasPrefix("performer:") },
                "theme": Array(Set(attributes.filter {
                    term in ["scene:", "camera:", "style:", "setting:", "interest:", "clothing:"]
                        .contains { term.hasPrefix($0) }
                } + (post.category.map { ["category:" + $0] } ?? []))),
                "power": facets.filter { $0.hasPrefix("power:") || $0.hasPrefix("role:") },
                "action": Array(Set(attributes.filter {
                    $0.hasPrefix("pose:") || $0.hasPrefix("act:") || $0.hasPrefix("scene:")
                }))
            ]
            for (section, terms) in recognized {
                for term in Set(terms.map { TasteConcepts.canonical($0) }) {
                    guard !term.isEmpty, term.count < 65 else { continue }
                    let key = section + "|" + term
                    count[key, default: 0] += 1
                    if sample[key] == nil ||
                        (sample[key]?.previewImageURLs.isEmpty == true && !post.previewImageURLs.isEmpty) {
                        sample[key] = post
                    }
                }
            }
        }
        return sections.compactMap { section -> TasteWrappedCategory? in
            let moments = count.compactMap { key, appearances -> TasteWrappedMoment? in
                let prefix = section.id + "|"
                guard key.hasPrefix(prefix), let post = sample[key] else { return nil }
                let raw = String(key.dropFirst(prefix.count))
                let display: String
                if section.id == "source", let provider = Provider.identify(raw) {
                    display = provider.displayName
                } else {
                    display = (raw.split(separator: ":").last.map(String.init) ?? raw)
                        .replacingOccurrences(of: "_", with: " ").capitalized
                }
                return TasteWrappedMoment(id: key,
                                          label: display,
                                          appearances: appearances, sample: post)
            }.sorted {
                $0.appearances == $1.appearances ? $0.label < $1.label : $0.appearances > $1.appearances
            }
            guard !moments.isEmpty else { return nil }
            return TasteWrappedCategory(id: section.id, heading: section.title,
                                        symbol: section.symbol, moments: Array(moments.prefix(3)))
        }
    }
}

/// Daily access is available in Settings; RootView celebrates the evolving
/// taste profile once per ISO calendar week when the app opens.
private struct WrappedClip: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let post: Post
    @State private var player: AVPlayer?
    @State private var ready = false

    var body: some View {
        ZStack {
            if let player, let item = player.currentItem {
                NativePlayerSurface(player: player, fill: false, ready: $ready, accessibilityID: "wrapped-video")
                    .opacity(ready ? 1 : 0)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.22), value: ready)
                    .onReceive(NotificationCenter.default.publisher(for: .AVPlayerItemDidPlayToEndTime, object: item)) { _ in
                        guard self.player === player else { return }
                        player.seek(to: .zero)
                        player.play()
                    }
            }
        }
        .task(id: post.stableID) {
            do {
                try await Task.sleep(for: .milliseconds(160))
                let resolved = try await store.resolver.resolve(post.playbackSource, refresh: false, hanimeVariant: 0)
                guard !Task.isCancelled, let url = URL(string: resolved.mediaUrl),
                      url.scheme == "https" || url.isFileURL else { return }
                let clip = AVPlayer(url: url)
                clip.isMuted = true
                clip.currentItem?.preferredForwardBufferDuration = 4
                player = clip
                clip.play()
            } catch { /* Keep the poster when a source cannot be resolved. */ }
        }
        .onDisappear {
            player?.pause()
            player = nil
            ready = false
        }
    }
}

struct TasteWrappedView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var weekly = false
    let onClose: () -> Void
    @State private var page = 0
    @State private var sections: [TasteWrappedCategory] = []
    @State private var likedCount = 0
    @State private var showingWeeklyLikes = false

    @State private var likes: [Post] = []
    @State private var revealed = false
    @State private var gallery = false
    @AppStorage(BirthdayProfile.nameKey) private var name = ""

    @State private var viewed: [Post] = []
    @State private var reel: [Post] = []
    private func highlights() -> [Post] {
        let visible = likes.filter { !$0.previewImageURLs.isEmpty || $0.type.lowercased() == "video" }
        let stills = visible.filter { $0.type.lowercased() == "image" }
        let other = visible.filter { $0.type.lowercased() != "image" }
        var picks: [Post] = []
        for index in 0..<5 {
            if index < stills.count { picks.append(stills[index]) }
            if index < other.count { picks.append(other[index]) }
        }
        return Array(picks.prefix(5)) + viewed
    }

    private var last: Int { reel.count + sections.count }
    private var period: String { showingWeeklyLikes ? "This week" : "All time" }
    private var signature: TasteWrappedMoment? {
        ["tags", "creator", "artist", "character", "franchise", "theme"].compactMap { id in
            sections.first { $0.id == id }?.moments.first
        }.filter { $0.appearances >= 2 }.max { $0.appearances < $1.appearances }
    }

    private func artwork(_ post: Post, fill: Bool = false) -> some View {
        GeometryReader { geo in
            CachedMediaImage(url: post.cardPreviewURL, alternatives: post.previewImageURLs,
                             pixels: 1200, fill: fill, placeholderTitle: post.provider)
                .frame(width: geo.size.width, height: geo.size.height)
                .clipped()
        }
        .accessibilityHidden(true)
    }

    private var hero: Post? {
        if page < reel.count { return reel[page] }
        if page < last { return sections[page - reel.count].moments.first?.sample }
        return signature?.sample ?? reel.first
    }

    @State private var displayedCount = 0

    private var backdrop: some View {
        ZStack {
            Color(white: 0.031)
            if revealed, let post = hero {
                artwork(post, fill: true).scaleEffect(1.2).blur(radius: 48, opaque: true).saturation(1.7)
                artwork(post)
                    .overlay {
                        if post.type.lowercased() == "video", !gallery, store.isForeground {
                            WrappedClip(post: post).id(post.stableID)
                        }
                    }
                    .mask(LinearGradient(stops: [
                        .init(color: .white, location: 0.56),
                        .init(color: .clear, location: 0.98)
                    ], startPoint: .top, endPoint: .bottom))
                    .padding(.horizontal, 8)
            } else {
                RadialGradient(colors: [Color(red: 0.66, green: 0.33, blue: 0.97), .clear],
                               center: .topTrailing, startRadius: 5, endRadius: 540)
                RadialGradient(colors: [Color(red: 1, green: 0.54, blue: 0.27),
                                        Color(red: 1, green: 0.216, blue: 0.373), .clear],
                               center: UnitPoint(x: -0.1, y: 0.6), startRadius: 0, endRadius: 350)
            }
            LinearGradient(stops: [
                .init(color: .black.opacity(0.75), location: 0),
                .init(color: .clear, location: 0.29),
                .init(color: .black.opacity(0.24), location: 0.48),
                .init(color: .black.opacity(0.96), location: 1)
            ], startPoint: .top, endPoint: .bottom)
            Canvas { context, size in
                var dots = Path()
                for i in 0..<8000 {
                    let x = CGFloat((i * 7919) % 8191) / 8191
                    let y = CGFloat((i * i * 31 + i) % 8209) / 8209
                    dots.addRect(CGRect(x: x * size.width, y: y * size.height, width: 1, height: 1))
                }
                context.fill(dots, with: .color(.white.opacity(0.095)))
            }.drawingGroup()
        }.ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true)
    }

    var body: some View {
        ZStack {
            ZStack {
                backdrop.id(revealed ? page : -1).transition(.opacity)
            }
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.55), value: page)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.55), value: revealed)
            VStack(spacing: 8) {
                HStack {
                    Text("QUICKTICK  /  WRAPPED").font(.caption.bold()).tracking(2)
                    Spacer()
                    Button(action: onClose) {
                        Image(systemName: "xmark").frame(width: 44, height: 44)
                            .background(.ultraThinMaterial, in: Circle())
                    }.accessibilityLabel("Close Wrapped")
                }
                if revealed {
                    ProgressView(value: Double(page + 1), total: Double(last + 1)).tint(.white)
                    TabView(selection: $page) {
                        ForEach(reel.indices, id: \.self) { i in
                            story(reel[i], index: i).tag(i)
                        }
                        ForEach(sections.indices, id: \.self) { i in
                            wrappedPage(sections[i]).tag(i + reel.count)
                        }
                        conclusion.tag(last)
                    }.tabViewStyle(.page(indexDisplayMode: .never))
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 18) {
                            Text(period.uppercased()).font(.caption.bold()).tracking(3)
                            Text(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                 ? "Your highlights" : "\(name), here’s your recap")
                                .font(.system(size: 50, weight: .black)).tracking(-2).minimumScaleFactor(0.6)
                            Text("\(displayedCount)").font(.system(size: 132, weight: .black))
                                .tracking(-6).contentTransition(.numericText(value: Double(displayedCount)))
                                .lineLimit(1).minimumScaleFactor(0.45)
                            Text(likedCount == 1 ? "post you liked" : "posts you liked").font(.title2)
                            Text(likes.isEmpty && viewed.isEmpty ? "Like a post to start your story." :
                                 "See your likes and posts you viewed this session.")
                                .foregroundStyle(.white.opacity(0.8))
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 32)
                    }
                }
                HStack {
                    if revealed {
                        Button("All likes") { gallery = true }.font(.subheadline.bold()).padding(.horizontal, 18).frame(minHeight: 48).background(.ultraThinMaterial, in: Capsule())
                        Spacer()
                    }
                    Button(revealed ? (page == last ? "Finish" : "Next") : (likes.isEmpty && viewed.isEmpty ? "Close" : "Reveal my recap")) {
                        if (likes.isEmpty && viewed.isEmpty) || (revealed && page == last) { onClose() }
                        else if !revealed { revealed = true }
                        else { withAnimation(reduceMotion ? nil : .easeOut(duration: 0.3)) { page += 1 } }
                    }.font(.headline).padding(.horizontal, 24).frame(minHeight: 48)
                        .background(.white, in: Capsule()).foregroundStyle(.black)
                }
            }.padding(.horizontal, 20).padding(.vertical, 8)
        }
        .background(.black).foregroundStyle(.white).preferredColorScheme(.dark)
        .sheet(isPresented: $gallery) {
            NavigationStack {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 145), spacing: 8)], spacing: 16) {
                        ForEach(likes, id: \.stableID) { post in
                            VStack(alignment: .leading) {
                                CachedMediaImage(url: post.cardPreviewURL, alternatives: post.previewImageURLs,
                                                 pixels: 420, fill: false, placeholderTitle: post.provider)
                                    .frame(height: 190).clipShape(RoundedRectangle(cornerRadius: 14))
                                Text(post.caption ?? post.creator ?? post.provider).font(.caption.bold()).lineLimit(2)
                                Text(post.provider).font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                    }.padding()
                }.navigationTitle("\(period) · \(likes.count)")
                    .toolbar { Button("Done") { gallery = false } }
            }
        }
        .onAppear {
            let recent = weekly ? store.wrappedWeeklyFavorites : []
            showingWeeklyLikes = !recent.isEmpty
            likes = showingWeeklyLikes ? recent : store.newestFavorites
            likedCount = likes.count
            let likedIDs = Set(store.newestFavorites.map(\.stableID))
            viewed = Array(store.wrappedViews.filter { !likedIDs.contains($0.stableID) }.prefix(4))
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.85)) { displayedCount = likedCount }
            reel = highlights()
            sections = TasteWrappedSummary.make(from: likes)
        }
        .accessibilityIdentifier("taste-wrapped")
    }

    private func story(_ post: Post, index: Int) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                let seen = viewed.contains { $0.stableID == post.stableID }
                Label(seen ? "Viewed this session" : "Liked · \(period)", systemImage: seen ? "eye" : "heart.fill")
                    .font(.subheadline.bold())
                Text(post.creator ?? post.provider).font(.system(size: 50, weight: .black)).tracking(-2).minimumScaleFactor(0.6)
                if let caption = post.caption { Text(caption).font(.headline).lineLimit(4) }
                if !post.tags.isEmpty {
                    Text(post.tags.prefix(3).map { "#" + $0 }.joined(separator: "  ")).font(.subheadline).lineLimit(2)
                }
                Text(post.providerKey?.displayName ?? post.provider).font(.caption.bold()).tracking(1)
            }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 20)
                .shadow(color: .black, radius: 5)
        }.defaultScrollAnchor(.bottom)
    }

    private func wrappedPage(_ section: TasteWrappedCategory) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text(section.heading.uppercased()).font(.caption.bold()).tracking(2)
                if let first = section.moments.first {
                    Text(first.label).font(.system(size: 46, weight: .black)).tracking(-1.8)
                        .lineLimit(2).minimumScaleFactor(0.6)
                    Label(first.appearances == 1 ? "1 like" : "\(first.appearances) likes", systemImage: "heart.fill")
                        .font(.headline)
                }
                ForEach(Array(section.moments.dropFirst())) { moment in
                    HStack(spacing: 12) {
                        CachedMediaImage(url: moment.sample.cardPreviewURL, alternatives: moment.sample.previewImageURLs,
                                         pixels: 180, fill: true, placeholderTitle: moment.label)
                            .frame(width: 54, height: 64).clipShape(RoundedRectangle(cornerRadius: 9))
                        Text(moment.label).font(.headline)
                        Spacer()
                        Label("\(moment.appearances)", systemImage: "heart.fill").font(.caption.bold())
                    }
                }
            }.padding(16).shadow(color: .black, radius: 5)
                .padding(.vertical, 12)
        }.defaultScrollAnchor(.bottom)
    }

    private var conclusion: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("YOUR TYPE").font(.caption.bold()).tracking(3)
                if let pick = signature {
                    Text(pick.label).font(.system(size: 50, weight: .black)).tracking(-2).minimumScaleFactor(0.6)
                    Text("\(pick.appearances) of your \(min(1000, likedCount)) most recent likes feature \(pick.label).")
                    if let theme = sections.first(where: { $0.id == "theme" })?.moments.first,
                       theme.id != pick.id, theme.appearances > 1 {
                        Text("You also came back to \(theme.label) across \(theme.appearances) posts.")
                    }
                } else {
                    Text("Still taking shape").font(.system(size: 50, weight: .black)).tracking(-2).minimumScaleFactor(0.6)
                    Text("No tag, creator, artist, character, world or style showed up twice in the available details.")
                }
                Text("Based on credits and tags from up to 1,000 likes · \(period)").font(.caption)
            }.frame(maxWidth: .infinity, alignment: .leading).padding(18)
                .shadow(color: .black, radius: 5).padding(.vertical, 12)
        }.defaultScrollAnchor(.bottom)
    }
}

private struct WrappedDrift: ViewModifier {
    let still: Bool
    @State private var zoom = false
    func body(content: Content) -> some View {
        content.scaleEffect(zoom && !still ? 1.065 : 1)
            .onAppear {
                guard !still else { return }
                withAnimation(.easeInOut(duration: 8)) { zoom = true }
            }
    }
}

enum BirthdayProfile {
    static let nameKey = "quicktick-birthday-display-name-v1"
    static let birthdateKey = "quicktick-birthday-date-v1"
    static let promptedKey = "quicktick-birthday-prompted-v1"
    static let greetedYearKey = "quicktick-birthday-greeted-year-v1"

    static func isBirthday(_ timestamp: Double, on date: Date = .now,
                           calendar: Calendar = .current) -> Bool {
        guard timestamp > 0, timestamp.isFinite else { return false }
        let birthday = Date(timeIntervalSince1970: timestamp)
        let birth = calendar.dateComponents([.month, .day], from: birthday)
        let today = calendar.dateComponents([.month, .day], from: date)
        return birth.month == today.month && birth.day == today.day
    }
}

/// Optional and device-local: no name or date is sent to a provider, synced
/// with favorites, included in exported profiles, or used for ad targeting.
struct BirthdayProfileEditor: View {
    @AppStorage(BirthdayProfile.nameKey) private var name = ""
    @AppStorage(BirthdayProfile.birthdateKey) private var birthdate = 0.0
    @State private var dateEnabled = false

    private var birthdaySelection: Binding<Date> {
        Binding(get: {
            birthdate > 0 ? Date(timeIntervalSince1970: birthdate) :
                Calendar.current.date(from: DateComponents(year: 2000, month: 1, day: 1)) ?? .now
        }, set: { birthdate = $0.timeIntervalSince1970 })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            TextField("How should QuickTick address you?", text: $name)
                .textInputAutocapitalization(.words)
                .autocorrectionDisabled()
                .padding(12)
                .background(AppTheme.surface, in: RoundedRectangle(cornerRadius: 12))
                .accessibilityIdentifier("birthday-name")
                .onChange(of: name) { _, value in
                    if value.count > 40 { name = String(value.prefix(40)) }
                }
            Toggle("Wish me a happy birthday", isOn: $dateEnabled)
                .padding(12)
                .background(AppTheme.surface, in: RoundedRectangle(cornerRadius: 12))
                .onChange(of: dateEnabled) { _, enabled in
                    if !enabled { birthdate = 0 }
                }
            if dateEnabled {
                DatePicker("Birthdate", selection: birthdaySelection,
                           in: ...Date(), displayedComponents: .date)
                    .datePickerStyle(.compact)
                    .padding(12)
                    .background(AppTheme.surface, in: RoundedRectangle(cornerRadius: 12))
                    .accessibilityIdentifier("birthday-date")
                if birthdate <= 0 {
                    Text("Choose your actual birthdate to enable the greeting.")
                        .font(.caption)
                        .foregroundStyle(AppTheme.secondaryLabel)
                }
            }
            Text("Optional. Your name and birthday stay on this device. You can change or remove them here anytime.")
                .font(.caption).foregroundStyle(AppTheme.secondaryLabel)
        }
        .onAppear { dateEnabled = birthdate > 0 }
    }
}

struct BirthdayCelebrationView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let name: String
    let onClose: () -> Void
    @State private var animated = false

    var body: some View {
        ZStack {
            ThemeBackdrop()
            LinearGradient(colors: [AppTheme.accent.opacity(0.37), .clear,
                                    AppTheme.palette.secondary.opacity(0.25)],
                           startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
            if !reduceMotion {
                GeometryReader { geometry in
                    ForEach(0..<26, id: \.self) { index in
                        let horizontal = CGFloat((index * 37 + 13) % 100) / 100
                        Image(systemName: index.isMultiple(of: 3) ? "sparkle" : "circle.fill")
                            .font(.system(size: CGFloat(9 + index % 9), weight: .semibold))
                            .foregroundStyle(index.isMultiple(of: 2)
                                ? AppTheme.accent : AppTheme.palette.secondary)
                            .position(x: geometry.size.width * horizontal,
                                      y: animated ? geometry.size.height + 30 : -30)
                            .animation(.linear(duration: Double(2.5 + Double(index % 8) * 0.3))
                                .repeatForever(autoreverses: false)
                                .delay(Double(index % 11) * 0.19), value: animated)
                    }
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
            VStack(spacing: 23) {
                Text("🎂").font(.system(size: 94))
                    .scaleEffect(animated && !reduceMotion ? 1.08 : 1)
                    .animation(.spring(response: 0.55, dampingFraction: 0.55)
                        .repeatCount(3, autoreverses: true), value: animated)
                Text("Happy Birthday\(name.isEmpty ? "!" : ",\n\(name)!")")
                    .font(.system(size: 43, weight: .bold, design: .rounded))
                    .multilineTextAlignment(.center)
                    .minimumScaleFactor(0.7)
                Text("Here's to another year of finding what you love.")
                    .font(.title3).foregroundStyle(.white.opacity(0.8))
                    .multilineTextAlignment(.center)
                Button(action: onClose) {
                    Text("Let's celebrate")
                        .font(.headline.weight(.semibold))
                        .frame(maxWidth: 300, minHeight: 53)
                        .background(AppTheme.gradient, in: Capsule())
                }
                .buttonStyle(QuicktickPressStyle())
                .padding(.top, 10)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 28)
        }
        .onAppear { animated = true }
        .preferredColorScheme(.dark)
        .accessibilityIdentifier("birthday-celebration")
    }
}


/// Safe deterministic artwork fallback. Artwork never comes from live feed posts.
private struct StarterCinematicArtwork: View {
    let pick: StarterTastePick
    let post: Post?
    let animate: Bool
    let retry: Int
    @State private var referenceImage: UIImage?
    @State private var referenceCredit: String?
    @State private var referenceID: String?
    @State private var referenceLoading = true
    @State private var still: UIImage?
    @State private var renderedID: String?

    private var gifURL: URL? {
        guard animate, let post, post.type.lowercased() == "gif",
              let url = URL(string: post.mediaUrl), url.scheme == "https",
              url.pathExtension.lowercased() == "gif" else { return nil }
        return url
    }

    private var accent: Color {
        switch pick.context {
        case "Super Mario": return Color(red: 0.83, green: 0.18, blue: 0.24)
        case "Sonic": return Color(red: 0.18, green: 0.38, blue: 0.9)
        case "Zelda": return Color(red: 0.19, green: 0.53, blue: 0.38)
        case "Final Fantasy": return Color(red: 0.47, green: 0.35, blue: 0.77)
        case "Metroid": return Color(red: 0.92, green: 0.43, blue: 0.18)
        default: return AppTheme.accent
        }
    }

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                Color.black
                RadialGradient(colors: [accent.opacity(0.8), accent.opacity(0.15), .black],
                               center: .top, startRadius: 0, endRadius: max(proxy.size.width, proxy.size.height))
                if let still, let post, renderedID == post.stableID {
                    Image(uiImage: still).resizable().scaledToFill()
                        .frame(width: proxy.size.width, height: proxy.size.height)
                } else if let referenceImage, referenceID == pick.id {
                    Image(uiImage: referenceImage).resizable().scaledToFit()
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .overlay(alignment: .topLeading) {
                            if let referenceCredit {
                                Text("Reference · " + referenceCredit)
                                    .font(.caption2.weight(.medium))
                                    .padding(6).background(.black.opacity(0.7), in: Capsule())
                                    .foregroundStyle(.white).padding(8)
                            }
                        }
                } else {
                    VStack(spacing: 10) {
                        if referenceLoading && StarterTastePick.characters.contains(where: { $0.id == pick.id }) {
                            ProgressView().tint(.white)
                            Text("Loading artwork…")
                                .font(.caption2).foregroundStyle(.white.opacity(0.75))
                        } else {
                            Image(systemName: pick.symbol)
                                .font(.system(size: min(60, proxy.size.width * 0.30), weight: .ultraLight))
                                .foregroundStyle(.white.opacity(0.85))
                            if StarterTastePick.characters.contains(where: { $0.id == pick.id }) {
                                Text("Preview unavailable")
                                    .font(.caption2).foregroundStyle(.white.opacity(0.75))
                            }
                        }
                    }
                    .offset(y: -15)
                }
                if let gifURL {
                    AnimatedGIFSurface(url: gifURL, pixels: 480, frameLimit: 36)
                        .id(gifURL)
                        .frame(width: proxy.size.width, height: proxy.size.height)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .clipped()
        }
        .task(id: pick.id + ":" + String(retry)) {
            if referenceID == pick.id, referenceImage != nil { referenceLoading = false; return }
            referenceImage = nil
            referenceCredit = nil
            referenceID = nil
            guard StarterTastePick.characters.contains(where: { $0.id == pick.id }) else {
                referenceLoading = false; return
            }
            referenceLoading = true
            defer { if !Task.isCancelled { referenceLoading = false } }
            // Start immediately, even when the provider task is not yet visible
            // in the lazy grid or the user skipped its API credentials.
            if let publisher = StarterReferenceCatalog.publisherArtwork(for: pick.id),
               await loadReference(publisher) { return }
            guard !Task.isCancelled else { return }
            if let article = await StarterReferenceCatalog.lookup(for: pick.id) {
                _ = await loadReference(article)
            }
        }
        .task(id: (post?.stableID ?? "") + ":" + String(retry)) {
            still = nil
            renderedID = nil
            guard let post else { return }
            var candidates = post.previewImageURLs
            if post.type.lowercased() == "gif", URL(string: post.mediaUrl)?.pathExtension.lowercased() == "gif",
               !candidates.contains(post.mediaUrl) {
                candidates.append(post.mediaUrl)
            }
            for raw in candidates {
                guard !Task.isCancelled else { return }
                guard URL(string: raw)?.scheme == "https" else { continue }
                if let decoded = try? await MediaImagePipeline.shared.image(raw: raw, pixels: animate ? 768 : 512),
                   !Task.isCancelled {
                    still = UIImage(cgImage: decoded.image)
                    renderedID = post.stableID
                    return
                }
            }
        }
        .accessibilityHidden(true)
    }

    private func loadReference(_ artwork: StarterReferenceArtwork) async -> Bool {
        guard !Task.isCancelled,
              let decoded = try? await MediaImagePipeline.shared.image(raw: artwork.imageURL.absoluteString, pixels: 768),
              !Task.isCancelled else { return false }
        referenceImage = UIImage(cgImage: decoded.image)
        referenceCredit = artwork.credit
        referenceID = pick.id
        return true
    }
}

