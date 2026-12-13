import SwiftUI

struct CatalogView: View {
    private enum CatalogMode: Hashable {
        case directory
        case schedule
    }

    private enum FilterDimension: String, Hashable {
        case type, status, audio, genre, order
    }

    let fixedFilter: AnimeDirectoryFilter?
    let onSelectSeries: (URL) -> Void
    let onPlayEpisode: (URL) -> Void

    @State private var mode: CatalogMode
    @State private var query: AnimeDirectoryQuery
    @State private var expandedDimension: FilterDimension?
    @State private var items: [AnimeCard] = []
    @State private var scheduleDays: [ScheduleDay] = []
    @State private var currentPage = 1
    @State private var hasMorePages = false
    @State private var isLoading = false
    @State private var isLoadingMore = false
    @State private var errorMessage: String?
    @State private var activeTask: Task<Void, Never>?
    @State private var pendingFocusID: String?
    @FocusState private var focusedFilterHeader: FilterDimension?
    @FocusState private var focusedDrawerOption: String?
    @FocusState private var focusedItemID: String?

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
        ScrollViewReader { proxy in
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
                    let rows = stride(from: 0, to: items.count, by: 5).map {
                        Array(items[$0..<min($0 + 5, items.count)])
                    }
                    LazyVStack(alignment: .leading, spacing: 48) {
                        ForEach(Array(rows.enumerated()), id: \.offset) { _, rowItems in
                            HStack(spacing: 36) {
                                ForEach(rowItems) { card in
                                    let cardKey = canonicalURLKey(card.url)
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
                                    .id(cardKey)
                                    .focused($focusedItemID, equals: cardKey)
                                }
                                Spacer(minLength: 0)
                            }
                        }
                    }
                    .padding(.horizontal, 60)

                    HStack {
                        Spacer()
                        if hasMorePages {
                            Button {
                                guard !isLoadingMore else { return }
                                Task { await loadMore() }
                            } label: {
                                HStack(spacing: 12) {
                                    ZStack {
                                        if isLoadingMore {
                                            ProgressView()
                                        } else {
                                            Image(systemName: "plus.circle")
                                        }
                                    }
                                    .frame(width: 28, height: 28)
                                    Text(isLoadingMore ? "Cargando página \(currentPage + 1)…" : "Cargar más")
                                }
                                .frame(minWidth: 460)
                            }
                            .buttonStyle(.borderedProminent)
                            .id("cat_load_more")
                            .focused($focusedItemID, equals: "cat_load_more")
                        } else {
                            Text("Mostrando \(items.count) resultados")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 24)
                    .focusSection()
                }
            }
            .padding(.bottom, 60)
        }
        .onChange(of: pendingFocusID) { _, targetID in
            guard let targetID else { return }
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(60))
                proxy.scrollTo(targetID, anchor: .center)
                try? await Task.sleep(for: .milliseconds(150))
                focusedItemID = targetID
                try? await Task.sleep(for: .milliseconds(80))
                if focusedItemID != targetID {
                    proxy.scrollTo(targetID, anchor: .center)
                    focusedItemID = targetID
                }
                pendingFocusID = nil
            }
        }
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
                    expandedDimension = nil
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
                        .buttonStyle(.borderedProminent)
                        .tint(Color.white.opacity(0.18))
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
                        filterHeaderButton(
                            dimension: .type,
                            prefix: "Tipo",
                            value: query.type.rawValue,
                            systemImage: "film.stack",
                            active: query.type != .all,
                            identifier: "filter_tipo"
                        )
                        filterHeaderButton(
                            dimension: .status,
                            prefix: "Estado",
                            value: query.status.rawValue,
                            systemImage: "antenna.radiowaves.left.and.right",
                            active: query.status != .all,
                            identifier: "filter_estado"
                        )
                        filterHeaderButton(
                            dimension: .audio,
                            prefix: "Audio",
                            value: query.audio.rawValue,
                            systemImage: "captions.bubble",
                            active: query.audio != .all,
                            identifier: "filter_audio"
                        )
                        filterHeaderButton(
                            dimension: .genre,
                            prefix: "Género",
                            value: query.selectedGenre.name,
                            systemImage: "tag.fill",
                            active: !query.genreID.isEmpty,
                            identifier: "filter_genero"
                        )
                        filterHeaderButton(
                            dimension: .order,
                            prefix: "Orden",
                            value: query.order.rawValue,
                            systemImage: "arrow.up.arrow.down",
                            active: query.order != .update,
                            identifier: "filter_orden"
                        )
                    }
                    .padding(.horizontal, 60)
                    .padding(.vertical, 8)
                }
                .focusSection()

                if let expandedDimension {
                    expandedFilterDrawer(for: expandedDimension)
                }
            }
        }
    }

    private func filterHeaderButton(
        dimension: FilterDimension,
        prefix: String,
        value: String,
        systemImage: String,
        active: Bool,
        identifier: String
    ) -> some View {
        let isExpanded = expandedDimension == dimension
        return Button {
            if expandedDimension == dimension {
                expandedDimension = nil
            } else {
                expandedDimension = dimension
                focusedDrawerOption = initialFocusID(for: dimension)
            }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: systemImage)
                Text(active ? "\(prefix): \(value)" : prefix)
                    .lineLimit(1)
                Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                    .font(.caption.weight(.bold))
            }
        }
        .buttonStyle(.borderedProminent)
        .tint(active || isExpanded ? Color.accentColor : Color.white.opacity(0.16))
        .focused($focusedFilterHeader, equals: dimension)
        .accessibilityIdentifier(identifier)
    }

    private func initialFocusID(for dimension: FilterDimension) -> String {
        switch dimension {
        case .type: return "type_\(query.type.rawValue)"
        case .status: return "status_\(query.status.rawValue)"
        case .audio: return "audio_\(query.audio.rawValue)"
        case .genre: return "genre_\(query.genreID)"
        case .order: return "order_\(query.order.rawValue)"
        }
    }

    private func expandedFilterDrawer(for dimension: FilterDimension) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            ScrollView(.horizontal, showsIndicators: false) {
                if dimension == .genre {
                    LazyHGrid(
                        rows: [GridItem(.fixed(66), spacing: 14), GridItem(.fixed(66), spacing: 14)],
                        spacing: 14
                    ) {
                        ForEach(AnimeGenreOption.catalog) { genre in
                            filterOptionButton(
                                title: genre.name,
                                selected: query.genreID == genre.id,
                                focusID: "genre_\(genre.id)",
                                identifier: "filter_option_\(genre.name)"
                            ) {
                                selectOption(dimension: .genre) { $0.genreID = genre.id }
                            }
                        }
                    }
                    .padding(.horizontal, 24)
                    .padding(.vertical, 14)
                } else {
                    HStack(spacing: 14) {
                        switch dimension {
                        case .type:
                            ForEach(AnimeMediaTypeFilter.allCases) { option in
                                filterOptionButton(
                                    title: option.rawValue,
                                    selected: query.type == option,
                                    focusID: "type_\(option.rawValue)",
                                    identifier: "filter_option_\(option.rawValue)"
                                ) {
                                    selectOption(dimension: .type) { $0.type = option }
                                }
                            }
                        case .status:
                            ForEach(AnimeStatusFilter.allCases) { option in
                                filterOptionButton(
                                    title: option.rawValue,
                                    selected: query.status == option,
                                    focusID: "status_\(option.rawValue)",
                                    identifier: "filter_option_\(option.rawValue)"
                                ) {
                                    selectOption(dimension: .status) { $0.status = option }
                                }
                            }
                        case .audio:
                            ForEach(AnimeAudioFilter.allCases) { option in
                                filterOptionButton(
                                    title: option.rawValue,
                                    selected: query.audio == option,
                                    focusID: "audio_\(option.rawValue)",
                                    identifier: "filter_option_\(option.rawValue)"
                                ) {
                                    selectOption(dimension: .audio) { $0.audio = option }
                                }
                            }
                        case .order:
                            ForEach(AnimeOrderFilter.allCases) { option in
                                filterOptionButton(
                                    title: option.rawValue,
                                    selected: query.order == option,
                                    focusID: "order_\(option.rawValue)",
                                    identifier: "filter_option_\(option.rawValue)"
                                ) {
                                    selectOption(dimension: .order) { $0.order = option }
                                }
                            }
                        case .genre:
                            EmptyView()
                        }
                    }
                    .padding(.horizontal, 24)
                    .padding(.vertical, 14)
                }
            }
            .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .padding(.horizontal, 60)
        }
        .focusSection()
        .onExitCommand {
            let returnTarget = dimension
            expandedDimension = nil
            focusedFilterHeader = returnTarget
        }
    }

    private func filterOptionButton(
        title: String,
        selected: Bool,
        focusID: String,
        identifier: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            if selected {
                Label(title, systemImage: "checkmark")
            } else {
                Text(title)
            }
        }
        .buttonStyle(.borderedProminent)
        .tint(selected ? Color.accentColor : Color.white.opacity(0.18))
        .focused($focusedDrawerOption, equals: focusID)
        .accessibilityIdentifier(identifier)
    }

    private func selectOption(dimension: FilterDimension, update: (inout AnimeDirectoryQuery) -> Void) {
        expandedDimension = nil
        focusedFilterHeader = dimension
        applyQueryChange(update)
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
        expandedDimension = nil
        query = AnimeDirectoryQuery()
        focusedFilterHeader = .type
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
            pendingFocusID = filtered.first.map { canonicalURLKey($0.url) } ?? items.last.map { canonicalURLKey($0.url) }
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
    @State private var pendingFocusID: String?
    @FocusState private var focusedItemID: String?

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
        ScrollViewReader { proxy in
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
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
                    let rows = stride(from: 0, to: filteredResults.count, by: 5).map {
                        Array(filteredResults[$0..<min($0 + 5, filteredResults.count)])
                    }
                    LazyVStack(alignment: .leading, spacing: 48) {
                        ForEach(Array(rows.enumerated()), id: \.offset) { _, rowItems in
                            HStack(spacing: 36) {
                                ForEach(rowItems) { card in
                                    let cardKey = canonicalURLKey(card.url)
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
                                    .id(cardKey)
                                    .focused($focusedItemID, equals: cardKey)
                                }
                                Spacer(minLength: 0)
                            }
                        }
                    }
                    .padding(.horizontal, 60)

                    if hasMorePages {
                        HStack {
                            Spacer()
                            Button {
                                guard !isLoadingMore else { return }
                                Task { await loadMoreResults() }
                            } label: {
                                HStack(spacing: 12) {
                                    ZStack {
                                        if isLoadingMore {
                                            ProgressView()
                                        } else {
                                            Image(systemName: "plus.circle")
                                        }
                                    }
                                    .frame(width: 28, height: 28)
                                    Text(isLoadingMore ? "Cargando página \(currentPage + 1)…" : "Cargar más resultados")
                                }
                                .frame(minWidth: 460)
                            }
                            .buttonStyle(.borderedProminent)
                            .id("search_load_more")
                            .focused($focusedItemID, equals: "search_load_more")
                            Spacer()
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 20)
                        .focusSection()
                    }
                }
            }
            .padding(.bottom, 60)
        }
        .onChange(of: pendingFocusID) { _, targetID in
            guard let targetID else { return }
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(60))
                proxy.scrollTo(targetID, anchor: .center)
                try? await Task.sleep(for: .milliseconds(150))
                focusedItemID = targetID
                try? await Task.sleep(for: .milliseconds(80))
                if focusedItemID != targetID {
                    proxy.scrollTo(targetID, anchor: .center)
                    focusedItemID = targetID
                }
                pendingFocusID = nil
            }
        }
        }
        .searchable(text: $query, prompt: "Buscar anime en AnimeID")
        .onSubmit(of: .search) {
            triggerSearch(immediate: true)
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
                                .buttonStyle(.borderedProminent)
                                .tint(Color.white.opacity(0.18))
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
            pendingFocusID = filtered.first.map { canonicalURLKey($0.url) } ?? filteredResults.last.map { canonicalURLKey($0.url) }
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
