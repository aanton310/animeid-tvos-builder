import Foundation

enum AnimeIDError: LocalizedError {
    case invalidURL
    case networkError(String)
    case authError(String)
    case noPlayableStreamFound

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "URL no válida."
        case .networkError(let message):
            return message
        case .authError(let message):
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

struct ProfileSessionResult {
    let user: AuthUser?
    let likedAnimes: [AnimeCard]
}

final class AnimeIDService {
    static let shared = AnimeIDService()

    private let baseURL = URL(string: "https://animeid.online")!
    private let userAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"
    private let session: URLSession
    private let cacheLock = NSLock()
    private var _cachedHomeFeed: HomeFeed?

    private var cachedHomeFeed: HomeFeed? {
        get {
            cacheLock.lock()
            defer { cacheLock.unlock() }
            return _cachedHomeFeed
        }
        set {
            cacheLock.lock()
            defer { cacheLock.unlock() }
            _cachedHomeFeed = newValue
        }
    }

    private init() {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 30
        config.httpCookieStorage = HTTPCookieStorage.shared
        config.httpCookieAcceptPolicy = .always
        config.httpShouldSetCookies = true
        config.httpAdditionalHeaders = [
            "User-Agent": userAgent,
            "Accept-Language": "es-ES,es;q=0.9,en;q=0.8"
        ]
        self.session = URLSession(configuration: config)
    }

    // MARK: - Auth & Reactions

    func login(identifier: String, password: String) async throws -> AuthUser {
        let loginURL = baseURL.appendingPathComponent("login")
        let (loginHTML, _) = try await fetchHTMLWithResponse(url: loginURL)

        guard let token = extractCSRFToken(from: loginHTML) else {
            throw AnimeIDError.authError("No se pudo obtener el token de seguridad de animeid.online.")
        }

        var request = URLRequest(url: loginURL)
        request.httpMethod = "POST"
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("application/x-www-form-urlencoded; charset=utf-8", forHTTPHeaderField: "Content-Type")
        request.setValue(token, forHTTPHeaderField: "X-CSRF-TOKEN")
        request.setValue("https://animeid.online", forHTTPHeaderField: "Origin")
        request.setValue(loginURL.absoluteString, forHTTPHeaderField: "Referer")
        request.httpBody = formEncodedBody([
            ("_token", token),
            ("login", identifier.trimmingCharacters(in: .whitespacesAndNewlines)),
            ("password", password)
        ])

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw AnimeIDError.authError("Respuesta inválida del servidor.")
        }

        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        if (200...299).contains(http.statusCode), json?["authenticated"] as? Bool == true {
            return AuthUser(
                id: identifier.lowercased(),
                displayName: identifier.trimmingCharacters(in: .whitespacesAndNewlines),
                loginIdentifier: identifier.trimmingCharacters(in: .whitespacesAndNewlines),
                logoutURL: nil,
                logoutToken: token
            )
        }

        if let errors = json?["errors"] as? [String: [String]] {
            let messages = errors.values.flatMap { $0 }.filter { !$0.isEmpty }
            if !messages.isEmpty {
                throw AnimeIDError.authError(messages.joined(separator: "\n"))
            }
        }
        if let msg = json?["message"] as? String, !msg.isEmpty {
            throw AnimeIDError.authError(msg)
        }
        if http.statusCode == 419 {
            throw AnimeIDError.authError("La sesión de acceso caducó. Inténtalo de nuevo.")
        }
        if http.statusCode == 429 {
            throw AnimeIDError.authError("Demasiados intentos. Espera un momento antes de volver a intentar.")
        }
        throw AnimeIDError.authError("Usuario o contraseña incorrectos.")
    }

