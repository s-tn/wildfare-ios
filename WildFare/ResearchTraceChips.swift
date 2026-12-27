import SwiftUI

/// Lays its children out left to right and wraps to a new line when the row is full.
struct ResearchTraceFlow: Layout {
    var spacing: CGFloat = 6
    var lineSpacing: CGFloat = 6

    private struct Arrangement {
        var frames: [CGRect] = []
        var size = CGSize.zero
    }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> Arrangement {
        var arrangement = Arrangement()
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        for subview in subviews {
            var size = subview.sizeThatFits(.unspecified)
            if size.width > width {
                // A chip wider than the whole row is squeezed to fit it.
                size = subview.sizeThatFits(ProposedViewSize(width: width, height: nil))
            }
            if x > 0, x + size.width > width {
                x = 0
                y += rowHeight + lineSpacing
                rowHeight = 0
            }
            arrangement.frames.append(CGRect(origin: CGPoint(x: x, y: y), size: size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
            arrangement.size.width = max(arrangement.size.width, x - spacing)
        }
        arrangement.size.height = y + rowHeight
        return arrangement
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(subviews, width: proposal.width ?? .infinity).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let arrangement = arrange(subviews, width: bounds.width)
        for (subview, frame) in zip(subviews, arrangement.frames) {
            subview.place(
                at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                anchor: .topLeading,
                proposal: ProposedViewSize(frame.size)
            )
        }
    }
}

/// One page as a pill: the site's icon and the page title, cut short. Tapping it opens the
/// page in the browser. The title is shown as plain text; nothing in it is acted on.
struct ResearchTraceChip: View {
    let page: ResearchTrace.Page

    @Environment(\.openURL) private var openURL

    var body: some View {
        Button {
            // Only http and https addresses are ever kept on a page.
            if let url = page.url { openURL(url) }
        } label: {
            HStack(spacing: 5) {
                SiteIconView(domain: page.domain, available: page.hasIcon)
                Text(verbatim: page.chipTitle)
                    .font(.caption)
                    .lineLimit(1)
                    .foregroundStyle(page.title == nil ? .secondary : .primary)
                trailingMark
            }
            .padding(.leading, 6)
            .padding(.trailing, 9)
            .padding(.vertical, 5)
            .background(Color.secondary.opacity(0.14), in: Capsule())
            .overlay {
                if page.state == .read {
                    Capsule().strokeBorder(Color.secondary.opacity(0.35), lineWidth: 0.5)
                }
            }
            .opacity(page.state == .failed ? 0.45 : 1)
            .contentShape(Capsule())
        }
        .buttonStyle(.press)
        .disabled(page.url == nil)
        .accessibilityLabel(accessibilityText)
        .accessibilityHint(page.url == nil ? "" : "Opens the page in your browser")
    }

    @ViewBuilder
    private var trailingMark: some View {
        switch page.state {
        case .reading:
            SkyLoader()
                .controlSize(.mini)
        case .read:
            Image(systemName: "checkmark")
                .font(.caption2.weight(.regular))
                .foregroundStyle(.secondary)
        case .failed:
            Image(systemName: "slash.circle")
                .font(.caption2)
                .foregroundStyle(Theme.warning)
        case .listed:
            EmptyView()
        }
    }

    private var accessibilityText: String {
        var parts = [page.title ?? "Untitled page"]
        if let domain = page.domain { parts.append(domain) }
        switch page.state {
        case .reading: parts.append("being read")
        case .read: parts.append("read")
        case .failed: parts.append("could not be read\(page.reason.map { ": \($0)" } ?? "")")
        case .listed: break
        }
        return parts.joined(separator: ", ")
    }
}
