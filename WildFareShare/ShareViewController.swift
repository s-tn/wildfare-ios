import PDFKit
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// WildFare in the share sheet: takes the text of a booking confirmation, or a PDF of one, and
/// leaves it for the app. Nothing is sent anywhere.
@objc(ShareViewController)
final class ShareViewController: UIViewController {
    private let state = ShareState()

    override func viewDidLoad() {
        super.viewDidLoad()
        let host = UIHostingController(rootView: ShareCard(state: state) { [weak self] in
            self?.extensionContext?.completeRequest(returningItems: nil)
        })
        addChild(host)
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(host.view)
        host.didMove(toParent: self)
        Task { @MainActor in
            let text = await sharedText()
            state.step = SharedBooking.leave(text) ? .left : .nothing
        }
    }

    private func sharedText() async -> String {
        let items = (extensionContext?.inputItems ?? []).compactMap { $0 as? NSExtensionItem }
        var texts: [String] = []
        for provider in items.flatMap({ $0.attachments ?? [] }) {
            if provider.hasItemConformingToTypeIdentifier(UTType.pdf.identifier) {
                if let data = await data(of: .pdf, from: provider), let text = PDFDocument(data: data)?.string { texts.append(text) }
            } else if provider.canLoadObject(ofClass: NSString.self), !provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
                if let text = await string(from: provider) { texts.append(text) }
            }
        }
        // Some apps hand over the selected text beside the attachments.
        if texts.isEmpty { texts = items.compactMap { $0.attributedContentText?.string } }
        return texts.joined(separator: "\n")
    }

    private func data(of type: UTType, from provider: NSItemProvider) async -> Data? {
        await withCheckedContinuation { done in
            _ = provider.loadDataRepresentation(for: type) { data, _ in done.resume(returning: data) }
        }
    }

    private func string(from provider: NSItemProvider) async -> String? {
        await withCheckedContinuation { done in
            _ = provider.loadObject(ofClass: NSString.self) { text, _ in done.resume(returning: (text as? NSString) as String?) }
        }
    }
}

@MainActor
@Observable
final class ShareState {
    enum Step { case reading, left, nothing }
    var step = Step.reading
}

private struct ShareCard: View {
    let state: ShareState
    let done: () -> Void

    @Environment(\.colorScheme) private var scheme

    private var ink: Color { scheme == .dark ? Color(red: 0.93, green: 0.95, blue: 1) : Color(red: 0.04, green: 0.12, blue: 0.27) }
    private var sky: [Color] {
        scheme == .dark
            ? [Color(red: 0.04, green: 0.08, blue: 0.25), Color(red: 0.11, green: 0.17, blue: 0.37)]
            : [Color(red: 0.81, green: 0.90, blue: 1), Color(red: 0.92, green: 0.96, blue: 1)]
    }

    var body: some View {
        VStack(spacing: 12) {
            Spacer()
            switch state.step {
            case .reading:
                ProgressView()
            case .left:
                words("Ready in WildFare", "Open WildFare to check the flights and save the trip.")
            case .nothing:
                words("No text to read", "Select the whole email first, then share the selection.")
            }
            Spacer()
            Button(action: done) {
                Text(state.step == .reading ? "Cancel" : "Done")
                    .foregroundStyle(ink)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .overlay(Capsule().strokeBorder(ink.opacity(0.35)))
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(24)
        .background(LinearGradient(colors: sky, startPoint: .top, endPoint: .bottom).ignoresSafeArea())
    }

    private func words(_ title: String, _ detail: String) -> some View {
        VStack(spacing: 8) {
            Text(title).font(.system(.largeTitle, design: .serif)).foregroundStyle(ink)
            Text(detail).font(.system(.body, design: .serif)).italic().foregroundStyle(ink.opacity(0.74))
        }
        .multilineTextAlignment(.center)
    }
}
