import SwiftUI

struct HomeView: View {
    let onSelectSeries: (URL) -> Void
    let onPlayEpisode: (URL) -> Void

    @ObservedObject private var history = WatchHistoryStore.shared

    @State private var heroes: [HeroBanner] = []
    @State private var latestEpisodes: [AnimeCard] = []
    @State private var ranking: [AnimeCard] = []
    @State private var isLoading = true
    @State private var errorMessage: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 44) {
                if isLoading && latestEpisodes.isEmpty {
                    HStack {
                        Spacer()
                        VStack(spacing: 18) {
                            ProgressView()
                                .scaleEffect(1.4)
                            Text("Cargando AnimeID sin publicidad…")
                                .font(.headline)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                    .padding(.top, 180)
                } else if let errorMessage, latestEpisodes.isEmpty {
                    VStack(spacing: 18) {
                        Image(systemName: "wifi.exclamationmark")
                            .font(.system(size: 56))
                            .foregroundStyle(Color.accentColor)
                        Text(errorMessage)
                            .font(.headline)
                        Button("Reintentar") {
                            Task { await loadHome() }
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 140)
                } else {
                    if !heroes.isEmpty {
                        heroShelf
                    }

                    if !history.entries.isEmpty {
                        continueWatchingShelf
                    }

                    if !latestEpisodes.isEmpty {
                        shelfSection(title: "Últimos episodios", items: latestEpisodes, landscape: true)
                    }

                    if !ranking.isEmpty {
                        shelfSection(title: "Ranking destacado", items: ranking, landscape: false)
                    }
                }
            }
            .padding(.bottom, 60)
        }
        .scrollClipDisabled()
        .task {
            if latestEpisodes.isEmpty {
                await loadHome()
            }
        }
    }

    private var heroShelf: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Destacados")
                .font(.title2.weight(.bold))
                .padding(.horizontal, 60)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 36) {
                    ForEach(heroes) { hero in
                        Button {
                            onSelectSeries(hero.seriesURL)
                        } label: {
                            heroCard(hero)
                        }
                        .buttonStyle(.card)
                    }
                }
                .padding(.horizontal, 60)
                .padding(.vertical, 20)
            }
            .scrollClipDisabled()
        }
        .focusSection()
    }

    private var continueWatchingShelf: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Continuar viendo")
                .font(.title2.weight(.bold))
                .padding(.horizontal, 60)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 30) {
                    ForEach(history.entries.prefix(15)) { entry in
                        let card = AnimeCard(
                            id: "continue-\(entry.id)",
                            title: entry.seriesTitle ?? entry.episodeTitle,
                            seriesTitle: entry.seriesTitle ?? entry.episodeTitle,
                            episodeLabel: entry.episodeTitle,
                            imageURL: entry.imageURL,
                            url: entry.seriesURL ?? entry.episodeURL,
                            badge: "HISTORIAL",
                            audioBadge: "",
                            timeAgo: "",
                            isEpisode: entry.seriesURL == nil
                        )
                        Button {
                            if let seriesURL = entry.seriesURL {
                                onSelectSeries(seriesURL)
                            } else {
                                onPlayEpisode(entry.episodeURL)
                            }
                        } label: {
                            AnimePosterCard(
                                card: card,
                                isLandscape: true,
                                watched: true
                            )
                        }
                        .buttonStyle(.card)
                        .contextMenu {
                            Button(role: .destructive) {
                                history.removeEntry(entry)
                            } label: {
                                Label("Quitar de Continuar viendo", systemImage: "trash")
                            }
                        }
                    }
                }
                .padding(.horizontal, 60)
                .padding(.vertical, 20)
            }
            .scrollClipDisabled()
        }
        .focusSection()
    }

    private func heroCard(_ hero: HeroBanner) -> some View {
        ZStack(alignment: .bottomLeading) {
            AsyncImage(url: hero.imageURL) { phase in
                switch phase {
                case .success(let image):
                    image
                        .resizable()
                        .scaledToFill()
                default:
                    Color.white.opacity(0.08)
                }
            }
            .frame(width: 960, height: 420)
            .clipped()

            LinearGradient(
                colors: [.clear, .black.opacity(0.92)],
                startPoint: .top,
                endPoint: .bottom
            )

            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    Text(hero.badge)
                        .font(.caption.weight(.bold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 4)
                        .background(Color.accentColor, in: Capsule())

                    if !hero.audioBadge.isEmpty {
                        Text(hero.audioBadge)
                            .font(.caption.weight(.bold))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 4)
                            .background(.white.opacity(0.2), in: Capsule())
                    }

                    if !hero.rating.isEmpty {
                        Label(hero.rating, systemImage: "star.fill")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.yellow)
                    }
                }

                Text(hero.title)
                    .font(.title2.weight(.bold))
                    .lineLimit(1)

                if !hero.synopsis.isEmpty {
                    Text(hero.synopsis)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
            .padding(32)
        }
        .frame(width: 960, height: 420)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private func shelfSection(title: String, items: [AnimeCard], landscape: Bool) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(title)
                .font(.title2.weight(.bold))
                .padding(.horizontal, 60)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 32) {
                    ForEach(items) { card in
                        Button {
                            if card.isEpisode {
                                onPlayEpisode(card.url)
                            } else {
                                onSelectSeries(card.url)
                            }
                        } label: {
                            AnimePosterCard(
                                card: card,
                                isLandscape: landscape,
                                watched: card.isEpisode && history.isWatched(card.url)
                            )
                        }
                        .buttonStyle(.card)
                    }
                }
                .padding(.horizontal, 60)
                .padding(.vertical, 20)
            }
            .scrollClipDisabled()
        }
        .focusSection()
    }

    private func loadHome() async {
        isLoading = true
        errorMessage = nil
        do {
            let feed = try await AnimeIDService.shared.fetchHome()
            heroes = feed.heroes
            latestEpisodes = feed.latestEpisodes
            ranking = feed.ranking
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }
}
