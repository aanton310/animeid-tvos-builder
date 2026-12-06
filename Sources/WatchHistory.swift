import Combine
import Foundation

@MainActor
final class WatchHistoryStore: ObservableObject {
    static let shared = WatchHistoryStore()

    @Published private(set) var watchedEpisodeURLs: Set<String> = []
    @Published private(set) var entries: [WatchHistoryEntry] = []

    private let watchedKey = "animeid_watched_urls_v1"
    private let entriesKey = "animeid_watch_history_entries_v1"

    private init() {
        if let saved = UserDefaults.standard.stringArray(forKey: watchedKey) {
            let normalized = Set(saved.map { canonicalURLKey(from: $0) })
            watchedEpisodeURLs = normalized
            if normalized.count != saved.count || Set(saved) != normalized {
                UserDefaults.standard.set(Array(normalized), forKey: watchedKey)
            }
        }
        if let data = UserDefaults.standard.data(forKey: entriesKey),
           let decoded = try? JSONDecoder().decode([WatchHistoryEntry].self, from: data) {
            let deduped = Self.deduplicatedEntries(decoded)
            entries = deduped
            if deduped.count != decoded.count {
                saveEntries()
            }
        }
    }

    func reloadFromStorage() {
        if let saved = UserDefaults.standard.stringArray(forKey: watchedKey) {
            watchedEpisodeURLs = Set(saved.map { canonicalURLKey(from: $0) })
        } else {
            watchedEpisodeURLs = []
        }
        if let data = UserDefaults.standard.data(forKey: entriesKey),
           let decoded = try? JSONDecoder().decode([WatchHistoryEntry].self, from: data) {
            entries = Self.deduplicatedEntries(decoded)
        } else {
            entries = []
        }
    }

    func isWatched(_ url: URL) -> Bool {
        watchedEpisodeURLs.contains(normalize(url))
    }

    func recordWatch(stream: ResolvedStream) {
        let key = normalize(stream.episodeURL)
        watchedEpisodeURLs.insert(key)
        UserDefaults.standard.set(Array(watchedEpisodeURLs), forKey: watchedKey)

        let existing = entries.first { $0.id == key }
        let entry = WatchHistoryEntry(
            id: key,
            episodeTitle: stream.title,
            seriesTitle: stream.seriesTitle ?? existing?.seriesTitle,
            episodeURL: stream.episodeURL,
            seriesURL: stream.seriesURL ?? existing?.seriesURL,
            imageURL: stream.imageURL ?? existing?.imageURL,
            watchedAt: Date()
        )
        entries.removeAll { $0.id == key }
        entries.insert(entry, at: 0)
        if entries.count > 150 {
            entries = Array(entries.prefix(150))
        }
        saveEntries()
    }

    func removeEntry(_ entry: WatchHistoryEntry) {
        entries.removeAll { $0.id == entry.id }
        saveEntries()
    }

    func clearHistory() {
        entries = []
        watchedEpisodeURLs = []
        UserDefaults.standard.removeObject(forKey: watchedKey)
        UserDefaults.standard.removeObject(forKey: entriesKey)
    }

    private func saveEntries() {
        if let data = try? JSONEncoder().encode(entries) {
            UserDefaults.standard.set(data, forKey: entriesKey)
        }
    }

    private func normalize(_ url: URL) -> String {
        canonicalURLKey(url)
    }

    private static func deduplicatedEntries(_ list: [WatchHistoryEntry]) -> [WatchHistoryEntry] {
        var seen = Set<String>()
        var result: [WatchHistoryEntry] = []
        for entry in list {
            let key = canonicalURLKey(entry.episodeURL)
            guard !seen.contains(key) else { continue }
            seen.insert(key)
            result.append(WatchHistoryEntry(
                id: key,
                episodeTitle: entry.episodeTitle,
                seriesTitle: entry.seriesTitle,
                episodeURL: entry.episodeURL,
                seriesURL: entry.seriesURL,
                imageURL: entry.imageURL,
                watchedAt: entry.watchedAt
            ))
        }
        return result
    }
}

func canonicalURLKey(_ url: URL) -> String {
    canonicalURLKey(from: url.absoluteString)
}

private func canonicalURLKey(from raw: String) -> String {
    guard var components = URLComponents(string: raw.trimmingCharacters(in: .whitespacesAndNewlines)) else {
        return raw.trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased()
    }
    components.scheme = "https"
    if let host = components.host?.lowercased() {
        components.host = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }
    components.query = nil
    components.fragment = nil
    let cleanPath = components.path.replacingOccurrences(of: "/+$", with: "", options: .regularExpression)
    components.path = cleanPath.isEmpty ? "" : cleanPath.lowercased()
    return (components.string ?? raw).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
}

@MainActor
final class LikedAnimesStore: ObservableObject {
    static let shared = LikedAnimesStore()

    @Published private(set) var items: [LikedAnimeItem] = []

    private let storageKey = "animeid_liked_animes_v1"

    private init() {
        if let data = UserDefaults.standard.data(forKey: storageKey),
           let decoded = try? JSONDecoder().decode([LikedAnimeItem].self, from: data) {
            let deduped = Self.deduplicatedItems(decoded)
            items = deduped
            if deduped.count != decoded.count {
                save()
            }
        }
    }

