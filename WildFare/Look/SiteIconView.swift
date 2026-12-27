import SwiftUI
import UIKit

/// Site icons the app has already loaded, kept for as long as the app is open.
///
/// Icons come only from this app's own server, with its access token. The app never contacts
/// the site itself to draw a chip.
@MainActor
final class SiteIconCache {
    static let shared = SiteIconCache()

    private var images: [String: UIImage] = [:]
    private var missing: Set<String> = []
    private var loading: [String: Task<UIImage?, Never>] = [:]
    private static let limit = 300

    private func key(_ domain: String) -> String { "\(AppConfig.baseURL.absoluteString)|\(domain)" }

    func cached(_ domain: String) -> UIImage? { images[key(domain)] }

    func image(for domain: String) async -> UIImage? {
        let key = key(domain)
        if let image = images[key] { return image }
        if missing.contains(key) { return nil }
        if let task = loading[key] { return await task.value }

        let client = APIClient(baseURL: AppConfig.baseURL)
        let task = Task<UIImage?, Never> {
            guard let data = await client.siteIcon(domain: domain) else { return nil }
            return UIImage(data: data)
        }
        loading[key] = task
        let image = await task.value
        loading[key] = nil
        if let image {
            if images.count >= SiteIconCache.limit { images.removeAll() }
            images[key] = image
        } else {
            missing.insert(key)
        }
        return image
    }
}

/// A site's own icon, small and unaltered, as a label for a source. Falls back to a globe when
/// the server has no icon for the site or it cannot be loaded.
struct SiteIconView: View {
    let domain: String?
    /// The server said it holds an icon for this site.
    let available: Bool
    var size: CGFloat = 16

    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: size * 0.25, style: .continuous))
            } else {
                Image(systemName: "globe")
                    .resizable()
                    .scaledToFit()
                    .foregroundStyle(.secondary)
                    .padding(size * 0.06)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
        .task(id: "\(domain ?? "")|\(available)") {
            guard available, let domain else {
                image = nil
                return
            }
            if let ready = SiteIconCache.shared.cached(domain) {
                image = ready
                return
            }
            image = await SiteIconCache.shared.image(for: domain)
        }
    }
}
