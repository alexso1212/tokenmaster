import AppKit

@MainActor
final class StatusItemController {
    private let statusItem: NSStatusItem
    private let store: MetricsStore
    private var observationTask: Task<Void, Never>?

    init(statusItem: NSStatusItem, store: MetricsStore) {
        self.statusItem = statusItem
        self.store = store
    }

    func update() {
        if let errorMessage = store.dbError {
            _ = errorMessage
            let config = NSImage.SymbolConfiguration(paletteColors: [.gray])
            let image = NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: "Error")?
                .withSymbolConfiguration(config)
            statusItem.button?.image = image
            statusItem.button?.imagePosition = .imageLeading
            let attrs: [NSAttributedString.Key: Any] = [
                .foregroundColor: NSColor.gray
            ]
            statusItem.button?.attributedTitle = NSAttributedString(string: " error", attributes: attrs)
            return
        }

        let cost = store.totalTodayCost
        let color: NSColor
        if cost < 5.0 {
            color = NSColor(red: 0.204, green: 0.78, blue: 0.349, alpha: 1)
        } else if cost < 20.0 {
            color = NSColor(red: 1.0, green: 0.839, blue: 0.039, alpha: 1)
        } else {
            color = NSColor(red: 1.0, green: 0.271, blue: 0.227, alpha: 1)
        }

        let image = NSImage(systemSymbolName: "chart.bar.fill", accessibilityDescription: "Cost")?
            .withSymbolConfiguration(.init(paletteColors: [color]))

        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont(name: "Menlo", size: 12)!,
            .foregroundColor: color
        ]
        let attributedTitle = NSAttributedString(string: formatCost(store.totalTodayCost), attributes: attrs)

        statusItem.button?.image = image
        statusItem.button?.imagePosition = .imageLeading
        statusItem.button?.attributedTitle = attributedTitle
    }

    func startObserving() {
        observationTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                self.update()
                await withCheckedContinuation { continuation in
                    withObservationTracking {
                        _ = self.store.totalTodayCost
                        _ = self.store.dbError
                    } onChange: {
                        continuation.resume()
                    }
                }
            }
        }
    }

    func stopObserving() {
        observationTask?.cancel()
        observationTask = nil
    }
}
