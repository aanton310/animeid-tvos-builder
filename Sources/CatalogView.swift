import SwiftUI

struct CatalogView: View {
    let fixedFilter: AnimeDirectoryFilter?
    let onSelectSeries: (URL) -> Void
    let onPlayEpisode: (URL) -> Void

    @State private var selectedFilter: AnimeDirectoryFilter
    @State private var items: [AnimeCard] = []
    @State private var scheduleDays: [ScheduleDay] = []
    @State private var currentPage = 1
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var activeTask: Task<Void, Never>?

    private let columns = [
        GridItem(.adaptive(minimum: 250, maximum: 290), spacing: 36)
    ]

    init(
        fixedFilter: AnimeDirectoryFilter? = nil,
        onSelectSeries: @escaping (URL) -> Void,
        onPlayEpisode: @escaping (URL) -> Void
    ) {
        self.fixedFilter = fixedFilter
        self.onSelectSeries = onSelectSeries
        self.onPlayEpisode = onPlayEpisode
        _selectedFilter = State(initialValue: fixedFilter ?? .recent)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 32) {
                if fixedFilter == nil {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 18) {
                            ForEach(AnimeDirectoryFilter.allCases) { filter in
                                Button(filter.rawValue) {
                                    selectedFilter = filter
                                    startReload(filter: filter)
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(selectedFilter == filter ? Color.accentColor : Color.white.opacity(0.16))
                            }
                        }
                        .padding(.horizontal, 60)
                        .padding(.vertical, 12)
                    }
                } else {
                    Text(selectedFilter.rawValue)
                        .font(.title2.weight(.bold))
                        .padding(.horizontal, 60)
                }

                if isLoading && items.isEmpty && scheduleDays.isEmpty {
                    HStack {
                        Spacer()
                        ProgressView().scaleEffect(1.4)
                        Spacer()
                    }
                    .padding(.top, 120)
                } else if let errorMessage, items.isEmpty && scheduleDays.isEmpty {
                    VStack(spacing: 16) {
                        Text(errorMessage)
                            .font(.headline)
                        Button("Reintentar") {
                            Task { await reload(filter: selectedFilter) }
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 100)
                } else if selectedFilter == .schedule {
                    LazyVStack(alignment: .leading, spacing: 36) {
                        ForEach(scheduleDays) { day in
                            VStack(alignment: .leading, spacing: 14) {
                                Text(day.dayTitle)
                                    .font(.title3.weight(.bold))
                                    .padding(.horizontal, 60)

                                ScrollView(.horizontal, showsIndicators: false) {
                                    LazyHStack(spacing: 32) {
                                        ForEach(day.items) { item in
                                            let card = AnimeCard(
                                                id: item.id,
                                                title: item.title,
                                                seriesTitle: item.title,
                                                episodeLabel: [item.episodeLabel, item.time].filter { !$0.isEmpty }.joined(separator: " · "),
                                                imageURL: item.imageURL,
                                                url: item.url,
                                                badge: item.state.isEmpty ? "TV" : item.state,
                                                audioBadge: item.audioBadge,
                                                timeAgo: "",
                                                isEpisode: item.isEpisode
                                            )
                                            Button {
                                                if item.isEpisode {
                                                    onPlayEpisode(item.url)
                                                } else {
                                                    onSelectSeries(item.url)
                                                }
                                            } label: {
                                                AnimePosterCard(card: card)
                                            }
                                            .buttonStyle(.card)
                                        }
                                    }
                                    .padding(.horizontal, 60)
                                    .padding(.vertical, 16)
                                }
                            }
                        }
                    }
                } else {
                    LazyVGrid(columns: columns, spacing: 48) {
                        ForEach(items) { card in
                            Button {
                                if card.isEpisode {
                                    onPlayEpisode(card.url)
                                } else {
                                    onSelectSeries(card.url)
                                }
                            } label: {
                                AnimePosterCard(card: card)
                            }
                            .buttonStyle(.card)
                        }
                    }
                    .padding(.horizontal, 60)

                    HStack {
                        Spacer()
                        Button {
                            Task { await loadMore() }
                        } label: {
                            if isLoading {
                                ProgressView()
                            } else {
                                Label("Cargar más", systemImage: "plus.circle")
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(isLoading)
                        Spacer()
                    }
                    .padding(.vertical, 24)
                }
            }
            .padding(.bottom, 60)
        }
        .task {
            if items.isEmpty && scheduleDays.isEmpty {
                await reload(filter: selectedFilter)
            }
        }
    }

    private func startReload(filter: AnimeDirectoryFilter) {
        activeTask?.cancel()
        activeTask = Task {
            await reload(filter: filter)
        }
    }

