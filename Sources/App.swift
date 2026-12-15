import SwiftUI

enum AnimeIDRootTab: Hashable {
    case inicio
    case directorio
    case meGusta
    case historial
    case buscar
    case cuenta
}

struct EpisodeSheetTarget: Identifiable {
    let id = UUID()
    let url: URL
}

struct SeriesRoute: Identifiable, Hashable {
    let id: String
    let url: URL

    init(url: URL) {
        self.id = canonicalURLKey(url)
        self.url = url
    }
}

@main
struct AnimeIDTVApp: App {
    var body: some Scene {
        WindowGroup {
            RootTVView()
        }
    }
}

struct RootTVView: View {
    @ObservedObject private var authStore = AuthSessionStore.shared

    @State private var selectedTab: AnimeIDRootTab = .inicio
    @State private var navigationPath: [SeriesRoute] = []
    @State private var episodeSheetTarget: EpisodeSheetTarget?
    @State private var activeStream: ResolvedStream?
    @State private var activeEpisodes: [EpisodeItem] = []
    @State private var activeEpisodeIndex: Int?
    @State private var isQuickResolving = false
    @State private var quickResolveError: String?

    var body: some View {
        NavigationStack(path: $navigationPath) {
            TabView(selection: $selectedTab) {
                HomeView(
                    onSelectSeries: openSeries,
                    onPlayEpisode: openSeriesFromEpisode
                )
                .tag(AnimeIDRootTab.inicio)
                .tabItem {
                    Label("Inicio", systemImage: "house.fill")
                }

                CatalogView(
                    fixedFilter: nil,
                    onSelectSeries: openSeries,
                    onPlayEpisode: { playEpisodeDirectlyOrChoose($0) }
                )
                .tag(AnimeIDRootTab.directorio)
                .tabItem {
                    Label("Directorio", systemImage: "square.grid.2x2.fill")
                }

                LikedAnimesView(
                    onSelectSeries: openSeries,
                    onBrowseDirectory: { selectedTab = .directorio }
                )
                .tag(AnimeIDRootTab.meGusta)
                .tabItem {
                    Label("Me gusta", systemImage: "heart.fill")
                }

                HistoryView(
                    onSelectSeries: openSeries,
                    onPlayEpisode: { playEpisodeDirectlyOrChoose($0) },
                    onBrowseDirectory: { selectedTab = .directorio }
                )
                .tag(AnimeIDRootTab.historial)
                .tabItem {
                    Label("Historial", systemImage: "clock.arrow.circlepath")
                }

                SearchView(
                    onSelectSeries: openSeries,
                    onPlayEpisode: { playEpisodeDirectlyOrChoose($0) }
                )
                .tag(AnimeIDRootTab.buscar)
                .tabItem {
                    Label("Buscar", systemImage: "magnifyingglass")
                }

                AccountView()
                    .tag(AnimeIDRootTab.cuenta)
                    .tabItem {
                        Label(
                            "Cuenta",
                            systemImage: authStore.isLoggedIn ? "person.crop.circle.fill" : "person.crop.circle"
                        )
                    }
            }
            .navigationDestination(for: SeriesRoute.self) { route in
                AnimeDetailView(seriesURL: route.url, isPlayerPresented: activeStream != nil) { episodeURL, episodes, index in
                    playEpisodeDirectlyOrChoose(episodeURL, episodes: episodes, currentIndex: index)
                }
            }
        }
        .overlay {
            if isQuickResolving {
                LoadingOverlayView(message: "Conectando reproductor sin publicidad…")
            }
        }
        .sheet(item: $episodeSheetTarget) { target in
            EpisodeResolverSheet(
                episodeURL: target.url,
                onOpenSeries: openSeries,
                onPlayStream: { stream in
                    activeEpisodes = []
                    activeEpisodeIndex = nil
                    activeStream = stream
                }
            )
        }
        .fullScreenCover(item: $activeStream) { stream in
            FullScreenPlayerContainer(
                stream: stream,
                episodes: activeEpisodes,
                currentIndex: activeEpisodeIndex
            )
        }
        .alert("No se pudo reproducir", isPresented: Binding(
            get: { quickResolveError != nil },
            set: { if !$0 { quickResolveError = nil } }
        )) {
            Button("Aceptar", role: .cancel) {}
        } message: {
            Text(quickResolveError ?? "")
        }
        .task {
            if authStore.isLoggedIn {
                await authStore.refreshSession()
            }
        }
    }

    private func openSeries(_ url: URL) {
        let route = SeriesRoute(url: url)
        guard navigationPath.last?.id != route.id else { return }
        navigationPath.append(route)
    }

    private func openSeriesFromEpisode(_ episodeURL: URL) {
        if episodeURL.path.hasPrefix("/anime/") {
            openSeries(episodeURL)
            return
        }
        guard !isQuickResolving else { return }
        isQuickResolving = true
        Task {
            do {
                let info = try await AnimeIDService.shared.fetchEpisodeInfo(url: episodeURL)
                isQuickResolving = false
                if let seriesURL = info.seriesURL {
                    openSeries(seriesURL)
                } else {
                    episodeSheetTarget = EpisodeSheetTarget(url: episodeURL)
                }
            } catch {
                isQuickResolving = false
                episodeSheetTarget = EpisodeSheetTarget(url: episodeURL)
            }
        }
    }

    private func playEpisodeDirectlyOrChoose(
        _ episodeURL: URL,
        episodes: [EpisodeItem] = [],
        currentIndex: Int? = nil
    ) {
        guard !isQuickResolving else { return }
        isQuickResolving = true
        Task {
            do {
                let info = try await AnimeIDService.shared.fetchEpisodeInfo(url: episodeURL)
                let stream = try await AnimeIDService.shared.resolveBestPlayableStream(for: info, episodeURL: episodeURL)
                isQuickResolving = false
                activeEpisodes = episodes
                activeEpisodeIndex = currentIndex
                activeStream = stream
            } catch {
                isQuickResolving = false
                episodeSheetTarget = EpisodeSheetTarget(url: episodeURL)
            }
        }
    }
}
