import SwiftUI

struct AnimeDetailView: View {
    private enum DetailFocusTarget: Hashable {
        case resume
        case start
        case latest
        case like
        case synopsisToggle
    }

    let seriesURL: URL
    var isPlayerPresented: Bool = false
    let onPlayEpisode: (URL, [EpisodeItem], Int?) -> Void

    @ObservedObject private var history = WatchHistoryStore.shared
    @ObservedObject private var likedStore = LikedAnimesStore.shared
    @ObservedObject private var authStore = AuthSessionStore.shared

    @State private var detail: AnimeDetail?
    @State private var isLoading = true
    @State private var isUpdatingLike = false
    @State private var showFullSynopsis = false
    @State private var likeNotice: String?
    @State private var errorMessage: String?
    @FocusState private var focusedAction: DetailFocusTarget?

    var body: some View {
        ZStack {
            if isLoading {
                ProgressView("Cargando ficha…")
                    .scaleEffect(1.3)
            } else if let errorMessage {
                VStack(spacing: 18) {
                    Text(errorMessage)
                        .font(.headline)
                    Button("Reintentar") {
                        Task { await loadDetail() }
                    }
                    .buttonStyle(.borderedProminent)
                }
            } else if let detail {
                ScrollView {
                    VStack(alignment: .leading, spacing: 40) {
                        headerSection(detail)
                            .focusSection()
                        episodesSection(detail)
                            .focusSection()
                    }
                    .padding(.horizontal, 60)
                    .padding(.top, 52)
                    .padding(.bottom, 64)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            ZStack {
                Color(red: 0.05, green: 0.06, blue: 0.08)

                if let imageURL = detail?.imageURL {
                    GeometryReader { geo in
                        AsyncImage(url: imageURL) { phase in
                            if case .success(let image) = phase {
                                image
                                    .resizable()
                                    .scaledToFill()
                                    .frame(width: geo.size.width, height: geo.size.height)
                                    .clipped()
                                    .blur(radius: 48)
                                    .opacity(0.26)
                            }
                        }
                    }
                }
            }
            .ignoresSafeArea()
        }
        .task(id: canonicalURLKey(seriesURL)) {
            await loadDetail()
        }
        .onChange(of: isPlayerPresented) { _, presented in
            if !presented {
                restoreDefaultFocus()
            }
        }
        .onAppear {
            if detail != nil && !isPlayerPresented && focusedAction == nil {
                restoreDefaultFocus()
            }
        }
    }

    private func restoreDefaultFocus() {
        guard let detail else { return }
        let target: DetailFocusTarget? = resumeEpisodeMatch(in: detail) != nil
            ? .resume
            : (detail.episodes.isEmpty ? .like : .start)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
            if focusedAction == nil {
                focusedAction = target
            }
        }
    }

    private func resumeEpisodeMatch(in detail: AnimeDetail) -> (index: Int, episode: EpisodeItem)? {
        let seriesKey = canonicalURLKey(detail.seriesURL)
        if let entry = history.entries.first(where: { $0.seriesURL.map { canonicalURLKey($0) == seriesKey } ?? false }) {
            let epKey = canonicalURLKey(entry.episodeURL)
            if let idx = detail.episodes.firstIndex(where: { canonicalURLKey($0.url) == epKey }) {
                return (idx, detail.episodes[idx])
            }
        }
        if let idx = detail.episodes.firstIndex(where: { history.isWatched($0.url) }) {
            return (idx, detail.episodes[idx])
        }
        return nil
    }

    private func headerSection(_ detail: AnimeDetail) -> some View {
        let isLiked = detail.reaction.isLiked || likedStore.isLiked(seriesURL: detail.seriesURL)

        return HStack(alignment: .top, spacing: 44) {
            AsyncImage(url: detail.imageURL) { phase in
                switch phase {
                case .success(let image):
                    image
                        .resizable()
                        .scaledToFill()
                default:
                    Color.white.opacity(0.1)
                }
            }
            .frame(width: 320, height: 450)
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .shadow(radius: 20)

            VStack(alignment: .leading, spacing: 18) {
                Text(detail.title)
                    .font(.largeTitle.weight(.bold))
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 14) {
                    if !detail.status.isEmpty { metaChip(detail.status) }
                    if !detail.type.isEmpty { metaChip(detail.type) }
                    if !detail.episodeCount.isEmpty { metaChip("\(detail.episodeCount) eps") }
                    if !detail.studio.isEmpty { metaChip(detail.studio) }
                    if !detail.season.isEmpty { metaChip(detail.season) }
                }

                if !detail.genres.isEmpty {
                    Text(detail.genres.joined(separator: " · "))
                        .font(.callout.weight(.medium))
                        .foregroundStyle(Color.accentColor)
                }

                VStack(alignment: .leading, spacing: 10) {
                    Text(detail.synopsis)
                        .font(.body)
                        .foregroundStyle(.secondary)
                        .lineLimit(showFullSynopsis ? nil : 7)
                        .fixedSize(horizontal: false, vertical: true)

                    if detail.synopsis.count > 260 {
                        Button(showFullSynopsis ? "Mostrar menos" : "Leer sinopsis completa") {
                            showFullSynopsis.toggle()
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(Color.white.opacity(0.16))
                        .focused($focusedAction, equals: .synopsisToggle)
                    }
                }

                HStack(spacing: 20) {
                    if let resume = resumeEpisodeMatch(in: detail) {
                        Button {
                            onPlayEpisode(resume.episode.url, detail.episodes, resume.index)
                        } label: {
                            Label("Continuar Ep. \(resume.episode.number)", systemImage: "play.circle.fill")
                        }
                        .buttonStyle(.borderedProminent)
                        .focused($focusedAction, equals: .resume)
                    }

                    if let first = detail.episodes.last {
                        Button {
                            onPlayEpisode(first.url, detail.episodes, detail.episodes.count - 1)
                        } label: {
                            Label("Empezar Ep. \(first.number)", systemImage: "play.fill")
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(resumeEpisodeMatch(in: detail) == nil ? Color.accentColor : Color.white.opacity(0.18))
                        .focused($focusedAction, equals: .start)
                    }

                    if let latest = detail.episodes.first, detail.episodes.count > 1 {
                        Button {
                            onPlayEpisode(latest.url, detail.episodes, 0)
                        } label: {
                            Label("Último Ep. \(latest.number)", systemImage: "bolt.fill")
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(Color.white.opacity(0.18))
                        .focused($focusedAction, equals: .latest)
                    }

                    Button {
                        Task { await toggleLike(detail) }
                    } label: {
                        if isUpdatingLike {
                            ProgressView()
                        } else {
                            let countLabel = detail.reaction.likeCount > 0 ? " (\(detail.reaction.likeCount))" : ""
                            Label(
                                (isLiked ? "Me gusta" : "Dar Me gusta") + countLabel,
                                systemImage: isLiked ? "heart.fill" : "heart"
                            )
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(isLiked ? Color.accentColor : Color.white.opacity(0.18))
                    .focused($focusedAction, equals: .like)
                    .disabled(isUpdatingLike)
                }
                .padding(.top, 8)

                if let likeNotice {
                    Text(likeNotice)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func episodesSection(_ detail: AnimeDetail) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("Episodios (\(detail.episodes.count))")
                .font(.title2.weight(.bold))

            LazyVStack(spacing: 16) {
                ForEach(Array(detail.episodes.enumerated()), id: \.element.id) { index, episode in
                    let watched = history.isWatched(episode.url)
                    Button {
                        onPlayEpisode(episode.url, detail.episodes, index)
                    } label: {
                        HStack(spacing: 20) {
                            Text("EP \(episode.number)")
                                .font(.headline.monospacedDigit())
                                .foregroundStyle(Color.accentColor)
                                .frame(width: 110, alignment: .leading)

                            VStack(alignment: .leading, spacing: 4) {
                                Text(episode.title)
                                    .font(.headline)
                                    .lineLimit(1)
                                if !episode.date.isEmpty {
                                    Text(episode.date)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }

                            Spacer()

                            if !episode.audioBadge.isEmpty {
                                Text(episode.audioBadge)
                                    .font(.caption.weight(.bold))
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 5)
                                    .background(.white.opacity(0.14), in: Capsule())
                            }

                            Image(systemName: watched ? "checkmark.circle.fill" : "play.circle.fill")
                                .font(.title2)
                                .foregroundStyle(watched ? .green : .primary)
                        }
                        .padding(.horizontal, 28)
                        .padding(.vertical, 18)
                        .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func metaChip(_ text: String) -> some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .background(.white.opacity(0.14), in: Capsule())
    }

    private func loadDetail() async {
        isLoading = true
        showFullSynopsis = false
        errorMessage = nil
        do {
            let fetched = try await AnimeIDService.shared.fetchAnimeDetail(url: seriesURL)
            detail = fetched
            if fetched.reaction.isLiked {
                likedStore.setLiked(true, detail: fetched)
            }
            isLoading = false
            focusedAction = fetched.episodes.isEmpty ? .like : .start
        } catch {
            errorMessage = error.localizedDescription
            isLoading = false
        }
    }

    private func toggleLike(_ currentDetail: AnimeDetail) async {
        isUpdatingLike = true
        likeNotice = nil

        let currentLiked = currentDetail.reaction.isLiked || likedStore.isLiked(seriesURL: currentDetail.seriesURL)

        if authStore.isLoggedIn,
           let actionURL = currentDetail.reaction.actionURL,
           let token = currentDetail.reaction.csrfToken {
            do {
                let result = try await AnimeIDService.shared.toggleHeartReaction(actionURL: actionURL, csrfToken: token)
                detail?.reaction.isLiked = result.isLiked
                detail?.reaction.likeCount = result.likeCount
                likedStore.setLiked(result.isLiked, detail: currentDetail)
                likeNotice = result.isLiked ? "Añadido a Me gusta y sincronizado con animeid.online." : "Quitado de Me gusta."
            } catch {
                let nextState = !currentLiked
                detail?.reaction.isLiked = nextState
                likedStore.setLiked(nextState, detail: currentDetail)
                likeNotice = error.localizedDescription
            }
        } else {
            let nextState = !currentLiked
            detail?.reaction.isLiked = nextState
            likedStore.setLiked(nextState, detail: currentDetail)
            likeNotice = nextState
                ? "Guardado en Me gusta (inicia sesión en Cuenta para sincronizar con la web)."
                : "Quitado de Me gusta."
        }

        isUpdatingLike = false
    }
}

struct EpisodeResolverSheet: View {
    let episodeURL: URL
    let onOpenSeries: (URL) -> Void
    let onPlayStream: (ResolvedStream) -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var info: EpisodeInfo?
    @State private var isLoading = true
    @State private var resolvingMirrorID: String?
    @State private var errorMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 28) {
            if isLoading {
                VStack(spacing: 18) {
                    ProgressView().scaleEffect(1.4)
                    Text("Extrayendo servidores sin publicidad…")
                        .font(.headline)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let info {
                Text(info.episodeTitle)
                    .font(.title2.weight(.bold))

                if let seriesTitle = info.seriesTitle {
                    Text(seriesTitle)
                        .font(.headline)
                        .foregroundStyle(.secondary)
                }

                HStack(spacing: 20) {
                    let playable = info.mirrors.filter { $0.provider.isNativelyPlayable }
                    if !playable.isEmpty {
                        Button {
                            Task { await autoPlay(info) }
                        } label: {
                            Label("Reproducir en 4K (Sin anuncios)", systemImage: "play.fill")
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(resolvingMirrorID != nil)
                    }

                    if let seriesURL = info.seriesURL {
                        Button {
                            dismiss()
                            onOpenSeries(seriesURL)
                        } label: {
                            Label("Ver ficha y episodios", systemImage: "list.bullet")
                        }
                        .buttonStyle(.bordered)
                    }
                }

                if let errorMessage {
                    Text(errorMessage)
                        .font(.callout)
                        .foregroundStyle(.red)
                }

                Text("Servidores compatibles (Apple TV)")
                    .font(.headline)
                    .padding(.top, 8)

                ScrollView {
                    VStack(spacing: 14) {
                        ForEach(info.mirrors.filter { $0.provider.isNativelyPlayable }) { mirror in
                            Button {
                                Task { await playMirror(mirror, info: info) }
                            } label: {
                                HStack {
                                    Label(mirror.label, systemImage: "play.tv")
                                    Spacer()
                                    if resolvingMirrorID == mirror.id {
                                        ProgressView()
                                    } else {
                                        Text(mirror.language)
                                            .font(.caption.weight(.bold))
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 4)
                                            .background(.white.opacity(0.15), in: Capsule())
                                    }
                                }
                                .padding(.horizontal, 24)
                                .padding(.vertical, 16)
                                .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            }
                            .buttonStyle(.plain)
                            .disabled(resolvingMirrorID != nil)
                        }

                        if info.mirrors.filter({ $0.provider.isNativelyPlayable }).isEmpty {
                            Text("Este episodio no tiene espejos compatibles (VOE o MediaFire) disponibles.")
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            } else if let errorMessage {
                VStack(spacing: 18) {
                    Text(errorMessage)
                    Button("Reintentar") {
                        Task { await loadInfo() }
                    }
                    .buttonStyle(.borderedProminent)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(60)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .task {
            await loadInfo()
        }
    }

    private func loadInfo() async {
        isLoading = true
        errorMessage = nil
        do {
            let fetched = try await AnimeIDService.shared.fetchEpisodeInfo(url: episodeURL)
            info = fetched
            isLoading = false
        } catch {
            errorMessage = error.localizedDescription
            isLoading = false
        }
    }

    private func autoPlay(_ info: EpisodeInfo) async {
        resolvingMirrorID = "auto"
        errorMessage = nil
        do {
            let stream = try await AnimeIDService.shared.resolveBestPlayableStream(for: info, episodeURL: episodeURL)
            dismiss()
            onPlayStream(stream)
        } catch {
            errorMessage = error.localizedDescription
        }
        resolvingMirrorID = nil
    }

    private func playMirror(_ mirror: VideoMirror, info: EpisodeInfo) async {
        resolvingMirrorID = mirror.id
        errorMessage = nil
        do {
            let stream = try await AnimeIDService.shared.resolveStream(
                for: mirror,
                info: info,
                episodeURL: episodeURL
            )
            dismiss()
            onPlayStream(stream)
        } catch {
            errorMessage = "Error en \(mirror.provider.rawValue): \(error.localizedDescription)"
        }
        resolvingMirrorID = nil
    }
}