    private func reload(filter: AnimeDirectoryFilter) async {
        isLoading = true
        errorMessage = nil
        currentPage = 1
        items = []
        scheduleDays = []
        do {
            if filter == .schedule {
                let fetched = try await AnimeIDService.shared.fetchSchedule()
                guard !Task.isCancelled else { return }
                scheduleDays = fetched
            } else {
                let fetched = try await AnimeIDService.shared.fetchDirectory(filter: filter, page: 1)
                guard !Task.isCancelled else { return }
                items = fetched
            }
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled else { return }
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }

    private func loadMore() async {
        guard !isLoading else { return }
        isLoading = true
        let nextPage = currentPage + 1
        do {
            let more = try await AnimeIDService.shared.fetchDirectory(filter: selectedFilter, page: nextPage)
            let existing = Set(items.map(\.id))
            let filtered = more.filter { !existing.contains($0.id) }
            items.append(contentsOf: filtered)
            currentPage = nextPage
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }
}

struct ScheduleView: View {
    let onSelectSeries: (URL) -> Void
    let onPlayEpisode: (URL) -> Void

    @State private var days: [ScheduleDay] = []
    @State private var isLoading = true
    @State private var errorMessage: String?

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 40) {
                if isLoading && days.isEmpty {
                    HStack {
                        Spacer()
                        ProgressView().scaleEffect(1.4)
                        Spacer()
                    }
                    .padding(.top, 140)
                } else if let errorMessage, days.isEmpty {
                    VStack(spacing: 16) {
                        Text(errorMessage)
                        Button("Reintentar") {
                            Task { await loadSchedule() }
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 120)
                } else {
                    ForEach(days) { day in
                        VStack(alignment: .leading, spacing: 16) {
                            Text(day.dayTitle)
                                .font(.title2.weight(.bold))
                                .padding(.horizontal, 60)

                            ScrollView(.horizontal, showsIndicators: false) {
                                LazyHStack(spacing: 32) {
                                    ForEach(day.items) { item in
                                        let card = AnimeCard(
                                            id: item.id,
                                            title: item.title,
                                            seriesTitle: item.title,
                                            episodeLabel: [item.episodeLabel, item.time].filter { !$0.isEmpty }.joined(separator: " · "),
                                            imageURL: item.imageURL,
                                            url: item.url,
                                            badge: item.state.isEmpty ? "TV" : item.state,
                                            audioBadge: item.audioBadge,
                                            timeAgo: "",
                                            isEpisode: item.isEpisode
                                        )
                                        Button {
                                            if item.isEpisode {
                                                onPlayEpisode(item.url)
                                            } else {
                                                onSelectSeries(item.url)
                                            }
                                        } label: {
                                            AnimePosterCard(card: card)
                                        }
                                        .buttonStyle(.card)
                                    }
                                }
                                .padding(.horizontal, 60)
                                .padding(.vertical, 20)
                            }
                        }
                    }
                }
            }
            .padding(.bottom, 60)
        }
        .task {
            if days.isEmpty {
                await loadSchedule()
            }
        }
    }

    private func loadSchedule() async {
        isLoading = true
        errorMessage = nil
        do {
            days = try await AnimeIDService.shared.fetchSchedule()
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }
}

struct SearchView: View {
    let onSelectSeries: (URL) -> Void
    let onPlayEpisode: (URL) -> Void

    @State private var query = ""
    @State private var results: [AnimeCard] = []
    @State private var isSearching = false
    @State private var errorMessage: String?
    @State private var activeSearchTask: Task<Void, Never>?

    private let columns = [
        GridItem(.adaptive(minimum: 250, maximum: 290), spacing: 36)
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 32) {
                if isSearching {
                    HStack {
                        Spacer()
                        ProgressView().scaleEffect(1.4)
                        Spacer()
                    }
                    .padding(.top, 120)
                } else if let errorMessage {
                    Text(errorMessage)
                        .font(.headline)
                        .padding(.horizontal, 60)
                } else if results.isEmpty && !query.isEmpty {
                    Text("No se encontraron resultados para «\(query)».")
                        .font(.headline)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 60)
                        .padding(.top, 60)
                } else if results.isEmpty {
                    Text("Escribe el nombre de un anime usando el control remoto.")
                        .font(.headline)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 60)
                        .padding(.top, 60)
                } else {
                    LazyVGrid(columns: columns, spacing: 48) {
                        ForEach(results) { card in
                            Button {
                                if card.isEpisode {
                                    onPlayEpisode(card.url)
                                } else {
                                    onSelectSeries(card.url)
                                }
                            } label: {
                                AnimePosterCard(card: card)
                            }
                            .buttonStyle(.card)
                        }
                    }
                    .padding(.horizontal, 60)
                }
            }
            .padding(.bottom, 60)
        }
        .searchable(text: $query, prompt: "Buscar anime en AnimeID")
        .onSubmit(of: .search) {
            startSearch()
        }
        .onChange(of: query) { _, newValue in
            if newValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                activeSearchTask?.cancel()
                results = []
                errorMessage = nil
                isSearching = false
            }
        }
    }

    private func startSearch() {
        activeSearchTask?.cancel()
        activeSearchTask = Task {
            await performSearch()
        }
    }

    private func performSearch() async {
        isSearching = true
        errorMessage = nil
        do {
            let fetched = try await AnimeIDService.shared.search(query: query)
            guard !Task.isCancelled else { return }
            results = fetched
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled else { return }
            errorMessage = error.localizedDescription
        }
        isSearching = false
    }
}
