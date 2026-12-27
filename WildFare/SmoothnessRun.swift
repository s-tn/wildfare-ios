#if SMOOTHNESS
import UIKit

/// Scrolls every tab by itself and prints how evenly frames arrived. Only in a build made with
/// the SMOOTHNESS flag, for measuring on a real phone (see tools/smoothness.sh).
@MainActor
final class SmoothnessRun: NSObject {
    static let shared = SmoothnessRun()

    private var link: CADisplayLink?
    private var last: (stamp: CFTimeInterval, target: CFTimeInterval)?
    private var started: CFTimeInterval = 0
    private var late = 0.0, worst = 0.0, frames = 0
    private weak var scroller: UIScrollView?
    private var top: CGFloat = 0, reach: CGFloat = 0

    func start() {
        Task {
            try? await Task.sleep(for: .seconds(6))
            let tabs: [(String, AppTab)] = [
                ("explore", .explore), ("reports", .reports), ("saved", .saved), ("settings", .settings), ("explore again", .explore),
            ]
            for (name, tab) in tabs {
                await measure("open \(name)", seconds: 1.5, scrolls: false) { AppNavigator.shared.tab = tab }
                await measure("scroll \(name)", seconds: 5, scrolls: true) {}
            }
            print("SMOOTH done")
            exit(0)
        }
    }

    private func measure(_ name: String, seconds: Double, scrolls: Bool, begin: () -> Void) async {
        late = 0; worst = 0; frames = 0; last = nil
        scroller = scrolls ? visibleScroller() : nil
        if let scroller {
            top = -scroller.adjustedContentInset.top
            reach = max(0, min(900, scroller.contentSize.height + scroller.adjustedContentInset.bottom - scroller.bounds.height - top))
        }
        started = CACurrentMediaTime()
        let link = CADisplayLink(target: self, selector: #selector(tick))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        begin()
        try? await Task.sleep(for: .seconds(seconds))
        link.invalidate()
        let spent = CACurrentMediaTime() - started
        print(String(
            format: "SMOOTH %@: %.0f fps, %.1f ms late per second, worst frame %.0f ms, scrolled %.0f pt",
            name, Double(frames) / spent, late / spent * 1000, worst * 1000, scrolls ? reach : 0
        ))
    }

    @objc private func tick(_ link: CADisplayLink) {
        frames += 1
        if let last {
            let gap = link.timestamp - last.stamp
            worst = max(worst, gap)
            late += max(0, gap - (last.target - last.stamp) - 0.001)
        }
        last = (link.timestamp, link.targetTimestamp)
        if let scroller, reach > 0 {
            let along = (1 - cos((link.targetTimestamp - started) * 2.5)) / 2
            scroller.contentOffset.y = top + reach * along
        }
    }

    private func visibleScroller() -> UIScrollView? {
        let window = UIApplication.shared.connectedScenes
            .compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
        guard let window else { return nil }
        var found: [UIScrollView] = []
        func walk(_ view: UIView) {
            guard !view.isHidden, view.alpha > 0.01 else { return }
            if let scroll = view as? UIScrollView, scroll.bounds.height > 400, scroll.window != nil { found.append(scroll) }
            view.subviews.forEach(walk)
        }
        walk(window)
        return found.max { $0.contentSize.height < $1.contentSize.height }
    }
}
#endif
