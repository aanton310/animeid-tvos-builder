import SwiftUI

struct CatalogView: View {
    private enum CatalogMode: Hashable {
        case directory
        case schedule
    }

    let fixedFilter: AnimeDirectoryFilter?
    let onSelectSeries: (URL) -> Void
    let onPlayEpisode: (URL) -> Void

    @State private var mode: CatalogMode
    @State private var query: AnimeDirectoryQuery
    @State private var items: [AnimeCard] = []
    @State private var scheduleDays: [ScheduleDay] = []
    @State private var currentPage = 1
    @State private var hasMorePages = false
    @State private var isLoading = false
    @State private var isLoadingMore = false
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
        _mode = State(initialValue: fixedFilter == .schedule ? .schedule : .directory)
        _query = State(initialValue: fixedFilter.map(AnimeDirectoryQuery.init(preset:)) ?? AnimeDirectoryQuery())
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                if fixedFilter == nil {
                    topControlsHeader
                } else {
                    Text(fixedFilter?.rawValue ?? "Directorio")
                        .font(.title2.weight(.bold))
                        .padding(.horizontal, 60)
                }

                if isLoading && items.isEmpty && scheduleDays.isEmpty {
                    HStack {
                        Spacer()
                        VStack(spacing: 14) {
                            ProgressView().scaleEffect(1.4)
                            Text(mode == .schedule ? "Cargando calendario…" : "Aplicando filtros en AnimeID…")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                    .padding(.top, 110)
                } else if let errorMessage, items.isEmpty && scheduleDays.isEmpty {
                    VStack(spacing: 18) {
                        Text(errorMessage)
                            .font(.headline)
                        Button("Reintentar") {
                            startReload()
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 100)
                } else if mode == .schedule {
                    scheduleContent
                } else if items.isEmpty {
                    VStack(spacing: 18) {
                        Image(systemName: "line.3.horizontal.decrease.circle")
                            .font(.system(size: 56))
                            .foregroundStyle(.secondary)
                        Text("No hay animes con esa combinación de filtros.")
                            .font(.title3.weight(.semibold))
                        Text("Prueba ampliando el género, tipo, audio o estado seleccionado.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                        if !query.isDefault {
                            Button {
                                resetFilters()
                            } label: {
                                Label("Reiniciar filtros", systemImage: "arrow.counterclockwise")
                            }
                            .buttonStyle(.borderedProminent)
                            .padding(.top, 6)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 90)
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
                    .focusSection()

                    HStack {
                        Spacer()
                        if hasMorePages {
                            Button {
                                Task { await loadMore() }
                            } label: {
                                if isLoadingMore {
                                    ProgressView()
                                } else {
                                    Label("Cargar más", systemImage: "plus.circle")
                                }
                            }
                            .buttonStyle(.borderedProminent)
                            .disabled(isLoadingMore)
                        } else {
                            Text("Mostrando \(items.count) resultados")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                    .padding(.vertical, 24)
                }
            }
            .padding(.bottom, 60)
        }
        .task {
            if items.isEmpty && scheduleDays.isEmpty {
                await reload()
            }
        }
    }

    private var topControlsHeader: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 18) {
                Button {
                    guard mode != .directory else { return }
                    mode = .directory
                    startReload()
                } label: {
                    Label("Catálogo", systemImage: "square.grid.2x2.fill")
                }
                .buttonStyle(.borderedProminent)
                .tint(mode == .directory ? Color.accentColor : Color.white.opacity(0.16))
                .accessibilityIdentifier("catalog_mode_directory")

                Button {
                    guard mode != .schedule else { return }
                    mode = .schedule
                    startReload()
                } label: {
                    Label("Calendario", systemImage: "calendar")
                }
                .buttonStyle(.borderedProminent)
                .tint(mode == .schedule ? Color.accentColor : Color.white.opacity(0.16))
                .accessibilityIdentifier("catalog_mode_schedule")

                Spacer()

                if mode == .directory {
                    if !items.isEmpty {
                        Text("\(items.count) títulos")
                            .font(.callout.weight(.medium))
                            .foregroundStyle(.secondary)
                    }

                    if !query.isDefault {
                        Button {
                            resetFilters()
                        } label: {
                            Label("Reiniciar filtros (\(query.activeFilterCount))", systemImage: "arrow.counterclockwise")
                        }
                        .buttonStyle(.bordered)
                        .accessibilityIdentifier("catalog_reset_filters")
                    }
                }
            }
            .padding(.horizontal, 60)
            .padding(.top, 10)
            .focusSection()

            if mode == .directory {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 16) {
                        Menu {
                            ForEach(AnimeMediaTypeFilter.allCases) { option in
                                Button {
                                    applyQueryChange { $0.type = option }
                                } label: {
                                    filterMenuOptionLabel(option.rawValue, selected: query.type == option)
                                }
                            }
                        } label: {
                            filterMenuButtonLabel(
                                prefix: "Tipo",
                                value: query.type.rawValue,
                                systemImage: "film.stack",
                                active: query.type != .all
                            )
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(query.type != .all ? Color.accentColor : Color.white.opacity(0.16))
                        .accessibilityIdentifier("filter_tipo")

                        Menu {
                            ForEach(AnimeStatusFilter.allCases) { option in
                                Button {
                                    applyQueryChange { $0.status = option }
                                } label: {
                                    filterMenuOptionLabel(option.rawValue, selected: query.status == option)
                                }
                            }
                        } label: {
                            filterMenuButtonLabel(
                                prefix: "Estado",
                                value: query.status.rawValue,
                                systemImage: "antenna.radiowaves.left.and.right",
                                active: query.status != .all
                            )
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(query.status != .all ? Color.accentColor : Color.white.opacity(0.16))
                        .accessibilityIdentifier("filter_estado")

                        Menu {
                            ForEach(AnimeAudioFilter.allCases) { option in
                                Button {
                                    applyQueryChange { $0.audio = option }
                                } label: {
                                    filterMenuOptionLabel(option.rawValue, selected: query.audio == option)
                                }
                            }
                        } label: {
                            filterMenuButtonLabel(
                                prefix: "Audio",
                                value: query.audio.rawValue,
                                systemImage: "captions.bubble",
                                active: query.audio != .all
                            )
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(query.audio != .all ? Color.accentColor : Color.white.opacity(0.16))
                        .accessibilityIdentifier("filter_audio")

                        Menu {
                            ForEach(AnimeGenreOption.catalog) { genre in
                                Button {
                                    applyQueryChange { $0.genreID = genre.id }
                                } label: {
                                    filterMenuOptionLabel(genre.name, selected: query.genreID == genre.id)
                                }
                            }
                        } label: {
                            filterMenuButtonLabel(
                                prefix: "Género",
                                value: query.selectedGenre.name,
                                systemImage: "tag.fill",
                                active: !query.genreID.isEmpty
                            )
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(!query.genreID.isEmpty ? Color.accentColor : Color.white.opacity(0.16))
                        .accessibilityIdentifier("filter_genero")

                        Menu {
                            ForEach(AnimeOrderFilter.allCases) { order in
                                Button {
                                    applyQueryChange { $0.order = order }
                                } label: {
                                    filterMenuOptionLabel(order.rawValue, selected: query.order == order)
                                }
                            }
                        } label: {
                            filterMenuButtonLabel(
                                prefix: "Orden",
                                value: query.order.rawValue,
                                systemImage: "arrow.up.arrow.down",
                                active: query.order != .update
                            )
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(query.order != .update ? Color.accentColor : Color.white.opacity(0.16))
                        .accessibilityIdentifier("filter_orden")
                    }
                    .padding(.horizontal, 60)
                    .padding(.vertical, 8)
                }
                .focusSection()
            }
        }
    }

    private func filterMenuButtonLabel(prefix: String, value: String, systemImage: String, active: Bool) -> some View {
        HStack(spacing: 8) {
            Image(systemName: systemImage)
            Text(active ? "\(prefix): \(value)" : prefix)
                .lineLimit(1)
            Image(systemName: "chevron.down")
                .font(.caption.weight(.bold))
        }
    }

    @ViewBuilder
    private func filterMenuOptionLabel(_ title: String, selected: Bool) -> some View {
        if selected {
            Label(title, systemImage: "checkmark")
        } else {
            Text(title)
        }
    }

    private var scheduleContent: some View {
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
    }

    private func applyQueryChange(_ update: (inout AnimeDirectoryQuery) -> Void) {
        var next = query
        update(&next)
        guard next != query else { return }
        query = next
        startReload()
    }

    private func resetFilters() {
        query = AnimeDirectoryQuery()
        startReload()
    }

    private func startReload() {
        activeTask?.cancel()
        activeTask = Task {
            await reload()
        }
    }

    private func reload() async {
        let targetMode = mode
        let targetQuery = query
        isLoading = true
        errorMessage = nil
        currentPage = 1
        hasMorePages = false
        items = []
        scheduleDays = []
        do {
            if targetMode == .schedule {
                let fetched = try await AnimeIDService.shared.fetchSchedule()
                guard !Task.isCancelled else { return }
                scheduleDays = fetched
            } else {
                let fetched = try await AnimeIDService.shared.fetchDirectory(query: targetQuery, page: 1)
                guard !Task.isCancelled else { return }
                items = fetched
                hasMorePages = fetched.count >= 20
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
        guard !isLoading, !isLoadingMore, hasMorePages, mode == .directory else { return }
        isLoadingMore = true
        let nextPage = currentPage + 1
        do {
            let more = try await AnimeIDService.shared.fetchDirectory(query: query, page: nextPage)
            let existing = Set(items.map { canonicalURLKey($0.url) })
            let filtered = more.filter { !existing.contains(canonicalURLKey($0.url)) }
            items.append(contentsOf: filtered)
            currentPage = nextPage
            hasMorePages = !filtered.isEmpty && more.count >= 20
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoadingMore = false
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
    private enum SearchResultFilter: String, CaseIterable, Identifiable {
        case all = "Todos"
        case series = "Series"
        case movies = "Películas"

        var id: String { rawValue }
    }

    let onSelectSeries: (URL) -> Void
    let onPlayEpisode: (URL) -> Void

    @State private var query = ""
    @State private var results: [AnimeCard] = []
    @State private var resultFilter: SearchResultFilter = .all
    @State private var quickSuggestions: [String] = []
    @State private var recentQueries: [String] = []
    @State private var currentPage = 1
    @State private var hasMorePages = false
    @State private var isSearching = false
    @State private var isLoadingMore = false
    @State private var hasExecutedSearch = false
    @State private var lastSearchedQuery = ""
    @State private var errorMessage: String?
    @State private var activeSearchTask: Task<Void, Never>?
    @FocusState private var isFieldFocused: Bool

    private let columns = [
        GridItem(.adaptive(minimum: 250, maximum: 290), spacing: 36)
    ]

    private var normalizedQuery: String {
        AnimeIDService.normalizeSearchQuery(query)
    }

    private var filteredResults: [AnimeCard] {
        switch resultFilter {
        case .all:
            return results
        case .series:
            return results.filter {
                !$0.badge.localizedCaseInsensitiveContains("pel") && !$0.badge.localizedCaseInsensitiveContains("movie")
            }
        case .movies:
            return results.filter {
                $0.badge.localizedCaseInsensitiveContains("pel") || $0.badge.localizedCaseInsensitiveContains("movie")
            }
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                searchHeaderBar

                if !results.isEmpty {
                    resultFilterBar
                }

                if isSearching || (!normalizedQuery.isEmpty && lastSearchedQuery != normalizedQuery && errorMessage == nil) {
                    HStack {
                        Spacer()
                        VStack(spacing: 16) {
                            ProgressView().scaleEffect(1.4)
                            Text("Buscando «\(normalizedQuery)»…")
                                .font(.headline)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                    .padding(.top, 90)
                } else if let errorMessage {
                    VStack(spacing: 16) {
                        Text(errorMessage)
                            .font(.headline)
                        Button("Reintentar") {
                            triggerSearch(immediate: true)
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 80)
                } else if normalizedQuery.isEmpty {
                    suggestionsSection
                } else if hasExecutedSearch && filteredResults.isEmpty {
                    VStack(spacing: 18) {
                        Image(systemName: "magnifyingglass.circle")
                            .font(.system(size: 56))
                            .foregroundStyle(.secondary)
                        Text("No se encontraron resultados para «\(lastSearchedQuery)».")
                            .font(.title3.weight(.semibold))
                        Text("Comprueba el título o prueba una palabra clave del anime.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                        Button {
                            clearSearch()
                        } label: {
                            Label("Limpiar búsqueda", systemImage: "xmark.circle")
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 70)
                } else if !filteredResults.isEmpty {
                    LazyVGrid(columns: columns, spacing: 48) {
                        ForEach(filteredResults) { card in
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
                    .focusSection()

                    if hasMorePages {
                        HStack {
                            Spacer()
                            Button {
                                Task { await loadMoreResults() }
                            } label: {
                                if isLoadingMore {
                                    ProgressView()
                                } else {
                                    Label("Cargar más resultados", systemImage: "plus.circle")
                                }
                            }
                            .buttonStyle(.borderedProminent)
                            .disabled(isLoadingMore)
                            Spacer()
                        }
                        .padding(.vertical, 20)
                    }
                }
            }
            .padding(.bottom, 60)
        }
        .task {
            if quickSuggestions.isEmpty {
                await loadQuickSuggestions()
            }
        }
        .onChange(of: query) { _, newValue in
            handleQueryEdited(newValue)
        }
    }

    private var searchHeaderBar: some View {
        HStack(spacing: 18) {
            HStack(spacing: 14) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("Escribe el nombre del anime…", text: $query)
                    .focused($isFieldFocused)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled(true)
                    .submitLabel(.search)
                    .onSubmit {
                        triggerSearch(immediate: true)
                    }
                    .accessibilityIdentifier("search_text_field")
            }

            Button {
                triggerSearch(immediate: true)
            } label: {
                Label("Buscar", systemImage: "magnifyingglass")
            }
            .buttonStyle(.borderedProminent)
            .disabled(normalizedQuery.isEmpty)
            .accessibilityIdentifier("search_submit_button")

            if !query.isEmpty {
                Button {
                    clearSearch()
                } label: {
                    Label("Limpiar", systemImage: "xmark.circle.fill")
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("search_clear_button")
            }
        }
        .padding(.horizontal, 60)
        .padding(.top, 16)
        .focusSection()
    }

    private var resultFilterBar: some View {
        HStack(spacing: 16) {
            Text("Resultados (\(filteredResults.count))")
                .font(.title3.weight(.bold))

            Spacer()

            ForEach(SearchResultFilter.allCases) { option in
                Button(option.rawValue) {
                    resultFilter = option
                }
                .buttonStyle(.borderedProminent)
                .tint(resultFilter == option ? Color.accentColor : Color.white.opacity(0.16))
            }
        }
        .padding(.horizontal, 60)
        .focusSection()
    }

    private var suggestionsSection: some View {
        VStack(alignment: .leading, spacing: 26) {
            if !recentQueries.isEmpty {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Búsquedas recientes")
                        .font(.title3.weight(.bold))
                        .padding(.horizontal, 60)

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 14) {
                            ForEach(recentQueries, id: \.self) { term in
                                Button {
                                    query = term
                                    triggerSearch(immediate: true)
                                } label: {
                                    Label(term, systemImage: "clock.arrow.circlepath")
                                }
                                .buttonStyle(.bordered)
                            }
                        }
                        .padding(.horizontal, 60)
                        .padding(.vertical, 6)
                    }
                }
                .focusSection()
            }

            VStack(alignment: .leading, spacing: 14) {
                Text("Populares en Inicio (toca para buscar)")
                    .font(.title3.weight(.bold))
                    .padding(.horizontal, 60)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 14) {
                        ForEach(quickSuggestions, id: \.self) { suggestion in
                            Button {
                                query = suggestion
                                triggerSearch(immediate: true)
                            } label: {
                                Label(suggestion, systemImage: "sparkles")
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(Color.white.opacity(0.16))
                        }
                    }
                    .padding(.horizontal, 60)
                    .padding(.vertical, 6)
                }
            }
            .focusSection()

            Text("Escribe al menos 2 letras con el control remoto o elige un anime sugerido arriba.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 60)
        }
    }

    private func handleQueryEdited(_ newValue: String) {
        let normalized = AnimeIDService.normalizeSearchQuery(newValue)
        activeSearchTask?.cancel()
        errorMessage = nil

        if normalized.isEmpty {
            results = []
            resultFilter = .all
            currentPage = 1
            hasMorePages = false
            hasExecutedSearch = false
            lastSearchedQuery = ""
            isSearching = false
            return
        }

        guard normalized.count >= 2 else { return }
        activeSearchTask = Task {
            try? await Task.sleep(nanoseconds: 450_000_000)
            guard !Task.isCancelled else { return }
            await performSearch(term: normalized)
        }
    }

    private func triggerSearch(immediate: Bool) {
        let normalized = normalizedQuery
        guard !normalized.isEmpty else { return }
        activeSearchTask?.cancel()
        activeSearchTask = Task {
            if !immediate {
                try? await Task.sleep(nanoseconds: 250_000_000)
                guard !Task.isCancelled else { return }
            }
            await performSearch(term: normalized)
        }
    }

    private func clearSearch() {
        activeSearchTask?.cancel()
        query = ""
        results = []
        resultFilter = .all
        currentPage = 1
        hasMorePages = false
        hasExecutedSearch = false
        lastSearchedQuery = ""
        errorMessage = nil
        isSearching = false
        isFieldFocused = true
    }

    private func performSearch(term: String) async {
        isSearching = true
        errorMessage = nil
        currentPage = 1
        hasMorePages = false
        resultFilter = .all

        do {
            let fetched = try await AnimeIDService.shared.search(query: term, page: 1)
            guard !Task.isCancelled else { return }
            results = fetched
            lastSearchedQuery = term
            hasExecutedSearch = true
            hasMorePages = fetched.count >= 24
            if !fetched.isEmpty {
                recentQueries.removeAll { $0.caseInsensitiveCompare(term) == .orderedSame }
                recentQueries.insert(term, at: 0)
                if recentQueries.count > 8 {
                    recentQueries = Array(recentQueries.prefix(8))
                }
            }
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled else { return }
            errorMessage = error.localizedDescription
            lastSearchedQuery = term
            hasExecutedSearch = true
        }
        isSearching = false
    }

    private func loadMoreResults() async {
        guard !isSearching, !isLoadingMore, hasMorePages, !lastSearchedQuery.isEmpty else { return }
        isLoadingMore = true
        let nextPage = currentPage + 1
        do {
            let more = try await AnimeIDService.shared.search(query: lastSearchedQuery, page: nextPage)
            let existing = Set(results.map { canonicalURLKey($0.url) })
            let filtered = more.filter { !existing.contains(canonicalURLKey($0.url)) }
            results.append(contentsOf: filtered)
            currentPage = nextPage
            hasMorePages = !filtered.isEmpty && more.count >= 24
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoadingMore = false
    }

    private func loadQuickSuggestions() async {
        do {
            let home = try await AnimeIDService.shared.fetchHome()
            var seen = Set<String>()
            var titles: [String] = []
            for name in home.heroes.map(\.title) + home.ranking.map(\.seriesTitle) + home.latestEpisodes.map(\.seriesTitle) {
                let clean = AnimeIDService.normalizeSearchQuery(name)
                guard !clean.isEmpty, seen.insert(clean.lowercased()).inserted else { continue }
                titles.append(clean)
                if titles.count >= 8 { break }
            }
            if !titles.isEmpty {
                quickSuggestions = titles
                return
            }
        } catch {
            // Fall back to static suggestions below
        }
        quickSuggestions = ["Black Clover Temporada 2", "One Piece", "Tokyo Revengers", "Solo Leveling", "Bleach"]
    }
}