    func fetchProfileSession(fallbackIdentifier: String) async throws -> ProfileSessionResult {
        let perfilURL = baseURL.appendingPathComponent("perfil")
        let (html, finalURL) = try await fetchHTMLWithResponse(url: perfilURL)

        if finalURL.path.contains("/login") || html.contains(#"action="/login""#) && !html.contains("logout") {
            return ProfileSessionResult(user: nil, likedAnimes: [])
        }

        let displayName = firstMatch(#"<h1[^>]*>(.*?)</h1>"#, in: html).map(cleanHTMLText)
            ?? firstMatch(#"class="[^"]*account-user[^"]*"[^>]*>(.*?)<"#, in: html).map(cleanHTMLText)
            ?? (fallbackIdentifier.isEmpty ? "Mi cuenta AnimeID" : fallbackIdentifier)

        let logoutMatch = allMatches(#"<form[^>]*action="([^"]*logout[^"]*)"[^>]*>(.*?)</form>"#, in: html).first
        let logoutURL = logoutMatch.flatMap { $0.count >= 2 ? resolveURL($0[1]) : nil }
        let logoutToken = logoutMatch.flatMap { $0.count >= 3 ? extractCSRFToken(from: $0[2]) : nil }
            ?? extractCSRFToken(from: html)

        var likedAnimes = parseCatalogCards(from: html)
        if likedAnimes.isEmpty {
            // Fallback: extract any /anime/<slug>/ links with titles inside profile page
            var seen = Set<String>()
            for m in allMatches(#"<a[^>]*href="(/anime/[^"]+)"[^>]*>(.*?)</a>"#, in: html) where m.count >= 3 {
                guard let url = resolveURL(m[1]) else { continue }
                let cleanTitle = cleanHTMLText(m[2])
                guard !cleanTitle.isEmpty, !seen.contains(url.absoluteString) else { continue }
                seen.insert(url.absoluteString)
                let img = extractBestImageURL(from: m[0])
                likedAnimes.append(AnimeCard(
                    id: url.absoluteString,
                    title: cleanTitle,
                    seriesTitle: cleanTitle,
                    episodeLabel: "",
                    imageURL: img,
                    url: url,
                    badge: "Anime",
                    audioBadge: "",
                    timeAgo: "",
                    isEpisode: false
                ))
            }
        }

        let user = AuthUser(
            id: (fallbackIdentifier.isEmpty ? displayName : fallbackIdentifier).lowercased(),
            displayName: displayName.isEmpty ? "Mi cuenta AnimeID" : displayName,
            loginIdentifier: fallbackIdentifier,
            logoutURL: logoutURL,
            logoutToken: logoutToken
        )
        return ProfileSessionResult(user: user, likedAnimes: likedAnimes)
    }

    func logout(user: AuthUser?) async {
        if let logoutURL = user?.logoutURL ?? URL(string: "https://animeid.online/logout"),
           let token = user?.logoutToken {
            var request = URLRequest(url: logoutURL)
            request.httpMethod = "POST"
            request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
            request.setValue("application/x-www-form-urlencoded; charset=utf-8", forHTTPHeaderField: "Content-Type")
            request.setValue(token, forHTTPHeaderField: "X-CSRF-TOKEN")
            request.httpBody = formEncodedBody([("_token", token)])
            _ = try? await session.data(for: request)
        }

        if let cookies = HTTPCookieStorage.shared.cookies(for: baseURL) {
            for cookie in cookies {
                HTTPCookieStorage.shared.deleteCookie(cookie)
            }
        }
    }

    func toggleHeartReaction(actionURL: URL, csrfToken: String) async throws -> (isLiked: Bool, likeCount: Int) {
        var request = URLRequest(url: actionURL)
        request.httpMethod = "POST"
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("application/x-www-form-urlencoded; charset=utf-8", forHTTPHeaderField: "Content-Type")
        request.setValue(csrfToken, forHTTPHeaderField: "X-CSRF-TOKEN")
        request.setValue("https://animeid.online", forHTTPHeaderField: "Origin")
        request.setValue("https://animeid.online/", forHTTPHeaderField: "Referer")
        request.httpBody = formEncodedBody([
            ("_token", csrfToken),
            ("reaction", "heart")
        ])

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw AnimeIDError.networkError("Respuesta inválida al guardar Me gusta.")
        }
        if http.statusCode == 401 || http.statusCode == 419 {
            throw AnimeIDError.authError("Tu sesión caducó. Inicia sesión nuevamente en la pestaña Cuenta.")
        }
        guard (200...299).contains(http.statusCode),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw AnimeIDError.networkError("No se pudo actualizar Me gusta en animeid.online.")
        }

        let mine = json["mine"] as? [String] ?? []
        let counts = json["counts"] as? [String: Int] ?? [:]
        return (mine.contains("heart"), counts["heart"] ?? 0)
    }

    // MARK: - Public Endpoints

    func fetchHome() async throws -> HomeFeed {
        let html = try await fetchHTML(url: baseURL)
        let heroes = parseHeroBanners(from: html)
        let latest = parseEpisodeCards(from: html)
        let ranking = parseRankingCards(from: html)
        let feed = HomeFeed(heroes: heroes, latestEpisodes: latest, ranking: ranking)
        cachedHomeFeed = feed
        return feed
    }

    func fetchDirectory(filter: AnimeDirectoryFilter, page: Int = 1) async throws -> [AnimeCard] {
        try await fetchDirectory(query: AnimeDirectoryQuery(preset: filter), page: page)
    }

    func fetchDirectory(query: AnimeDirectoryQuery, page: Int = 1) async throws -> [AnimeCard] {
        var components = URLComponents(string: "https://animeid.online/anime")!
        var items: [URLQueryItem] = []
        if !query.type.queryValue.isEmpty {
            items.append(URLQueryItem(name: "type", value: query.type.queryValue))
        }
        if !query.status.queryValue.isEmpty {
            items.append(URLQueryItem(name: "status", value: query.status.queryValue))
        }
        if !query.audio.queryValue.isEmpty {
            items.append(URLQueryItem(name: "sub", value: query.audio.queryValue))
        }
        if !query.genreID.isEmpty {
            items.append(URLQueryItem(name: "genre", value: query.genreID))
        }
        items.append(URLQueryItem(name: "order", value: query.order.queryValue))
        items.append(URLQueryItem(name: "page", value: String(max(1, page))))
        components.queryItems = items

        guard let url = components.url else { throw AnimeIDError.invalidURL }
        let html = try await fetchHTML(url: url)
        return deduplicateCards(parseCatalogCards(from: html))
    }

    static func normalizeSearchQuery(_ raw: String) -> String {
        raw.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func search(query: String, page: Int = 1) async throws -> [AnimeCard] {
        let normalized = Self.normalizeSearchQuery(query)
        guard !normalized.isEmpty else { return [] }

        let primary = try await fetchSearchResults(term: normalized, page: page)
        if !primary.isEmpty || page > 1 {
            return rankSearchResults(primary, for: normalized)
        }

        for candidate in buildFallbackSearchQueries(for: normalized) {
            try Task.checkCancellation()
            let fallbackCards = try await fetchSearchResults(term: candidate, page: 1)
            if !fallbackCards.isEmpty {
                return rankSearchResults(fallbackCards, for: normalized)
            }
        }

        let localMatches = try await findMatchingHomeCards(for: normalized)
        return rankSearchResults(localMatches, for: normalized)
    }

    private func fetchSearchResults(term: String, page: Int) async throws -> [AnimeCard] {
        let baseString = page > 1 ? "https://animeid.online/page/\(page)/" : "https://animeid.online/"
        var components = URLComponents(string: baseString)!
        components.queryItems = [URLQueryItem(name: "s", value: term)]
        guard let url = components.url else { throw AnimeIDError.invalidURL }
        let html = try await fetchHTML(url: url)
        return deduplicateCards(parseCatalogCards(from: html))
    }

    private func buildFallbackSearchQueries(for normalized: String) -> [String] {
        var candidates: [String] = []
        var seen = Set<String>([normalized.lowercased()])

        func appendCandidate(_ raw: String) {
            let clean = Self.normalizeSearchQuery(raw)
            let key = clean.lowercased()
            guard !clean.isEmpty, clean.count >= 2, !seen.contains(key) else { return }
            seen.insert(key)
            candidates.append(clean)
        }

        let folded = Self.foldForComparison(normalized)
        let withoutPunctuation = normalized.replacingOccurrences(
            of: "[:\\-—–/()\\[\\]¡!¿?'\".,·]+",
            with: " ",
            options: .regularExpression
        )
        appendCandidate(withoutPunctuation)
        appendCandidate(folded)

        let strippedSeason = withoutPunctuation.replacingOccurrences(
            of: "\\b(temporada|season|parte|part|sub espanol|sub español|audio latino|latino|s)\\s*\\d*\\b",
            with: " ",
            options: [.regularExpression, .caseInsensitive]
        )
        appendCandidate(strippedSeason)

        if let colonPrefix = normalized.components(separatedBy: ":").first {
            appendCandidate(colonPrefix)
        }

        let tokens = folded.split(separator: " ").map(String.init)
        if tokens.count >= 3 {
            appendCandidate(tokens.prefix(2).joined(separator: " "))
        }
        if tokens.count >= 2 {
            appendCandidate(tokens[0])
        }
        return candidates
    }

    private func findMatchingHomeCards(for normalizedQuery: String) async throws -> [AnimeCard] {
        let feed: HomeFeed
        if let cached = cachedHomeFeed {
            feed = cached
        } else {
            feed = try await fetchHome()
        }

        let foldedQuery = Self.foldForComparison(normalizedQuery)
        let tokens = foldedQuery.split(separator: " ").map(String.init).filter { $0.count >= 2 }
        guard !tokens.isEmpty else { return [] }

        var pool: [AnimeCard] = []
        for hero in feed.heroes {
            pool.append(AnimeCard(
                id: "hero-\(hero.seriesURL.absoluteString)",
                title: hero.title,
                seriesTitle: hero.title,
                episodeLabel: "",
                imageURL: hero.imageURL,
                url: hero.seriesURL,
                badge: hero.badge,
                audioBadge: hero.audioBadge,
                timeAgo: "",
                isEpisode: false
            ))
        }
        pool.append(contentsOf: feed.ranking)
        pool.append(contentsOf: feed.latestEpisodes)

        let matched = pool.filter { card in
            let titleFolded = Self.foldForComparison(card.title)
            let seriesFolded = Self.foldForComparison(card.seriesTitle)
            if titleFolded.contains(foldedQuery) || seriesFolded.contains(foldedQuery) {
                return true
            }
            return tokens.allSatisfy { titleFolded.contains($0) || seriesFolded.contains($0) }
        }
        return deduplicateCards(matched)
    }

    private func deduplicateCards(_ cards: [AnimeCard]) -> [AnimeCard] {
        var seen = Set<String>()
        var result: [AnimeCard] = []
        for card in cards {
            let key = canonicalURLKey(card.url)
            guard seen.insert(key).inserted else { continue }
            result.append(card)
        }
        return result
    }

    private func rankSearchResults(_ cards: [AnimeCard], for normalizedQuery: String) -> [AnimeCard] {
        let target = Self.foldForComparison(normalizedQuery)
        guard !target.isEmpty else { return cards }
        let tokens = target.split(separator: " ").map(String.init)

        return cards.enumerated().sorted { lhs, rhs in
            let leftScore = Self.relevanceScore(card: lhs.element, target: target, tokens: tokens)
            let rightScore = Self.relevanceScore(card: rhs.element, target: target, tokens: tokens)
            if leftScore != rightScore {
                return leftScore > rightScore
            }
            return lhs.offset < rhs.offset
        }.map(\.element)
    }

    private static func relevanceScore(card: AnimeCard, target: String, tokens: [String]) -> Int {
        let candidate = foldForComparison(card.seriesTitle.isEmpty ? card.title : card.seriesTitle)
        if candidate == target { return 400 }
        if candidate.hasPrefix(target) { return 300 }
        if candidate.contains(target) { return 200 }
        let tokenMatches = tokens.filter { candidate.contains($0) }.count
        return tokenMatches * 25
    }

    private static func foldForComparison(_ raw: String) -> String {
        raw.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "es_ES"))
            .replacingOccurrences(of: "[:\\-—–/()\\[\\]¡!¿?'\".,·]+", with: " ", options: .regularExpression)
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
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

        let reactionState = parseReactionState(from: html)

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
            episodes: episodes,
            reaction: reactionState
        )
    }

    private func parseReactionState(from html: String) -> ReactionState {
        guard let block = firstMatch(#"<section[^>]*data-content-reactions[^>]*>(.*?)</section>"#, in: html) else {
            return ReactionState(actionURL: nil, csrfToken: nil, isLiked: false, likeCount: 0)
        }

        var actionURL: URL?
        var csrfToken = extractCSRFToken(from: block) ?? extractCSRFToken(from: html)

        if let formMatch = allMatches(#"<form[^>]*data-content-reaction-form[^>]*action="([^"]+)"[^>]*>(.*?)</form>"#, in: block).first,
           formMatch.count >= 3 {
            actionURL = resolveURL(decodeEntities(formMatch[1]))
            if let formToken = extractCSRFToken(from: formMatch[2]) {
                csrfToken = formToken
            }
        } else if let anyForm = allMatches(#"<form[^>]*action="([^"]+)"[^>]*>.*?data-reaction="heart".*?</form>"#, in: block).first,
                  anyForm.count >= 2 {
            actionURL = resolveURL(decodeEntities(anyForm[1]))
        }

        var isLiked = false
        var likeCount = 0

        if let heartBlock = firstMatch(#"(<(?:button|a)[^>]*data-reaction="heart"[^>]*>.*?</(?:button|a)>)"#, in: block) {
            isLiked = heartBlock.contains(#"aria-pressed="true""#)
            if let countStr = firstMatch(#"<(?:strong|span)[^>]*data-reaction-count[^>]*>\s*(\d+)\s*</"#, in: heartBlock)
                ?? firstMatch(#"<strong>\s*(\d+)\s*</strong>"#, in: heartBlock),
               let parsed = Int(countStr) {
                likeCount = parsed
            }
        }

        return ReactionState(
            actionURL: actionURL,
            csrfToken: csrfToken,
            isLiked: isLiked,
            likeCount: likeCount
        )
    }

    func fetchEpisodeInfo(url: URL) async throws -> EpisodeInfo {
        let html = try await fetchHTML(url: url)

        let episodeTitle = firstMatch(#"<h1[^>]*class="[^"]*entry-title[^"]*"[^>]*>(.*?)</h1>"#, in: html)
            .map(cleanHTMLText)
            ?? firstMatch(#"<title>(.*?)</title>"#, in: html).map(cleanHTMLText)
            ?? "Episodio"

        let imageURL = firstMatch(#"<meta\s+property="og:image"\s+content="([^"]+)""#, in: html)
            .flatMap(resolveURL)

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
            let rowChunks = dlSection.components(separatedBy: #"class="episode-download-row""#)
            if rowChunks.count > 1 {
                for row in rowChunks.dropFirst() {
                    let quality = firstMatch(#"class="download-quality"[^>]*>(.*?)</span>"#, in: row).map(cleanHTMLText) ?? ""
                    for link in allMatches(#"<a[^>]*href="([^"]+)"[^>]*>(.*?)</a>"#, in: row) where link.count >= 3 {
                        guard let dlURL = resolveURL(decodeEntities(link[1])) else { continue }
                        let key = dlURL.absoluteString
                        guard !seenURLs.contains(key) else { continue }
                        let provider = detectProvider(from: dlURL)
                        guard provider.isNativelyPlayable else { continue }
                        seenURLs.insert(key)

                        let hostLabel = cleanHTMLText(link[2]).capitalized
                        let suffix = quality.isEmpty ? "" : " · \(quality)"
                        mirrors.append(VideoMirror(
                            id: key,
                            label: "Directo \(hostLabel)\(suffix)",
                            language: quality.isEmpty ? "MP4" : "MP4 · \(quality)",
                            provider: provider,
                            url: dlURL
                        ))
                    }
                }
            } else {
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
        }

        mirrors.sort { lhs, rhs in
            priorityScore(lhs.provider) < priorityScore(rhs.provider)
        }

        return EpisodeInfo(
            episodeTitle: episodeTitle,
            seriesTitle: seriesTitle,
            seriesURL: seriesURL,
            imageURL: imageURL,
            prevEpisodeURL: prevURL,
            nextEpisodeURL: nextURL,
            mirrors: mirrors
        )
    }

    func resolveStream(for mirror: VideoMirror, info: EpisodeInfo, episodeURL: URL) async throws -> ResolvedStream {
        switch mirror.provider {
        case .voe:
            return try await extractVOE(url: mirror.url, info: info, episodeURL: episodeURL)
        case .mediafire:
            return try await extractMediaFire(url: mirror.url, info: info, episodeURL: episodeURL)
        default:
            throw AnimeIDError.noPlayableStreamFound
        }
    }

    func resolveBestPlayableStream(for info: EpisodeInfo, episodeURL: URL) async throws -> ResolvedStream {
        let playableMirrors = info.mirrors.filter { $0.provider.isNativelyPlayable }
        for mirror in playableMirrors {
            if let resolved = try? await resolveStream(for: mirror, info: info, episodeURL: episodeURL) {
                return resolved
            }
        }
        throw AnimeIDError.noPlayableStreamFound
    }

    // MARK: - Stream Extractors (Ad-Free Native Playback)

    private func extractVOE(url: URL, info: EpisodeInfo, episodeURL: URL) async throws -> ResolvedStream {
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
            title: info.episodeTitle,
            subtitle: "VOE (Sin publicidad)",
            seriesTitle: info.seriesTitle,
            seriesURL: info.seriesURL,
            imageURL: info.imageURL,
            streamURL: streamURL,
            headers: [
                "Referer": "\(origin)/",
                "Origin": origin,
                "User-Agent": userAgent
            ],
            providerName: "VOE",
            episodeURL: episodeURL,
            nextEpisodeURL: info.nextEpisodeURL
        )
    }

    private func decodeVOEPayload(_ encoded: String) -> [String: Any]? {
        let rot13 = String(encoded.unicodeScalars.map { scalar -> Character in
            let v = scalar.value
            if v >= 65 && v <= 90 {
                return Character(UnicodeScalar(((v - 65 + 13) % 26) + 65)!)
            } else if v >= 97 && v <= 122 {
                return Character(UnicodeScalar(((v - 97 + 13) % 26) + 97)!)
            }
            return Character(scalar)
        })

        var cleaned = rot13
        for marker in ["@$", "^^", "~@", "#&", "%?", "!!", "*~", "_"] {
            cleaned = cleaned.replacingOccurrences(of: marker, with: "")
        }

        guard let data1 = decodeBase64Flexible(cleaned),
              let step1 = String(data: data1, encoding: .utf8) else {
            return nil
        }

        var shiftedScalars: [UnicodeScalar] = []
        shiftedScalars.reserveCapacity(step1.unicodeScalars.count)
        for scalar in step1.unicodeScalars {
            guard scalar.value >= 3, let next = UnicodeScalar(scalar.value - 3) else {
                return nil
            }
            shiftedScalars.append(next)
        }
        let shifted = String(String.UnicodeScalarView(shiftedScalars))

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

    private func extractMediaFire(url: URL, info: EpisodeInfo, episodeURL: URL) async throws -> ResolvedStream {
        let html = try await fetchHTML(url: url, referer: "https://animeid.online/")
        let directHref = firstMatch(#"id="downloadButton"[^>]*href="([^"]+)""#, in: html)
            ?? firstMatch(#"href="(https?://download[^"]+)"[^>]*id="downloadButton""#, in: html)
            ?? firstMatch(#"aria-label="Download file"[^>]*href="([^"]+)""#, in: html)

        guard let href = directHref, let streamURL = URL(string: decodeEntities(href)) else {
            throw AnimeIDError.noPlayableStreamFound
        }

        return ResolvedStream(
            title: info.episodeTitle,
            subtitle: "MediaFire MP4 (Sin publicidad)",
            seriesTitle: info.seriesTitle,
            seriesURL: info.seriesURL,
            imageURL: info.imageURL,
            streamURL: streamURL,
            headers: [
                "User-Agent": userAgent
            ],
            providerName: "MediaFire",
            episodeURL: episodeURL,
            nextEpisodeURL: info.nextEpisodeURL
        )
    }

    // MARK: - Networking

    private func fetchHTML(url: URL, referer: String? = nil) async throws -> String {
        let (html, _) = try await fetchHTMLWithResponse(url: url, referer: referer)
        return html
    }

    private func fetchHTMLWithResponse(url: URL, referer: String? = nil) async throws -> (String, URL) {
        var request = URLRequest(url: url)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        if let referer {
            request.setValue(referer, forHTTPHeaderField: "Referer")
        }

        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200...399).contains(http.statusCode) {
            throw AnimeIDError.networkError("Error HTTP \(http.statusCode) al conectar con \(url.host ?? "servidor").")
        }
        let html = String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
        return (html, response.url ?? url)
    }

    private func formEncodedBody(_ pairs: [(String, String)]) -> Data? {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "+&=")
        let encoded = pairs.map { key, value in
            let k = key.addingPercentEncoding(withAllowedCharacters: allowed) ?? key
            let v = value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
            return "\(k)=\(v)"
        }.joined(separator: "&")
        return encoded.data(using: .utf8)
    }

    private func extractCSRFToken(from html: String) -> String? {
        firstMatch(#"name="_token"[^>]*value="([^"]+)""#, in: html)
            ?? firstMatch(#"value="([^"]+)"[^>]*name="_token""#, in: html)
            ?? firstMatch(#"<meta[^>]*name="csrf-token"[^>]*content="([^"]+)""#, in: html)
            ?? firstMatch(#""csrf"\s*:\s*"([^"]+)""#, in: html)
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
