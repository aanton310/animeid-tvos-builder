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
    @State private var tabPaths: [AnimeIDRootTab: [SeriesRoute]] = [:]
    @State private var episodeSheetTarget: EpisodeSheetTarget?
    @State private var activeStream: ResolvedStream?
    @State private var isQuickResolving = false
    @State private var quickResolveError: String?

    var body: some View {
        TabView(selection: $selectedTab) {
            tabStack(for: .inicio) {
                HomeView(
                    onSelectSeries: openSeries,
                    onPlayEpisode: playEpisodeDirectlyOrChoose
                )
            }
            .tag(AnimeIDRootTab.inicio)
            .tabItem {
                Label("Inicio", systemImage: "house.fill")
            }

            tabStack(for: .directorio) {
                CatalogView(
                    fixedFilter: nil,
                    onSelectSeries: openSeries,
                    onPlayEpisode: playEpisodeDirectlyOrChoose
                )
            }
            .tag(AnimeIDRootTab.directorio)
            .tabItem {
                Label("Directorio", systemImage: "square.grid.2x2.fill")
            }

            tabStack(for: .meGusta) {
                LikedAnimesView(
                    onSelectSeries: openSeries,
                    onBrowseDirectory: { selectedTab = .directorio }
                )
            }
            .tag(AnimeIDRootTab.meGusta)
            .tabItem {
                Label("Me gusta", systemImage: "heart.fill")
            }

            tabStack(for: .historial) {
                HistoryView(
                    onSelectSeries: openSeries,
                    onPlayEpisode: playEpisodeDirectlyOrChoose,
                    onBrowseDirectory: { selectedTab = .directorio }
                )
            }
            .tag(AnimeIDRootTab.historial)
            .tabItem {
                Label("Historial", systemImage: "clock.arrow.circlepath")
            }

            tabStack(for: .buscar) {
                SearchView(
                    onSelectSeries: openSeries,
                    onPlayEpisode: playEpisodeDirectlyOrChoose
                )
            }
            .tag(AnimeIDRootTab.buscar)
            .tabItem {
                Label("Buscar", systemImage: "magnifyingglass")
            }

            tabStack(for: .cuenta) {
                AccountView()
            }
            .tag(AnimeIDRootTab.cuenta)
            .tabItem {
                Label(
                    "Cuenta",
                    systemImage: authStore.isLoggedIn ? "person.crop.circle.fill" : "person.crop.circle"
                )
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
                    activeStream = stream
                }
            )
        }
        .fullScreenCover(item: $activeStream) { stream in
            FullScreenPlayerContainer(stream: stream)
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

    private func pathBinding(for tab: AnimeIDRootTab) -> Binding<[SeriesRoute]> {
        Binding(
            get: { tabPaths[tab] ?? [] },
            set: { tabPaths[tab] = $0 }
        )
    }

    @ViewBuilder
    private func tabStack<Content: View>(for tab: AnimeIDRootTab, @ViewBuilder content: () -> Content) -> some View {
        NavigationStack(path: pathBinding(for: tab)) {
            content()
                .navigationDestination(for: SeriesRoute.self) { route in
                    AnimeDetailView(seriesURL: route.url, onPlayEpisode: playEpisodeDirectlyOrChoose)
                }
        }
    }

    private func openSeries(_ url: URL) {
        let route = SeriesRoute(url: url)
        var path = tabPaths[selectedTab] ?? []
        guard path.last?.id != route.id else { return }
        path.append(route)
        tabPaths[selectedTab] = path
    }

    private func playEpisodeDirectlyOrChoose(_ episodeURL: URL) {
        guard !isQuickResolving else { return }
        isQuickResolving = true
        Task {
            do {
                let info = try await AnimeIDService.shared.fetchEpisodeInfo(url: episodeURL)
                let stream = try await AnimeIDService.shared.resolveBestPlayableStream(for: info, episodeURL: episodeURL)
                isQuickResolving = false
                activeStream = stream
            } catch {
                isQuickResolving = false
                episodeSheetTarget = EpisodeSheetTarget(url: episodeURL)
            }
        }
    }
}
