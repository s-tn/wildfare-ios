import ImageIO
import Observation
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// A photo and a line from one trip. It keeps the place and the day itself, so it outlives the trip it came from.
struct JournalEntry: Codable, Identifiable, Hashable {
    /// The trip's own id: a booked trip's, or a Pass value trip's when that is all there is.
    let id: UUID
    let place: String
    /// The day they set off, "yyyy-MM-dd".
    let day: String
    var line = ""
    /// A file in the journal's folder.
    var photo: String?
    /// What its trip added to Pass value, to know them by once the trip is removed.
    var passTripIds: [UUID]?

    var year: Int { Int(day.prefix(4)) ?? 0 }
    var date: Date? { Fmt.apiDay.date(from: day) }
}

/// A trip that was taken, and what was kept from it.
struct JournalTrip: Identifiable, Hashable {
    let id: UUID
    let place: String
    let day: String
    let entry: JournalEntry?
    var passTripIds: [UUID] = []

    var year: Int { Int(day.prefix(4)) ?? 0 }
    /// What was kept, or an empty one to fill in.
    var draft: JournalEntry {
        var draft = entry ?? JournalEntry(id: id, place: place, day: day)
        if !passTripIds.isEmpty { draft.passTripIds = passTripIds }
        return draft
    }

    /// Every trip that has begun, latest first: booked ones, those only in Pass value, and entries whose trip was removed.
    static func all(booked: [BookedTrip], pass: [PassTrip], entries: [JournalEntry], home: String, now: Date = .now) -> [JournalTrip] {
        let kept = Dictionary(entries.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var trips: [JournalTrip] = []
        var counted = Set<UUID>()
        for trip in booked {
            counted.formUnion(trip.passTripIds)
            guard let lands = trip.landsThere, lands <= now, let day = trip.out.first?.day else { continue }
            // Kept from Pass value first, and booked since under the same flights.
            let entry = kept[trip.id] ?? trip.passTripIds.lazy.compactMap { kept[$0] }.first
            trips.append(JournalTrip(id: entry?.id ?? trip.id, place: trip.destination, day: Fmt.apiDay.string(from: day), entry: entry, passTripIds: trip.passTripIds))
        }
        var shown = Set(trips.map(\.id))
        for trip in pass where !counted.contains(trip.id) && trip.travelDay <= now && !trip.destination.isEmpty {
            // A flight back on its own is not a place they went.
            guard trip.destination != home || kept[trip.id] != nil else { continue }
            let entry = kept[trip.id] ?? entries.first { $0.passTripIds?.contains(trip.id) == true }
            guard shown.insert(entry?.id ?? trip.id).inserted else { continue }
            trips.append(JournalTrip(id: entry?.id ?? trip.id, place: trip.destination, day: trip.dayText, entry: entry))
        }
        trips += entries.filter { !shown.contains($0.id) }.map { JournalTrip(id: $0.id, place: $0.place, day: $0.day, entry: $0) }
        return trips.sorted { ($0.day, $0.id.uuidString) > ($1.day, $1.id.uuidString) }
    }
}

/// Photos and lines, kept on this device and nowhere else until they are shared.
@MainActor
@Observable
final class JournalStore {
    static let shared = JournalStore()

    private(set) var entries: [JournalEntry] = []
    @ObservationIgnored private let folder: URL
    /// The list could not be read, so it is not written over.
    @ObservationIgnored private var unreadable = false
    @ObservationIgnored private let pictures = NSCache<NSString, UIImage>()

    private var list: URL { folder.appending(path: "entries.json") }

    init(folder: URL = URL.applicationSupportDirectory.appending(path: "Journal", directoryHint: .isDirectory)) {
        self.folder = folder
        guard FileManager.default.fileExists(atPath: list.path) else { return }
        do {
            entries = try JSONDecoder().decode([JournalEntry].self, from: Data(contentsOf: list))
        } catch {
            unreadable = true
        }
    }

    func entry(_ id: UUID) -> JournalEntry? { entries.first { $0.id == id } }

    /// `photo` is a new picture. Without one the entry keeps the file it names, if any.
    func save(_ entry: JournalEntry, photo: Data? = nil) throws {
        guard !unreadable else { throw CocoaError(.fileReadCorruptFile) }
        var next = entry
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var added: URL?
        if let photo {
            let name = "\(UUID().uuidString).jpg"
            let file = folder.appending(path: name)
            try photo.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            added = file
            next.photo = name
        }
        do {
            try write(entries.filter { $0.id != entry.id } + (next.line.isEmpty && next.photo == nil ? [] : [next]), replacing: entry.id)
        } catch {
            // Nothing names it.
            if let added { try? FileManager.default.removeItem(at: added) }
            throw error
        }
    }

