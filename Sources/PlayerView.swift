import AVFoundation
import AVKit
import SwiftUI

struct NativePlayerView: UIViewControllerRepresentable {
    let stream: ResolvedStream
    let episodes: [EpisodeItem]
    let currentIndex: Int?
    let onLoadingNextChanged: (Bool) -> Void
    let onNextError: (String) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(
            initialStream: stream,
            episodes: episodes,
            currentIndex: currentIndex,
            onLoadingNextChanged: onLoadingNextChanged,
            onNextError: onNextError
        )
    }

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let controller = AVPlayerViewController()
        let coordinator = context.coordinator
        coordinator.controller = controller

        let item = coordinator.makePlayerItem(for: stream)
        let player = AVPlayer(playerItem: item)
        controller.player = player
        controller.showsPlaybackControls = true

        coordinator.attachEndObserver(to: item)
        coordinator.updateTransportBarMenu()
        player.play()
        return controller
    }

    func updateUIViewController(_ uiViewController: AVPlayerViewController, context: Context) {}

    static func dismantleUIViewController(_ uiViewController: AVPlayerViewController, coordinator: Coordinator) {
        coordinator.tearDown()
        uiViewController.player?.pause()
        uiViewController.player = nil
    }

    final class Coordinator: NSObject {
        weak var controller: AVPlayerViewController?
        private var currentStream: ResolvedStream
        private var episodes: [EpisodeItem]
        private var currentIndex: Int?
        private let onLoadingNextChanged: (Bool) -> Void
        private let onNextError: (String) -> Void
        private var endObserver: NSObjectProtocol?
        private var isAdvancing = false

        init(
            initialStream: ResolvedStream,
            episodes: [EpisodeItem],
            currentIndex: Int?,
            onLoadingNextChanged: @escaping (Bool) -> Void,
            onNextError: @escaping (String) -> Void
        ) {
            self.currentStream = initialStream
            self.episodes = episodes
            self.currentIndex = currentIndex
            self.onLoadingNextChanged = onLoadingNextChanged
            self.onNextError = onNextError
        }

        deinit {
            tearDown()
        }

        func tearDown() {
            if let endObserver {
                NotificationCenter.default.removeObserver(endObserver)
                self.endObserver = nil
            }
        }

        /// Chronological next episode in descending `episodes` array (`currentIndex - 1`).
        private func nextEpisodeTarget() -> (url: URL, nextIndex: Int?, fallbackItem: EpisodeItem?)? {
            if let idx = currentIndex, idx - 1 >= 0, idx - 1 < episodes.count {
                let item = episodes[idx - 1]
                return (item.url, idx - 1, item)
            }
            if !episodes.isEmpty {
                let currentKey = canonicalURLKey(currentStream.episodeURL)
                if let foundIdx = episodes.firstIndex(where: { canonicalURLKey($0.url) == currentKey }),
                   foundIdx - 1 >= 0 {
                    let item = episodes[foundIdx - 1]
                    return (item.url, foundIdx - 1, item)
                }
            }
            if let fallbackURL = currentStream.nextEpisodeURL {
                return (fallbackURL, nil, nil)
            }
            return nil
        }

        func makePlayerItem(for stream: ResolvedStream) -> AVPlayerItem {
            let options: [String: Any] = stream.headers.isEmpty
                ? [:]
                : ["AVURLAssetHTTPHeaderFieldsKey": stream.headers]
            let asset = AVURLAsset(url: stream.streamURL, options: options)
            let item = AVPlayerItem(asset: asset)

            let displayTitle: String
            if let series = stream.seriesTitle, !series.isEmpty {
                displayTitle = "\(series) — \(stream.title)"
            } else {
                displayTitle = stream.title
            }

            let titleMeta = AVMutableMetadataItem()
            titleMeta.identifier = .commonIdentifierTitle
            titleMeta.value = displayTitle as NSString
            titleMeta.extendedLanguageTag = "es"

            let subtitleMeta = AVMutableMetadataItem()
            subtitleMeta.identifier = .commonIdentifierDescription
            subtitleMeta.value = stream.subtitle as NSString
            subtitleMeta.extendedLanguageTag = "es"

            let trackSubtitleMeta = AVMutableMetadataItem()
            trackSubtitleMeta.identifier = .iTunesMetadataTrackSubTitle
            trackSubtitleMeta.value = stream.subtitle as NSString
            trackSubtitleMeta.extendedLanguageTag = "es"

            item.externalMetadata = [titleMeta, subtitleMeta, trackSubtitleMeta]
            return item
        }

        func attachEndObserver(to item: AVPlayerItem) {
            if let endObserver {
                NotificationCenter.default.removeObserver(endObserver)
                self.endObserver = nil
            }
            endObserver = NotificationCenter.default.addObserver(
                forName: .AVPlayerItemDidPlayToEndTime,
                object: item,
                queue: .main
            ) { [weak self] _ in
                self?.advanceToNextEpisode()
            }
        }

        func updateTransportBarMenu() {
            guard let controller else { return }
            if nextEpisodeTarget() != nil {
                let nextAction = UIAction(
                    title: "Siguiente Episodio",
                    image: UIImage(systemName: "forward.end.fill")
                ) { [weak self] _ in
                    self?.advanceToNextEpisode()
                }
                controller.transportBarCustomMenuItems = [nextAction]
            } else {
                controller.transportBarCustomMenuItems = []
            }
        }

        func advanceToNextEpisode() {
            guard !isAdvancing, let target = nextEpisodeTarget() else { return }
            isAdvancing = true
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.onLoadingNextChanged(true)
                defer {
                    self.isAdvancing = false
                    self.onLoadingNextChanged(false)
                }
                do {
                    let info = try await AnimeIDService.shared.fetchEpisodeInfo(url: target.url)
                    let nextStream = try await AnimeIDService.shared.resolveBestPlayableStream(
                        for: info,
                        episodeURL: target.url
                    )
                    let nextItem = self.makePlayerItem(for: nextStream)
                    self.currentStream = nextStream
                    self.currentIndex = target.nextIndex
                    self.attachEndObserver(to: nextItem)
                    self.updateTransportBarMenu()
                    self.controller?.player?.replaceCurrentItem(with: nextItem)
                    self.controller?.player?.play()
                    WatchHistoryStore.shared.recordWatch(stream: nextStream)
                } catch {
                    self.onNextError(error.localizedDescription)
                }
            }
        }
    }
}

struct FullScreenPlayerContainer: View {
    let stream: ResolvedStream
    var episodes: [EpisodeItem] = []
    var currentIndex: Int? = nil

    @Environment(\.dismiss) private var dismiss
    @State private var isLoadingNext = false
    @State private var nextError: String?

    var body: some View {
        ZStack {
            NativePlayerView(
                stream: stream,
                episodes: episodes,
                currentIndex: currentIndex,
                onLoadingNextChanged: { loading in
                    isLoadingNext = loading
                },
                onNextError: { msg in
                    nextError = msg
                }
            )
            .ignoresSafeArea()

            if isLoadingNext {
                LoadingOverlayView(message: "Cargando siguiente episodio…")
            }
        }
        .onAppear {
            WatchHistoryStore.shared.recordWatch(stream: stream)
        }
        .onExitCommand {
            dismiss()
        }
        .alert("No se pudo cargar el siguiente episodio", isPresented: Binding(
            get: { nextError != nil },
            set: { if !$0 { nextError = nil } }
        )) {
            Button("Aceptar", role: .cancel) {}
        } message: {
            Text(nextError ?? "")
        }
    }
}
