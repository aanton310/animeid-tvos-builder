import Combine
import Foundation

@MainActor
final class WatchHistoryStore: ObservableObject {
    static let shared = WatchHistoryStore()

    @Published private(set) var watchedEpisodeURLs: Set<String> = []
    @Published private(set) var recentEpisodes: [AnimeCard] = []

    private let watchedKey = "animeid_watched_urls_v1"

    private init() {
        if let saved = UserDefaults.standard.stringArray(forKey: watchedKey) {
            watchedEpisodeURLs = Set(saved)
        }
    }

    func isWatched(_ url: URL) -> Bool {
        watchedEpisodeURLs.contains(normalize(url))
    }

    func markWatched(_ url: URL) {
        let key = normalize(url)
        watchedEpisodeURLs.insert(key)
        UserDefaults.standard.set(Array(watchedEpisodeURLs), forKey: watchedKey)
    }

    private func normalize(_ url: URL) -> String {
        url.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }
}
