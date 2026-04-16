import AppKit
import SwiftUI

final class MenuHostingView<Content: View>: NSHostingView<Content> {
    override var allowsVibrancy: Bool { true }
}

@MainActor
func makeMenuHostingItem<Content: View>(content: Content, width: CGFloat = 320) -> NSMenuItem {
    let item = NSMenuItem()

    // Measure content height
    let controller = NSHostingController(rootView: content)
    let size = controller.sizeThatFits(in: NSSize(width: width, height: CGFloat.greatestFiniteMagnitude))

    // Create hosting view with measured size
    let hostingView = MenuHostingView(rootView: content)
    hostingView.frame = NSRect(origin: .zero, size: NSSize(width: width, height: size.height))

    item.view = hostingView
    return item
}
