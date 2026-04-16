import AppKit

@MainActor
final class StatusItemController {
    private let statusItem: NSStatusItem
    private let store: MetricsStore
    private var observationTask: Task<Void, Never>?
    private let icon = EqualizerIcon()
    private var animationTimer: Timer?

    init(statusItem: NSStatusItem, store: MetricsStore) {
        self.statusItem = statusItem
        self.store = store
    }

    func update() {
        if let errorMessage = store.dbError {
            _ = errorMessage
            stopAnimationTimer()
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
        let hasActive = store.sessions.contains { $0.isActive }

        // Manage animation timer
        if hasActive && animationTimer == nil {
            startAnimationTimer()
        } else if !hasActive && animationTimer != nil {
            stopAnimationTimer()
        }

        // Render icon
        let iconImage = icon.render(cost: cost, isAnimating: hasActive)
        statusItem.button?.image = iconImage
        statusItem.button?.imagePosition = .imageLeading

        // Cost text color: 3-tier threshold (independent of icon colors)
        let textColor: NSColor
        if cost < 5.0 {
            textColor = NSColor(red: 0.204, green: 0.78, blue: 0.349, alpha: 1)
        } else if cost < 20.0 {
            textColor = NSColor(red: 1.0, green: 0.839, blue: 0.039, alpha: 1)
        } else {
            textColor = NSColor(red: 1.0, green: 0.271, blue: 0.227, alpha: 1)
        }

        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont(name: "Menlo", size: 12)!,
            .foregroundColor: textColor,
        ]
        let attributedTitle = NSAttributedString(string: formatCost(cost), attributes: attrs)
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
                        _ = self.store.sessions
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
        stopAnimationTimer()
    }

    // MARK: - Animation Timer

    private func startAnimationTimer() {
        animationTimer = Timer.scheduledTimer(withTimeInterval: 0.125, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.icon.advance()
                let iconImage = self.icon.render(cost: self.store.totalTodayCost, isAnimating: true)
                self.statusItem.button?.image = iconImage
            }
        }
    }

    private func stopAnimationTimer() {
        animationTimer?.invalidate()
        animationTimer = nil
    }
}
