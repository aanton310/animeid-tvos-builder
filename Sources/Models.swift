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

enum AnimeMediaTypeFilter: String, CaseIterable, Identifiable, Hashable {
    case all = "Todos"
    case tv = "TV"
    case movie = "Película"
    case ova = "OVA"
    case ona = "ONA"
    case special = "Especial"

    var id: String { rawValue }

    var queryValue: String {
        switch self {
        case .all: return ""
        case .tv: return "TV"
        case .movie: return "Movie"
        case .ova: return "OVA"
        case .ona: return "ONA"
        case .special: return "Special"
        }
    }
}

enum AnimeStatusFilter: String, CaseIterable, Identifiable, Hashable {
    case all = "Todos"
    case ongoing = "En emisión"
    case completed = "Finalizado"
    case upcoming = "Próximamente"

    var id: String { rawValue }

    var queryValue: String {
        switch self {
        case .all: return ""
        case .ongoing: return "Ongoing"
        case .completed: return "Completed"
        case .upcoming: return "Upcoming"
        }
    }
}

enum AnimeAudioFilter: String, CaseIterable, Identifiable, Hashable {
    case all = "Todos"
    case sub = "Subtitulado"
    case lat = "Latino"
    case subLat = "Sub y Latino"

    var id: String { rawValue }

    var queryValue: String {
        switch self {
        case .all: return ""
        case .sub: return "Sub"
        case .lat: return "Lat"
        case .subLat: return "Sub_Lat"
        }
    }
}

enum AnimeOrderFilter: String, CaseIterable, Identifiable, Hashable {
    case update = "Última actualización"
    case latest = "Más recientes"
    case title = "A - Z"

    var id: String { rawValue }

    var queryValue: String {
        switch self {
        case .update: return "update"
        case .latest: return "latest"
        case .title: return "title"
        }
    }
}

struct AnimeGenreOption: Identifiable, Hashable {
    let id: String
    let name: String

    static let all = AnimeGenreOption(id: "", name: "Todos")

    static let catalog: [AnimeGenreOption] = [
        .all,
        AnimeGenreOption(id: "316", name: "Acción"),
        AnimeGenreOption(id: "314", name: "Aventura"),
        AnimeGenreOption(id: "448", name: "Ciencia Ficción"),
        AnimeGenreOption(id: "326", name: "Comedia"),
        AnimeGenreOption(id: "641", name: "Demonios"),
        AnimeGenreOption(id: "617", name: "Deportes"),
        AnimeGenreOption(id: "621", name: "Drama"),
        AnimeGenreOption(id: "647", name: "Ecchi"),
        AnimeGenreOption(id: "450", name: "Escolar"),
        AnimeGenreOption(id: "315", name: "Fantasía"),
        AnimeGenreOption(id: "1730", name: "Gore"),
        AnimeGenreOption(id: "738", name: "Harem"),
        AnimeGenreOption(id: "622", name: "Histórico"),
        AnimeGenreOption(id: "3787", name: "Horror"),
        AnimeGenreOption(id: "466", name: "Isekai"),
        AnimeGenreOption(id: "627", name: "Magia"),
        AnimeGenreOption(id: "608", name: "Mecha"),
        AnimeGenreOption(id: "439", name: "Misterio"),
        AnimeGenreOption(id: "715", name: "Música"),
        AnimeGenreOption(id: "613", name: "Psicológico"),
        AnimeGenreOption(id: "673", name: "Recuentos de la vida"),
        AnimeGenreOption(id: "446", name: "Romance"),
        AnimeGenreOption(id: "447", name: "Seinen"),
        AnimeGenreOption(id: "449", name: "Shoujo"),
        AnimeGenreOption(id: "325", name: "Shounen"),
        AnimeGenreOption(id: "642", name: "Sobrenatural"),
        AnimeGenreOption(id: "614", name: "Suspenso"),
        AnimeGenreOption(id: "661", name: "Terror"),
        AnimeGenreOption(id: "3578", name: "Thriller"),
        AnimeGenreOption(id: "676", name: "Vampiros")
    ]
}

struct AnimeDirectoryQuery: Hashable {
    var type: AnimeMediaTypeFilter = .all
    var status: AnimeStatusFilter = .all
    var audio: AnimeAudioFilter = .all
    var genreID: String = ""
    var order: AnimeOrderFilter = .update

    var selectedGenre: AnimeGenreOption {
        AnimeGenreOption.catalog.first { $0.id == genreID } ?? .all
    }

    var isDefault: Bool {
        type == .all && status == .all && audio == .all && genreID.isEmpty && order == .update
    }

    var activeFilterCount: Int {
        var count = 0
        if type != .all { count += 1 }
        if status != .all { count += 1 }
        if audio != .all { count += 1 }
        if !genreID.isEmpty { count += 1 }
        if order != .update { count += 1 }
        return count
    }

    init(
        type: AnimeMediaTypeFilter = .all,
        status: AnimeStatusFilter = .all,
        audio: AnimeAudioFilter = .all,
        genreID: String = "",
        order: AnimeOrderFilter = .update
    ) {
        self.type = type
        self.status = status
        self.audio = audio
        self.genreID = genreID
        self.order = order
    }

    init(preset: AnimeDirectoryFilter) {
        switch preset {
        case .recent, .schedule:
            self.init()
        case .sub:
            self.init(audio: .sub)
        case .latino:
            self.init(audio: .lat)
        case .movies:
            self.init(type: .movie)
        case .ongoing:
            self.init(status: .ongoing)
        }
    }
}