    func remove(_ id: UUID) throws {
        guard !unreadable else { throw CocoaError(.fileReadCorruptFile) }
        try write(entries.filter { $0.id != id }, replacing: id)
    }

    /// The old picture goes only once the list no longer names it.
    private func write(_ next: [JournalEntry], replacing id: UUID) throws {
        let old = entry(id)?.photo
        try JSONEncoder().encode(next).write(to: list, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        entries = next
        if let old, !next.contains(where: { $0.photo == old }) {
            pictures.removeObject(forKey: old as NSString)
            try? FileManager.default.removeItem(at: folder.appending(path: old))
        }
    }

    func picture(_ name: String) async -> UIImage? {
        if let kept = pictures.object(forKey: name as NSString) { return kept }
        let file = folder.appending(path: name)
        let image = await Task.detached { UIImage(contentsOfFile: file.path)?.preparingForDisplay() }.value
        if let image { pictures.setObject(image, forKey: name as NSString) }
        return image
    }

    /// A picture small enough to keep, the right way up, without where or when it was taken.
    nonisolated static func shrink(_ data: Data, longest: Int = 1600) -> Data? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: longest,
        ]
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: image).jpegData(compressionQuality: 0.82)
    }
}

// MARK: - On a trip's page

/// What was kept from a trip, or the way to keep something, from landing there on.
struct JournalSection: View {
    let trip: BookedTrip
    @State private var journal = JournalStore.shared
    @State private var editing: JournalEntry?

    var body: some View {
        if let kept = JournalTrip.all(booked: [trip], pass: [], entries: journal.entries, home: "").first(where: { item in item.id == trip.id || trip.passTripIds.contains(item.id) }) {
            Section {
                Button { editing = kept.draft } label: {
                    if let entry = kept.entry {
                        JournalCard(entry: entry)
                    } else {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Keep something from \(Airports.city(kept.place))").font(.serif(.title2)).foregroundStyle(Theme.ink)
                            Text("A photo and a line, for your map").aside(.subheadline)
                        }
                        .padding(.vertical, 4)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                }
                .buttonStyle(.press)
            }
            .sheet(item: $editing) { JournalEditor(entry: $0) }
        }
    }
}

/// The picture with its line under it.
private struct JournalCard: View {
    let entry: JournalEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let photo = entry.photo { JournalPhoto(name: photo).frame(height: 210).clipShape(RoundedRectangle(cornerRadius: Theme.smallRadius)) }
            if !entry.line.isEmpty {
                Text(verbatim: entry.line).font(.serif(.body)).italic().foregroundStyle(Theme.ink).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }
}

/// Fills the space it is given.
struct JournalPhoto: View {
    let name: String
    @State private var image: UIImage?

    var body: some View {
        Color.clear
            .overlay {
                if let image { Image(uiImage: image).resizable().scaledToFill().transition(.opacity) } else { Theme.ink.opacity(0.06) }
            }
            .clipped()
            .task(id: name) {
                let loaded = await JournalStore.shared.picture(name)
                withAnimation(Motion.quick) { image = loaded }
            }
            .accessibilityElement()
            .accessibilityLabel("Trip photo")
            .accessibilityAddTraits(.isImage)
    }
}

// MARK: - Writing

struct JournalEditor: View {
    @State private var entry: JournalEntry
    private let isNew: Bool

    @Environment(\.dismiss) private var dismiss
    @State private var choice: PhotosPickerItem?
    @State private var photo: Data?
    @State private var preview: UIImage?
    @State private var loading = false
    @State private var failure: String?

    private static let longest = 280

    init(entry: JournalEntry) {
        _entry = State(initialValue: entry)
        isNew = JournalStore.shared.entry(entry.id) == nil
    }

