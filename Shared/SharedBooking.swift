import Foundation

/// A confirmation shared from another app, kept in the App Group until WildFare is opened.
/// It can hold names and a confirmation code, so it is deleted as soon as it has been read.
enum SharedBooking {
    private static let keptFor: TimeInterval = 2 * 86_400
    private static let longest = 200_000

    private static var file: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: SharedStore.appGroup)?
            .appendingPathComponent("shared-booking.txt")
    }

    static func leave(_ text: String) -> Bool {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, let file else { return false }
        do {
            try Data(text.prefix(longest).utf8).write(to: file, options: [.atomic, .completeFileProtection])
            return true
        } catch {
            return false
        }
    }

    static func take(at now: Date = .now) -> String? {
        guard let file, let data = try? Data(contentsOf: file) else { return nil }
        let left = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        try? FileManager.default.removeItem(at: file)
        guard now.timeIntervalSince(left ?? now) < keptFor else { return nil }
        return String(decoding: data, as: UTF8.self)
    }
}
