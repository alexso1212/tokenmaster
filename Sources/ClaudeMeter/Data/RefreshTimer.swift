import Foundation

@MainActor
final class RefreshTimer {
    private let interval: TimeInterval
    private let store: MetricsStore
    private let reader: SQLiteReader
    private let sessionMapper: SessionMapper
    private var timer: Timer?

    var isRunning: Bool { timer != nil }

    init(interval: TimeInterval = 30, store: MetricsStore, reader: SQLiteReader,
         sessionMapper: SessionMapper = SessionMapper()) {
        self.interval = interval
        self.store = store
        self.reader = reader
        self.sessionMapper = sessionMapper

        // Immediately refresh on init
        Task {
            await refreshNow()
        }
    }

    func start() {
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            guard let self else { return }
            Task { @MainActor in
                await self.refreshNow()
            }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    func refreshNow() async {
        await store.refresh(reader: reader, sessionMapper: sessionMapper)
    }
}