    private var hasPhoto: Bool { photo != nil || entry.photo != nil }
    private var isEmpty: Bool { !hasPhoto && entry.line.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        NavigationStack {
            SkyForm {
                Section {
                    if let preview {
                        Color.clear.frame(height: 240).overlay { Image(uiImage: preview).resizable().scaledToFill() }.clipped()
                            .listRowInsets(EdgeInsets())
                            .accessibilityElement()
                            .accessibilityLabel("The photo you chose")
                            .accessibilityAddTraits(.isImage)
                    } else if let name = entry.photo {
                        JournalPhoto(name: name).frame(height: 240).listRowInsets(EdgeInsets())
                    }
                    PhotosPicker(selection: $choice, matching: .images) {
                        Label(loading ? "Getting the photo…" : hasPhoto ? "Change the photo" : "Choose a photo", systemImage: "photo")
                    }
                    .disabled(loading)
                    if hasPhoto, !loading {
                        Button(role: .destructive) {
                            choice = nil
                            photo = nil
                            preview = nil
                            entry.photo = nil
                        } label: { Label("Take the photo off", systemImage: "xmark") }
                    }
                }
                Section {
                    TextField("A line to remember it by", text: $entry.line, axis: .vertical)
                        .font(.serif(.body))
                        .lineLimit(2...6)
                        .onChange(of: entry.line) { _, line in
                            if line.count > Self.longest { entry.line = String(line.prefix(Self.longest)) }
                        }
                } footer: {
                    Text("Kept on this phone.")
                }
                if let failure {
                    Section { Label(failure, systemImage: "exclamationmark.triangle").foregroundStyle(Theme.warning) }
                }
                Section {
                    Button("Save") { save() }
                        .buttonStyle(PrimaryButtonStyle())
                        .disabled(loading || (isNew && isEmpty))
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8))
                }
            }
            .themedList()
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(Airports.city(entry.place))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .task(id: choice) { await load() }
    }

    private func load() async {
        guard let choice else { return }
        loading = true
        failure = nil
        let data = try? await choice.loadTransferable(type: Data.self)
        let small = await Task.detached { data.flatMap { JournalStore.shrink($0) } }.value
        // Another was chosen meanwhile, and that one is loading now.
        guard !Task.isCancelled, choice == self.choice else { return }
        loading = false
        guard let small, let image = UIImage(data: small) else {
            failure = "That photo couldn't be opened. Try another one."
            return
        }
        photo = small
        preview = image
    }

    private func save() {
        entry.line = entry.line.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            try JournalStore.shared.save(entry, photo: photo)
            dismiss()
        } catch {
            failure = "Couldn't save it. \(error.localizedDescription)"
        }
    }
}

// MARK: - Under the map

/// Every trip taken, a year at a time: the ones with something kept as pictures, the rest as a line.
struct JournalList: View {
    let trips: [JournalTrip]
    @State private var editing: JournalEntry?

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 22) {
            ForEach(trips) { trip in
                Button { editing = trip.draft } label: { row(trip) }.buttonStyle(.press)
            }
        }
        .sheet(item: $editing) { JournalEditor(entry: $0) }
    }

    private func row(_ trip: JournalTrip) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let photo = trip.entry?.photo { JournalPhoto(name: photo).frame(height: 200).clipShape(RoundedRectangle(cornerRadius: Theme.smallRadius)) }
            HStack(alignment: .firstTextBaseline) {
                Text(Airports.city(trip.place)).font(.serif(.title2)).foregroundStyle(Theme.ink)
                Spacer(minLength: 8)
                Text(Fmt.apiDay.date(from: trip.day)?.formatted(.dateTime.month(.abbreviated).day()) ?? "").aside(.subheadline)
                if trip.entry == nil { Image(systemName: "plus").font(.footnote).foregroundStyle(Theme.ember).accessibilityHidden(true) }
            }
            if let line = trip.entry?.line, !line.isEmpty {
                Text(verbatim: line).font(.serif(.body)).italic().foregroundStyle(Theme.ink).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityHint(trip.entry == nil ? "Adds a photo and a line" : "Changes what you kept")
    }
}

/// The year, or all of it, as a picture to send. Photos are on it only when asked for.
struct RecapView: View {
    let journey: PassJourney
    let entries: [JournalEntry]

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @State private var withPhotos = false
    @State private var picture: PassMapPicture?
    @State private var failed = false

    private var photos: [String] { Array(entries.compactMap(\.photo).prefix(3)) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    if let picture {
                        picture.preview.resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: Theme.smallRadius))
                            .shadow(color: .black.opacity(0.12), radius: 14, y: 6)
                            .accessibilityLabel(journey.headline)
                        if !photos.isEmpty { Toggle("With photos", isOn: $withPhotos).foregroundStyle(Theme.ink) }
                        ShareLink(item: picture, preview: SharePreview(journey.headline, image: picture.preview)) { Text("Share") }
                            .buttonStyle(PrimaryButtonStyle())
                    } else if failed {
                        Text("The picture couldn't be made.").foregroundStyle(Theme.warning)
                    } else {
                        SkyLoader().padding(.top, 120)
                    }
                }
                .padding(24)
            }
            .skyBackground()
            .navigationTitle(journey.year.map { "Your \(String($0))" } ?? "So far")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.tint(Theme.accent) } }
        }
        .task(id: "\(withPhotos) \(scheme == .dark)") {
            var images: [UIImage] = []
            if withPhotos {
                for name in photos { if let image = await JournalStore.shared.picture(name) { images.append(image) } }
            }
            guard !Task.isCancelled else { return }
            picture = PassMapPicture.draw(journey, photos: images, dark: scheme == .dark)
            failed = picture == nil
        }
    }
}
