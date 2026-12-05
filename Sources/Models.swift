import Foundation

struct AnimeCard: Identifiable, Hashable {
    let id: String
    let title: String
    let seriesTitle: String
    let episodeLabel: String
    let imageURL: URL?
    let url: URL
    let badge: String
    let audioBadge: String
    let timeAgo: String
    let isEpisode: Bool
}

struct HeroBanner: Identifiable, Hashable {
    let id: String
    let title: String
    let seriesURL: URL
    let imageURL: URL?
    let rating: String
    let synopsis: String
    let badge: String
    let audioBadge: String
}

struct EpisodeItem: Identifiable, Hashable {
    let id: String
    let number: String
    let title: String
    let url: URL
    let date: String
    let audioBadge: String
}

struct ReactionState: Hashable {
    var actionURL: URL?
    var csrfToken: String?
    var isLiked: Bool
    var likeCount: Int
}

struct AnimeDetail: Identifiable, Hashable {
    let id: String
    let title: String
    let seriesURL: URL
    let imageURL: URL?
    let synopsis: String
    let status: String
    let type: String
    let releaseDate: String
    let duration: String
    let episodeCount: String
    let studio: String
    let season: String
    let genres: [String]
    let episodes: [EpisodeItem]
    var reaction: ReactionState
}

struct LikedAnimeItem: Identifiable, Codable, Hashable {
    let id: String
    let title: String
    let seriesURL: URL
    let imageURL: URL?
    let type: String
    let addedAt: Date
}

struct WatchHistoryEntry: Identifiable, Codable, Hashable {
    let id: String
    let episodeTitle: String
    let seriesTitle: String?
    let episodeURL: URL
    let seriesURL: URL?
    let imageURL: URL?
    let watchedAt: Date
}

struct AuthUser: Identifiable, Codable, Hashable {
    let id: String
    let displayName: String
    let loginIdentifier: String
    let logoutURL: URL?
    let logoutToken: String?
}

enum MirrorProvider: String, Hashable {
    case voe = "VOE"
    case mediafire = "MediaFire"
    case bysebuho = "Bysebuho"
    case peeplayer = "Peeplayer"
    case other = "Servidor"

    var isNativelyPlayable: Bool {
        switch self {
        case .voe, .mediafire:
            return true
        case .bysebuho, .peeplayer, .other:
            return false
        }
    }
}

struct VideoMirror: Identifiable, Hashable {
    let id: String
    let label: String
    let language: String
    let provider: MirrorProvider
    let url: URL
}

struct EpisodeInfo: Hashable {
    let episodeTitle: String
    let seriesTitle: String?
    let seriesURL: URL?
    let imageURL: URL?
    let prevEpisodeURL: URL?
    let nextEpisodeURL: URL?
    let mirrors: [VideoMirror]
}

struct ResolvedStream: Identifiable, Hashable {
    let id = UUID()
    let title: String
    let subtitle: String
    let seriesTitle: String?
    let seriesURL: URL?
    let imageURL: URL?
    let streamURL: URL
    let headers: [String: String]
    let providerName: String
    let episodeURL: URL
    let nextEpisodeURL: URL?
}

struct ScheduleItem: Identifiable, Hashable {
    let id: String
    let title: String
    let episodeLabel: String
    let time: String
    let state: String
    let audioBadge: String
    let imageURL: URL?
    let url: URL
    let isEpisode: Bool
}

struct ScheduleDay: Identifiable {
    let id: String
    let dayTitle: String
    let items: [ScheduleItem]
}

enum AnimeDirectoryFilter: String, CaseIterable, Identifiable {
    case recent = "Recientes"
    case sub = "Subtitulado"
    case latino = "Audio Latino"
    case movies = "Películas"
    case ongoing = "En emisión"
    case schedule = "Calendario"

    var id: String { rawValue }

    var path: String {
        switch self {
        case .recent:
            return "/anime/?order=update"
        case .sub:
            return "/anime/?sub=Sub&order=update"
        case .latino:
            return "/anime/?sub=Lat&order=update"
        case .movies:
            return "/anime/?type=Movie&order=update"
        case .ongoing:
            return "/anime/?status=Ongoing&order=update"
        case .schedule:
            return "/calendario/"
        }
    }
}