    func reloadFromStorage() {
        if let data = UserDefaults.standard.data(forKey: storageKey),
           let decoded = try? JSONDecoder().decode([LikedAnimeItem].self, from: data) {
            items = Self.deduplicatedItems(decoded)
        } else {
            items = []
        }
    }

    func isLiked(seriesURL: URL) -> Bool {
        let key = normalize(seriesURL)
        return items.contains { $0.id == key }
    }

    func setLiked(_ liked: Bool, detail: AnimeDetail) {
        setLiked(
            liked,
            title: detail.title,
            seriesURL: detail.seriesURL,
            imageURL: detail.imageURL,
            type: detail.type
        )
    }

    func setLiked(_ liked: Bool, title: String, seriesURL: URL, imageURL: URL?, type: String) {
        let key = normalize(seriesURL)
        if liked {
            let existing = items.first { $0.id == key }
            let item = LikedAnimeItem(
                id: key,
                title: title,
                seriesURL: seriesURL,
                imageURL: imageURL ?? existing?.imageURL,
                type: type.isEmpty ? (existing?.type ?? "TV") : type,
                addedAt: existing?.addedAt ?? Date()
            )
            items.removeAll { $0.id == key }
            items.insert(item, at: 0)
        } else {
            items.removeAll { $0.id == key }
        }
        save()
    }

    func mergeFromServer(_ cards: [AnimeCard]) {
        guard !cards.isEmpty else { return }
        var seenIncoming = Set<String>()
        var changed = false
        for card in cards.reversed() {
            let key = normalize(card.url)
            guard !seenIncoming.contains(key) else { continue }
            seenIncoming.insert(key)

            if let existingIndex = items.firstIndex(where: { $0.id == key }) {
                let existing = items[existingIndex]
                if existing.imageURL == nil && card.imageURL != nil {
                    items[existingIndex] = LikedAnimeItem(
                        id: key,
                        title: card.title.isEmpty ? existing.title : card.title,
                        seriesURL: existing.seriesURL,
                        imageURL: card.imageURL,
                        type: existing.type,
                        addedAt: existing.addedAt
                    )
                    changed = true
                }
            } else {
                items.insert(
                    LikedAnimeItem(
                        id: key,
                        title: card.title,
                        seriesURL: card.url,
                        imageURL: card.imageURL,
                        type: card.badge.isEmpty ? "TV" : card.badge,
                        addedAt: Date()
                    ),
                    at: 0
                )
                changed = true
            }
        }
        items = Self.deduplicatedItems(items)
        if changed { save() }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(items) {
            UserDefaults.standard.set(data, forKey: storageKey)
        }
    }

    private func normalize(_ url: URL) -> String {
        canonicalURLKey(url)
    }

    private static func deduplicatedItems(_ list: [LikedAnimeItem]) -> [LikedAnimeItem] {
        var seen = Set<String>()
        var result: [LikedAnimeItem] = []
        for item in list {
            let key = canonicalURLKey(item.seriesURL)
            guard !seen.contains(key) else { continue }
            seen.insert(key)
            result.append(LikedAnimeItem(
                id: key,
                title: item.title,
                seriesURL: item.seriesURL,
                imageURL: item.imageURL,
                type: item.type,
                addedAt: item.addedAt
            ))
        }
        return result
    }
}

@MainActor
final class AuthSessionStore: ObservableObject {
    static let shared = AuthSessionStore()

    @Published private(set) var currentUser: AuthUser?
    @Published var isCheckingSession = false

    private let userKey = "animeid_auth_user_v1"

    private init() {
        if let data = UserDefaults.standard.data(forKey: userKey),
           let saved = try? JSONDecoder().decode(AuthUser.self, from: data) {
            currentUser = saved
        }
    }

    var isLoggedIn: Bool {
        currentUser != nil
    }

    func refreshSession() async {
        isCheckingSession = true
        defer { isCheckingSession = false }

        do {
            let result = try await AnimeIDService.shared.fetchProfileSession(
                fallbackIdentifier: currentUser?.loginIdentifier ?? ""
            )
            if let user = result.user {
                currentUser = user
                saveUser(user)
                LikedAnimesStore.shared.mergeFromServer(result.likedAnimes)
            } else {
                currentUser = nil
                UserDefaults.standard.removeObject(forKey: userKey)
            }
        } catch {
            // Keep existing cached state on transient network failure
        }
    }

    func login(identifier: String, password: String) async throws {
        let user = try await AnimeIDService.shared.login(identifier: identifier, password: password)
        currentUser = user
        saveUser(user)
        if let profile = try? await AnimeIDService.shared.fetchProfileSession(fallbackIdentifier: identifier) {
            if let fetchedUser = profile.user {
                currentUser = fetchedUser
                saveUser(fetchedUser)
            }
            LikedAnimesStore.shared.mergeFromServer(profile.likedAnimes)
        }
    }

    func logout() async {
        await AnimeIDService.shared.logout(user: currentUser)
        currentUser = nil
        UserDefaults.standard.removeObject(forKey: userKey)
    }

    private func saveUser(_ user: AuthUser) {
        if let data = try? JSONEncoder().encode(user) {
            UserDefaults.standard.set(data, forKey: userKey)
        }
    }
}
