import Foundation

enum AnimeIDError: LocalizedError {
    case invalidURL
    case networkError(String)
    case noPlayableStreamFound

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "URL no válida."
        case .networkError(let message):
            return message
        case .noPlayableStreamFound:
            return "No se encontró un flujo de video compatible sin publicidad para este episodio."
        }
    }
}

struct HomeFeed {
    let heroes: [HeroBanner]
    let latestEpisodes: [AnimeCard]
    let ranking: [AnimeCard]
}

final class AnimeIDService {
    static let shared = AnimeIDService()

    private let baseURL = URL(string: "https://animeid.online")!
    private let userAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"
    private let session: URLSession

    private init() {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 30
        config.httpAdditionalHeaders = [
            "User-Agent": userAgent,
            "Accept-Language": "es-ES,es;q=0.9,en;q=0.8"
        ]
        self.session = URLSession(configuration: config)
    }

    // MARK: - Public Endpoints

    func fetchHome() async throws -> HomeFeed {
        let html = try await fetchHTML(url: baseURL)
        let heroes = parseHeroBanners(from: html)
        let latest = parseEpisodeCards(from: html)
        let ranking = parseRankingCards(from: html)
        return HomeFeed(heroes: heroes, latestEpisodes: latest, ranking: ranking)
    }

    func fetchDirectory(filter: AnimeDirectoryFilter, page: Int = 1) async throws -> [AnimeCard] {
        var components = URLComponents(string: "https://animeid.online\(filter.path)")!
        var items = components.queryItems ?? []
        items.removeAll { $0.name == "page" }
        items.append(URLQueryItem(name: "page", value: String(page)))
        components.queryItems = items
        guard let url = components.url else { throw AnimeIDError.invalidURL }
        let html = try await fetchHTML(url: url)
        return parseCatalogCards(from: html)
    }

