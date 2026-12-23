import AppKit
import ReboxCore
import SwiftUI

@MainActor
package enum Clipboard {
    /// Checks use their own pasteboard, so they never replace what the owner copied.
    package static var board = NSPasteboard.general

    static func copy(_ text: String) {
        board.clearContents()
        board.setString(text, forType: .string)
    }
}

/// An email address that copies itself when clicked.
struct CopyableAddress: View {
    let address: String
    var showsName = true
    @State private var isHovered = false
    @State private var copies = 0
    @State private var isCopied = false

    var body: some View {
        let parsed = MailAddress(address)
        Button { copy(parsed.email) } label: {
            HStack(spacing: 6) {
                Text(showsName && parsed.name != nil ? "\(parsed.displayName) <\(parsed.email)>" : parsed.email)
                    .font(.small)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Image(systemName: isCopied ? "checkmark" : "square.on.square")
                    .font(.system(size: 10, weight: isCopied ? .bold : .regular))
                    .foregroundStyle(isCopied ? Palette.good : isHovered ? Palette.ink : Palette.tertiary)
                    .frame(width: 12)
            }
            .foregroundStyle(isHovered ? Palette.ink : Palette.secondary)
            .padding(.horizontal, 4)
            .padding(.vertical, 1)
            .background(isHovered ? Palette.fill : .clear, in: RoundedRectangle(cornerRadius: Metrics.radius))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, -4)
        .onHover { isHovered = $0 }
        .help(isCopied ? "Copied" : "Copy \(parsed.email)")
        .contextMenu {
            Button("Copy Address") { copy(parsed.email) }
            if parsed.name != nil {
                Button("Copy Name and Address") { copy("\(parsed.displayName) <\(parsed.email)>") }
            }
        }
        .accessibilityLabel("Copy \(parsed.email)")
        .task(id: copies) {
            guard copies > 0 else { return }
            try? await Task.sleep(for: .seconds(1.5))
            if !Task.isCancelled { isCopied = false }
        }
    }

    private func copy(_ text: String) {
        Clipboard.copy(text)
        isCopied = true
        copies += 1
        AccessibilityNotification.Announcement("Copied").post()
    }
}

/// Addresses side by side, wrapping onto more lines when they don't fit.
struct AddressList: View {
    let addresses: [String]

    var body: some View {
        FlowLayout(spacing: 14, lineSpacing: 3) {
            ForEach(Array(addresses.enumerated()), id: \.offset) { CopyableAddress(address: $0.element) }
        }
    }
}

struct FlowLayout: Layout {
    var spacing: CGFloat
    var lineSpacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(subviews, width: proposal.width ?? .infinity).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, frame) in zip(subviews, arrange(subviews, width: bounds.width).frames) {
            view.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: ProposedViewSize(frame.size))
        }
    }

    func explicitAlignment(of guide: VerticalAlignment, in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGFloat? {
        guard guide == .firstTextBaseline, let first = subviews.first else { return nil }
        return first.dimensions(in: ProposedViewSize(width: bounds.width, height: nil))[.firstTextBaseline]
    }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> (frames: [CGRect], size: CGSize) {
        var frames: [CGRect] = [], x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0, widest: CGFloat = 0
        for view in subviews {
            var size = view.sizeThatFits(.unspecified)
            size.width = min(size.width, width)
            if x > 0, x + size.width > width { x = 0; y += line + lineSpacing; line = 0 }
            frames.append(CGRect(origin: CGPoint(x: x, y: y), size: size))
            x += size.width + spacing
            line = max(line, size.height)
            widest = max(widest, x - spacing)
        }
        return (frames, CGSize(width: widest, height: y + line))
    }
}