    func search(query: String) async throws -> [AnimeCard] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        var components = URLComponents(string: "https://animeid.online/")!
        components.queryItems = [URLQueryItem(name: "s", value: trimmed)]
        guard let url = components.url else { throw AnimeIDError.invalidURL }
        let html = try await fetchHTML(url: url)
        return parseCatalogCards(from: html)
    }

    func fetchSchedule() async throws -> [ScheduleDay] {
        let url = baseURL.appendingPathComponent("calendario/")
        let html = try await fetchHTML(url: url)
        return parseScheduleDays(from: html)
    }

    func fetchAnimeDetail(url: URL) async throws -> AnimeDetail {
        let html = try await fetchHTML(url: url)

        let title = firstMatch(#"<h1[^>]*class="[^"]*entry-title[^"]*"[^>]*>(.*?)</h1>"#, in: html)
            .map(cleanHTMLText) ?? "Anime"
        let imageURL = firstMatch(#"<meta\s+property="og:image"\s+content="([^"]+)""#, in: html)
            .flatMap(resolveURL)
        let synopsis = firstMatch(#"<div[^>]*id="anime-synopsis"[^>]*>(.*?)</div>"#, in: html)
            .map(cleanHTMLText) ?? "Sin sinopsis disponible."

        var meta: [String: String] = [:]
        let metaPairs = allMatches(#"<div>\s*<dt>(.*?)</dt>\s*<dd>(.*?)</dd>\s*</div>"#, in: html)
        for match in metaPairs where match.count >= 3 {
            let key = cleanHTMLText(match[1])
            let value = cleanHTMLText(match[2])
            if !key.isEmpty && !value.isEmpty {
                meta[key] = value
            }
        }

        var genres: [String] = []
        if let genreBlock = firstMatch(#"<div[^>]*class="[^"]*anime-overview-genres[^"]*"[^>]*>(.*?)</div>"#, in: html) {
            let genreLinks = allMatches(#"<a[^>]*>(.*?)</a>"#, in: genreBlock)
            genres = genreLinks.compactMap { $0.count >= 2 ? cleanHTMLText($0[1]) : nil }.filter { !$0.isEmpty }
        }

        var episodes: [EpisodeItem] = []
        if let listRange = html.range(of: #"id="episode-list""#) {
            let listHTML = String(html[listRange.lowerBound...])
            let liMatches = allMatches(
                #"<li[^>]*>\s*<a[^>]*href="([^"]+)"[^>]*>.*?<div[^>]*class="epl-num"[^>]*>(.*?)</div>\s*<div[^>]*class="epl-title"[^>]*>(.*?)</div>\s*<div[^>]*class="epl-date"[^>]*>(.*?)</div>"#,
                in: listHTML
            )
            for match in liMatches where match.count >= 5 {
                guard let epURL = resolveURL(match[1]) else { continue }
                let num = cleanHTMLText(match[2])
                let rawTitleBlock = match[3]
                let audioBadge = extractAudioBadge(from: rawTitleBlock)
                let epTitle = cleanHTMLText(rawTitleBlock.replacingOccurrences(of: #"<span[^>]*class="language-badges"[\s\S]*$"#, with: "", options: .regularExpression))
                let date = cleanHTMLText(match[4])
                episodes.append(EpisodeItem(
                    id: epURL.absoluteString,
                    number: num,
                    title: epTitle.isEmpty ? "Episodio \(num)" : epTitle,
                    url: epURL,
                    date: date,
                    audioBadge: audioBadge
                ))
            }
        }

        return AnimeDetail(
            id: url.absoluteString,
            title: title,
            seriesURL: url,
            imageURL: imageURL,
            synopsis: synopsis,
            status: meta["Estado"] ?? "",
            type: meta["Tipo"] ?? "",
            releaseDate: meta["Estreno"] ?? "",
            duration: meta["Duración"] ?? "",
            episodeCount: meta["Episodios"] ?? "",
            studio: meta["Estudio"] ?? "",
            season: meta["Temporada"] ?? "",
            genres: genres,
            episodes: episodes
        )
    }

    func fetchEpisodeInfo(url: URL) async throws -> EpisodeInfo {
        let html = try await fetchHTML(url: url)

        let episodeTitle = firstMatch(#"<h1[^>]*class="[^"]*entry-title[^"]*"[^>]*>(.*?)</h1>"#, in: html)
            .map(cleanHTMLText)
            ?? firstMatch(#"<title>(.*?)</title>"#, in: html).map(cleanHTMLText)
            ?? "Episodio"

        var seriesURL: URL?
        var seriesTitle: String?
        if let yearBlock = firstMatch(#"<span[^>]*class="year"[^>]*>(.*?)</span>"#, in: html),
           let linkMatch = allMatches(#"<a[^>]*href="([^"]+)"[^>]*>(.*?)</a>"#, in: yearBlock).first,
           linkMatch.count >= 3 {
            seriesURL = resolveURL(linkMatch[1])
            seriesTitle = cleanHTMLText(linkMatch[2])
        }

        var prevURL: URL?
        var nextURL: URL?
        if let navBlock = firstMatch(#"<nav[^>]*episode-navigation[^>]*>(.*?)</nav>"#, in: html) {
            for link in allMatches(#"<a[^>]*href="([^"]+)"[^>]*>(.*?)</a>"#, in: navBlock) where link.count >= 3 {
                let href = link[1]
                let label = cleanHTMLText(link[2]).lowercased()
                if label.contains("anterior") {
                    prevURL = resolveURL(href)
                } else if label.contains("siguiente") {
                    nextURL = resolveURL(href)
                }
            }
        }

        var mirrorMap: [String: String] = [:]
        for btn in allMatches(#"data-mirror-option="(\d+)"[^>]*>(.*?)</button>"#, in: html) where btn.count >= 3 {
            mirrorMap[btn[1]] = cleanHTMLText(btn[2])
        }

        var mirrors: [VideoMirror] = []
        var seenURLs = Set<String>()

        let templateMatches = allMatches(#"<template[^>]*data-mirror="(\d+)"[^>]*>.*?<iframe[^>]*src="([^"]+)""#, in: html)
        for m in templateMatches where m.count >= 3 {
            let idx = m[1]
            guard let embedURL = resolveURL(decodeEntities(m[2])) else { continue }
            let key = embedURL.absoluteString
            guard !seenURLs.contains(key) else { continue }
            seenURLs.insert(key)

            let provider = detectProvider(from: embedURL)
            let baseLabel = mirrorMap[idx] ?? "Opción \(idx)"
            mirrors.append(VideoMirror(
                id: key,
                label: "\(baseLabel) (\(provider.rawValue))",
                language: "SUB",
                provider: provider,
                url: embedURL
            ))
        }

        if let dlSection = firstMatch(#"<section[^>]*episode-downloads[^>]*>(.*?)</section>"#, in: html) {
            for link in allMatches(#"<a[^>]*href="([^"]+)"[^>]*>(.*?)</a>"#, in: dlSection) where link.count >= 3 {
                guard let dlURL = resolveURL(decodeEntities(link[1])) else { continue }
                let key = dlURL.absoluteString
                guard !seenURLs.contains(key) else { continue }
                let provider = detectProvider(from: dlURL)
                guard provider.isNativelyPlayable else { continue }
                seenURLs.insert(key)

                let hostLabel = cleanHTMLText(link[2]).capitalized
                mirrors.append(VideoMirror(
                    id: key,
                    label: "Directo \(hostLabel)",
                    language: "MP4",
                    provider: provider,
                    url: dlURL
                ))
            }
        }

        // Prioritize natively playable ad-free mirrors (VOE HLS first, then MediaFire MP4)
        mirrors.sort { lhs, rhs in
            priorityScore(lhs.provider) < priorityScore(rhs.provider)
        }

        return EpisodeInfo(
            episodeTitle: episodeTitle,
            seriesTitle: seriesTitle,
            seriesURL: seriesURL,
            prevEpisodeURL: prevURL,
            nextEpisodeURL: nextURL,
            mirrors: mirrors
        )
    }

    func resolveStream(for mirror: VideoMirror, title: String, episodeURL: URL, nextEpisodeURL: URL?) async throws -> ResolvedStream {
        switch mirror.provider {
        case .voe:
            return try await extractVOE(url: mirror.url, title: title, episodeURL: episodeURL, nextEpisodeURL: nextEpisodeURL)
        case .mediafire:
            return try await extractMediaFire(url: mirror.url, title: title, episodeURL: episodeURL, nextEpisodeURL: nextEpisodeURL)
        default:
            throw AnimeIDError.noPlayableStreamFound
        }
    }

    func resolveBestPlayableStream(for info: EpisodeInfo, episodeURL: URL) async throws -> ResolvedStream {
        let playableMirrors = info.mirrors.filter { $0.provider.isNativelyPlayable }
        for mirror in playableMirrors {
            if let resolved = try? await resolveStream(
                for: mirror,
                title: info.episodeTitle,
                episodeURL: episodeURL,
                nextEpisodeURL: info.nextEpisodeURL
            ) {
                return resolved
            }
        }
        throw AnimeIDError.noPlayableStreamFound
    }

    // MARK: - Stream Extractors (Ad-Free Native Playback)

    private func extractVOE(url: URL, title: String, episodeURL: URL, nextEpisodeURL: URL?) async throws -> ResolvedStream {
        var currentURL = url
        var html = try await fetchHTML(url: currentURL, referer: "https://animeid.online/")

        for _ in 0..<3 {
            if html.contains(#"<script type="application/json">"#) {
                break
            }
            if let redirectStr = firstMatch(#"window\.location\.href\s*=\s*['"](https?://[^'"]+)['"]"#, in: html),
               let redirectURL = URL(string: redirectStr) {
                currentURL = redirectURL
                html = try await fetchHTML(url: currentURL, referer: url.absoluteString)
            } else {
                break
            }
        }

        guard let encodedPayload = firstMatch(#"<script type="application/json">\s*\[\s*"([^"]+)"\s*\]\s*</script>"#, in: html),
              let jsonDict = decodeVOEPayload(encodedPayload) else {
            throw AnimeIDError.noPlayableStreamFound
        }

        let streamURLString = (jsonDict["source"] as? String) ?? (jsonDict["direct_access_url"] as? String)
        guard let streamStr = streamURLString, let streamURL = URL(string: streamStr) else {
            throw AnimeIDError.noPlayableStreamFound
        }

        let origin = "\(currentURL.scheme ?? "https")://\(currentURL.host ?? "voe.sx")"
        return ResolvedStream(
            title: title,
            subtitle: "VOE (Sin publicidad)",
            streamURL: streamURL,
            headers: [
                "Referer": "\(origin)/",
                "Origin": origin,
                "User-Agent": userAgent
            ],
            providerName: "VOE",
            episodeURL: episodeURL,
            nextEpisodeURL: nextEpisodeURL
        )
    }

    private func decodeVOEPayload(_ encoded: String) -> [String: Any]? {
        // 1. ROT13
        let rot13 = String(encoded.unicodeScalars.map { scalar -> Character in
            let v = scalar.value
            if v >= 65 && v <= 90 {
                return Character(UnicodeScalar(((v - 65 + 13) % 26) + 65)!)
            } else if v >= 97 && v <= 122 {
                return Character(UnicodeScalar(((v - 97 + 13) % 26) + 97)!)
            }
            return Character(scalar)
        })

        // 2. Strip obfuscation delimiters
        var cleaned = rot13
        for marker in ["@$", "^^", "~@", "#&", "%?", "!!", "*~", "_"] {
            cleaned = cleaned.replacingOccurrences(of: marker, with: "")
        }

        // 3. Base64 decode #1
        guard let data1 = decodeBase64Flexible(cleaned),
              let step1 = String(data: data1, encoding: .utf8) else {
            return nil
        }

        // 4. Shift -3
        var shiftedScalars: [UnicodeScalar] = []
        shiftedScalars.reserveCapacity(step1.unicodeScalars.count)
        for scalar in step1.unicodeScalars {
            guard scalar.value >= 3, let next = UnicodeScalar(scalar.value - 3) else {
                return nil
            }
            shiftedScalars.append(next)
        }
        let shifted = String(String.UnicodeScalarView(shiftedScalars))

        // 5. Reverse + Base64 decode #2
        let reversed = String(shifted.reversed())
        guard let jsonData = decodeBase64Flexible(reversed),
              let jsonObject = try? JSONSerialization.jsonObject(with: jsonData) as? [String: Any] else {
            return nil
        }
        return jsonObject
    }

    private func decodeBase64Flexible(_ raw: String) -> Data? {
        let remainder = raw.count % 4
        let padded = remainder == 0 ? raw : raw + String(repeating: "=", count: 4 - remainder)
        return Data(base64Encoded: padded)
    }

    private func extractMediaFire(url: URL, title: String, episodeURL: URL, nextEpisodeURL: URL?) async throws -> ResolvedStream {
        let html = try await fetchHTML(url: url, referer: "https://animeid.online/")
        let directHref = firstMatch(#"id="downloadButton"[^>]*href="([^"]+)""#, in: html)
            ?? firstMatch(#"href="(https?://download[^"]+)"[^>]*id="downloadButton""#, in: html)
            ?? firstMatch(#"aria-label="Download file"[^>]*href="([^"]+)""#, in: html)

        guard let href = directHref, let streamURL = URL(string: decodeEntities(href)) else {
            throw AnimeIDError.noPlayableStreamFound
        }

        return ResolvedStream(
            title: title,
            subtitle: "MediaFire MP4 (Sin publicidad)",
            streamURL: streamURL,
            headers: [
                "User-Agent": userAgent
            ],
            providerName: "MediaFire",
            episodeURL: episodeURL,
            nextEpisodeURL: nextEpisodeURL
        )
    }

    // MARK: - Networking

    private func fetchHTML(url: URL, referer: String? = nil) async throws -> String {
        var request = URLRequest(url: url)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        if let referer {
            request.setValue(referer, forHTTPHeaderField: "Referer")
        }

        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200...399).contains(http.statusCode) {
            throw AnimeIDError.networkError("Error HTTP \(http.statusCode) al conectar con \(url.host ?? "servidor").")
        }
        if let utf8 = String(data: data, encoding: .utf8) {
            return utf8
        }
        return String(decoding: data, as: UTF8.self)
    }

    // MARK: - HTML Parsers

    private func parseHeroBanners(from html: String) -> [HeroBanner] {
        let chunks = html.components(separatedBy: #"<article class="swiper-slide item""#)
        guard chunks.count > 1 else { return [] }

        var results: [HeroBanner] = []
        for chunk in chunks.dropFirst() {
            let block = chunk.components(separatedBy: "</article>").first ?? chunk
            guard let linkMatch = allMatches(#"<h2>\s*<a[^>]*href="([^"]+)"[^>]*>(.*?)</a>\s*</h2>"#, in: block).first,
                  linkMatch.count >= 3,
                  let seriesURL = resolveURL(linkMatch[1]) else {
                continue
            }

            let title = cleanHTMLText(linkMatch[2])
            let imageURL = extractBestImageURL(from: block)
            let rating = firstMatch(#"fa-star[^>]*></i>\s*([0-9.]+)"#, in: block) ?? ""
            let synopsis = firstMatch(#"<p>(.*?)</p>"#, in: block).map(cleanHTMLText) ?? ""
            let badge = firstMatch(#"<div[^>]*class="hero-meta"[^>]*>\s*<span>(.*?)</span>"#, in: block).map(cleanHTMLText) ?? "TV"
            let audioBadge = extractAudioBadge(from: block)

            results.append(HeroBanner(
                id: seriesURL.absoluteString,
                title: title,
                seriesURL: seriesURL,
                imageURL: imageURL,
                rating: rating,
                synopsis: synopsis,
                badge: badge,
                audioBadge: audioBadge
            ))
        }
        return results
    }

    private func parseEpisodeCards(from html: String) -> [AnimeCard] {
        let chunks = html.components(separatedBy: #"<article class="bs styletwo">"#)
        guard chunks.count > 1 else { return [] }
        return chunks.dropFirst().compactMap { parseArticleCard(chunk: $0, defaultIsEpisode: true) }
    }

    private func parseCatalogCards(from html: String) -> [AnimeCard] {
        let chunks = html.components(separatedBy: #"<article class="bs "#)
        guard chunks.count > 1 else { return [] }
        return chunks.dropFirst().compactMap { chunk in
            if chunk.hasPrefix("styletwo") { return nil }
            return parseArticleCard(chunk: chunk, defaultIsEpisode: false)
        }
    }

    private func parseArticleCard(chunk: String, defaultIsEpisode: Bool) -> AnimeCard? {
        let block = chunk.components(separatedBy: "</article>").first ?? chunk
        guard let href = firstMatch(#"<a[^>]*href="([^"]+)""#, in: block),
              let url = resolveURL(href) else {
            return nil
        }

        let isEpisode = defaultIsEpisode || !url.path.hasPrefix("/anime/")
        let imageURL = extractBestImageURL(from: block)
        let typeBadge = firstMatch(#"<div[^>]*class="typez[^"]*"[^>]*>(.*?)</div>"#, in: block).map(cleanHTMLText) ?? ""
        let epx = firstMatch(#"<span[^>]*class="epx"[^>]*>(.*?)</span>"#, in: block).map(cleanHTMLText) ?? ""
        let audioBadge = extractAudioBadge(from: block)
        let seriesTitle = firstMatch(#"<div[^>]*class="tite1"[^>]*>(.*?)</div>"#, in: block).map(cleanHTMLText) ?? ""
        let h2Title = firstMatch(#"<h2[^>]*>(.*?)</h2>"#, in: block).map(cleanHTMLText) ?? ""
        let attrTitle = firstMatch(#"<a[^>]*title="([^"]+)""#, in: block).map(cleanHTMLText) ?? ""
        let timeAgo = firstMatch(#"<div[^>]*class="sosev"[^>]*>\s*<span>(.*?)</span>"#, in: block).map(cleanHTMLText) ?? ""

        let displayTitle = !seriesTitle.isEmpty ? seriesTitle : (!h2Title.isEmpty ? h2Title : attrTitle)
        guard !displayTitle.isEmpty else { return nil }

        return AnimeCard(
            id: url.absoluteString,
            title: displayTitle,
            seriesTitle: seriesTitle.isEmpty ? displayTitle : seriesTitle,
            episodeLabel: epx,
            imageURL: imageURL,
            url: url,
            badge: typeBadge,
            audioBadge: audioBadge,
            timeAgo: timeAgo,
            isEpisode: isEpisode
        )
    }

    private func parseRankingCards(from html: String) -> [AnimeCard] {
        let chunks = html.components(separatedBy: #"<li class="ranking-entry"#)
        guard chunks.count > 1 else { return [] }
        var cards: [AnimeCard] = []
        for chunk in chunks.dropFirst() {
            let block = chunk.components(separatedBy: "</li>").first ?? chunk
            guard let linkMatch = allMatches(#"<h4>\s*<a[^>]*href="([^"]+)"[^>]*>(.*?)</a>\s*</h4>"#, in: block).first,
                  linkMatch.count >= 3,
                  let url = resolveURL(linkMatch[1]) else {
                continue
            }
            let title = cleanHTMLText(linkMatch[2])
            let pos = firstMatch(#"<span[^>]*class="ranking-position"[^>]*>(.*?)</span>"#, in: block).map(cleanHTMLText) ?? ""
            let imageURL = extractBestImageURL(from: block)
            let audio = extractAudioBadge(from: block)
            cards.append(AnimeCard(
                id: "rank-\(url.absoluteString)",
                title: title,
                seriesTitle: title,
                episodeLabel: pos.isEmpty ? "Top" : "#\(pos)",
                imageURL: imageURL,
                url: url,
                badge: "TOP",
                audioBadge: audio,
                timeAgo: "",
                isEpisode: false
            ))
        }
        return cards
    }

    private func parseScheduleDays(from html: String) -> [ScheduleDay] {
        let panels = html.components(separatedBy: #"<section class="schedule-day-panel""#)
        guard panels.count > 1 else { return [] }
        var days: [ScheduleDay] = []

        for (index, panel) in panels.dropFirst().enumerated() {
            let section = panel.components(separatedBy: "</section>").first ?? panel
            let dayTitle = firstMatch(#"<h2>(.*?)</h2>"#, in: section).map(cleanHTMLText) ?? "Día \(index + 1)"

            let cardChunks = section.components(separatedBy: #"<article class="schedule-card">"#)
            let items: [ScheduleItem] = cardChunks.dropFirst().compactMap { chunk in
                let block = chunk.components(separatedBy: "</article>").first ?? chunk
                guard let href = firstMatch(#"<a[^>]*href="([^"]+)""#, in: block),
                      let url = resolveURL(href) else {
                    return nil
                }
                let title = firstMatch(#"<h3>(.*?)</h3>"#, in: block).map(cleanHTMLText) ?? ""
                let ep = firstMatch(#"<span[^>]*class="schedule-episode"[^>]*>(.*?)</span>"#, in: block).map(cleanHTMLText) ?? ""
                let time = firstMatch(#"<span[^>]*class="schedule-time"[^>]*>(.*?)</span>"#, in: block).map(cleanHTMLText) ?? ""
                let state = firstMatch(#"<span[^>]*class="schedule-state[^"]*"[^>]*>(.*?)</span>"#, in: block).map(cleanHTMLText) ?? ""
                let audio = extractAudioBadge(from: block)
                let imageURL = extractBestImageURL(from: block)
                return ScheduleItem(
                    id: "\(index)-\(url.absoluteString)",
                    title: title,
                    episodeLabel: ep,
                    time: time,
                    state: state,
                    audioBadge: audio,
                    imageURL: imageURL,
                    url: url,
                    isEpisode: !url.path.hasPrefix("/anime/")
                )
            }

            if !items.isEmpty {
                days.append(ScheduleDay(id: "\(index)-\(dayTitle)", dayTitle: dayTitle, items: items))
            }
        }
        return days
    }

    // MARK: - Utilities

    private func detectProvider(from url: URL) -> MirrorProvider {
        let host = url.host?.lowercased() ?? ""
        if host.contains("voe.") || host.contains("loritrainingstate") {
            return .voe
        }
        if host.contains("mediafire.") {
            return .mediafire
        }
        if host.contains("bysebuho.") {
            return .bysebuho
        }
        if host.contains("peeplayer.") {
            return .peeplayer
        }
        return .other
    }

    private func priorityScore(_ provider: MirrorProvider) -> Int {
        switch provider {
        case .voe: return 0
        case .mediafire: return 1
        case .bysebuho: return 2
        case .peeplayer: return 3
        case .other: return 4
        }
    }

    private func extractAudioBadge(from html: String) -> String {
        let hasSub = html.contains("language-badge-sub")
        let hasLat = html.contains("language-badge-lat")
        if hasSub && hasLat { return "SUB · LAT" }
        if hasLat { return "LAT" }
        if hasSub { return "SUB" }
        return ""
    }

    private func extractBestImageURL(from html: String) -> URL? {
        if let srcset = firstMatch(#"srcset="([^"]+)""#, in: html) {
            let candidates = srcset.split(separator: ",").compactMap { part -> String? in
                part.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: " ").first.map(String.init)
            }
            if let best = candidates.last, let resolved = resolveURL(decodeEntities(best)) {
                return resolved
            }
        }
        if let src = firstMatch(#"<img[^>]*src="([^"]+)""#, in: html) {
            return resolveURL(decodeEntities(src))
        }
        return nil
    }

    private func resolveURL(_ raw: String) -> URL? {
        let trimmed = decodeEntities(raw).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.hasPrefix("//") {
            return URL(string: "https:\(trimmed)")
        }
        if trimmed.hasPrefix("http://") || trimmed.hasPrefix("https://") {
            return URL(string: trimmed)
        }
        return URL(string: trimmed, relativeTo: baseURL)?.absoluteURL
    }

    private func cleanHTMLText(_ raw: String) -> String {
        let withoutTags = raw.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
        let decoded = decodeEntities(withoutTags)
        return decoded
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func decodeEntities(_ text: String) -> String {
        var result = text
        let map: [String: String] = [
            "&amp;": "&",
            "&quot;": "\"",
            "&#039;": "'",
            "&#39;": "'",
            "&apos;": "'",
            "&lt;": "<",
            "&gt;": ">",
            "&nbsp;": " ",
            "&laquo;": "«",
            "&raquo;": "»",
            "&hellip;": "…",
            "&ndash;": "–",
            "&mdash;": "—"
        ]
        for (k, v) in map {
            result = result.replacingOccurrences(of: k, with: v)
        }
        return result
    }

    private func firstMatch(_ pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators, .caseInsensitive]) else {
            return nil
        }
        let range = NSRange(text.startIndex..., in: text)
        guard let match = regex.firstMatch(in: text, options: [], range: range),
              match.numberOfRanges >= 2,
              let swiftRange = Range(match.range(at: 1), in: text) else {
            return nil
        }
        return String(text[swiftRange])
    }

    private func allMatches(_ pattern: String, in text: String) -> [[String]] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators, .caseInsensitive]) else {
            return []
        }
        let range = NSRange(text.startIndex..., in: text)
        return regex.matches(in: text, options: [], range: range).map { match in
            (0..<match.numberOfRanges).compactMap { idx -> String? in
                guard let r = Range(match.range(at: idx), in: text) else { return nil }
                return String(text[r])
            }
        }
    }
}
