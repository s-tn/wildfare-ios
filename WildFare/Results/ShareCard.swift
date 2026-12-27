import CoreTransferable
import SwiftUI
import UniformTypeIdentifiers

/// A picture of an itinerary, ready for the share sheet.
struct ShareCardImage: Transferable {
    let png: Data
    /// The same picture, for the share sheet's preview.
    let preview: Image

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .png) { card in card.png }
            .suggestedFileName("WildFare itinerary.png")
    }
}

@MainActor
enum ShareCard {
    /// "DEN → AUS", "DEN ⇄ AUS" or "DEN → AUS via LAS".
    static func title(for kind: FlightKind) -> String {
        switch kind {
        case .oneWay(let flight): return "\(flight.origin) → \(flight.destination)"
        case .roundTrip(let pair): return "\(pair.origin) ⇄ \(pair.destination)"
        case .connection(let connection):
            return "\(connection.origin) → \(connection.destination) via \(connection.connectionAirport)"
        }
    }

    /// Draws the card. Nil if the system could not produce the picture.
    static func render(kind: FlightKind, adults: Int, foundAt: Date = .now) -> ShareCardImage? {
        let renderer = ImageRenderer(content: ShareCardView(kind: kind, adults: adults, foundAt: foundAt))
        // A fixed scale, so the picture is the same from every device.
        renderer.scale = 3
        renderer.isOpaque = true
        guard let image = renderer.uiImage, let png = image.pngData() else { return nil }
        return ShareCardImage(png: png, preview: Image(uiImage: image))
    }
}

/// The share row for the flight detail sheet. Shares the picture; until it is drawn, or if it
/// cannot be, shares the same itinerary as text.
struct ShareCardLink: View {
    let kind: FlightKind
    let adults: Int
    /// One word, for a small tile.
    var short = false

    @State private var card: ShareCardImage?

    var body: some View {
        let title = "GoWild \(ShareCard.title(for: kind))"
        Group {
            if let card {
                ShareLink(item: card, subject: Text(title), preview: SharePreview(title, image: card.preview)) {
                    label
                }
            } else {
                ShareLink(item: Booking.summary(for: kind), subject: Text(title)) {
                    label
                }
            }
        }
        .task(id: kind) {
            card = ShareCard.render(kind: kind, adults: adults)
        }
    }

    private var label: some View {
        Label(short ? "Share" : "Share itinerary", systemImage: "square.and.arrow.up")
    }
}

/// The card itself. It becomes a picture, so its colours and type sizes are fixed rather than
/// following the device's appearance or text size.
struct ShareCardView: View {
    let kind: FlightKind
    let adults: Int
    let foundAt: Date

    static let width: CGFloat = 390

    private static let green = Color(red: 0.039, green: 0.522, blue: 0.341)
    private static let ink = Color(red: 0.07, green: 0.09, blue: 0.11)
    private static let soft = Color(red: 0.36, green: 0.40, blue: 0.43)
    private static let line = Color(red: 0.87, green: 0.89, blue: 0.90)
    private static let wash = Color(red: 0.93, green: 0.97, blue: 0.95)
    private static let amber = Color(red: 0.72, green: 0.42, blue: 0.0)

    private static let foundFormat: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "MMM d, h:mm a"
        return formatter
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            VStack(alignment: .leading, spacing: 16) {
                switch kind {
                case .oneWay(let flight):
                    leg(flight, caption: nil)
                case .roundTrip(let pair):
                    leg(pair.outbound, caption: "Out")
                    note(stayText(pair), symbol: "clock")
                    leg(pair.inbound, caption: "Home")
                case .connection(let connection):
                    leg(connection.first, caption: "First flight")
                    note(
                        "\(Fmt.duration(connection.connectionMinutes) ?? "Unknown") layover in \(Airports.city(connection.connectionAirport)) · separate tickets",
                        symbol: "arrow.triangle.swap"
                    )
                    leg(connection.second, caption: "Second flight")
                }
                if kind.legs.count > 1 {
                    total
                }
            }
            .padding(20)
            footer
        }
        .frame(width: ShareCardView.width)
        .background(Color.white)
        .environment(\.colorScheme, .light)
    }

    // MARK: Pieces

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: "airplane.departure")
                .font(.system(size: 17, weight: .regular))
            Text("WildFare")
                .font(.system(size: 19, weight: .medium, design: .rounded))
            Spacer()
            Text("GoWild seats")
                .font(.system(size: 13, weight: .regular))
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(Color.white.opacity(0.18), in: Capsule())
        }
        .foregroundStyle(Color.white)
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
        .background(ShareCardView.green)
    }

    private func leg(_ flight: Itinerary, caption: String?) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text([caption, Fmt.dayLabel(flight.departureDate)].compactMap { $0 }.joined(separator: " · ").uppercased())
                .font(.system(size: 12, weight: .regular))
                .kerning(0.6)
                .foregroundStyle(ShareCardView.soft)

            HStack(alignment: .top, spacing: 8) {
                endpoint(code: flight.origin, time: flight.departureTime, dayOffset: 0, alignment: .leading)
                VStack(spacing: 5) {
                    HStack(spacing: 6) {
                        Rectangle().fill(ShareCardView.line).frame(height: 1.5)
                        Image(systemName: "airplane")
                            .font(.system(size: 14, weight: .regular))
                            .foregroundStyle(ShareCardView.green)
                        Rectangle().fill(ShareCardView.line).frame(height: 1.5)
                    }
                    .frame(height: 34)
                    Text(Fmt.duration(flight.durationMinutes) ?? "Time unknown")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(ShareCardView.ink)
                    Text(Fmt.stops(flight.stops))
                        .font(.system(size: 12))
                        .foregroundStyle(ShareCardView.soft)
                }
                .frame(maxWidth: .infinity)
                endpoint(code: flight.destination, time: flight.arrivalTime, dayOffset: flight.arrivalDayOffset, alignment: .trailing)
            }

            HStack(alignment: .firstTextBaseline) {
                Text(flight.flightNumberText)
                    .font(.system(size: 13))
                    .foregroundStyle(ShareCardView.soft)
                Spacer(minLength: 12)
                Text(fareText(flight))
                    .font(.system(size: 14, weight: .regular))
                    .foregroundStyle(flight.hasGoWild ? ShareCardView.green : ShareCardView.amber)
            }
        }
    }

    private func endpoint(code: String, time: String?, dayOffset: Int, alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: 2) {
            Text(code)
                .font(.system(size: 30, weight: .medium, design: .rounded))
                .foregroundStyle(ShareCardView.ink)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(Fmt.time(time))
                    .font(.system(size: 15, weight: .regular))
                    .foregroundStyle(ShareCardView.ink)
                if dayOffset > 0 {
                    Text("+\(dayOffset)")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(ShareCardView.amber)
                }
            }
            Text(Airports.city(code))
                .font(.system(size: 12))
                .foregroundStyle(ShareCardView.soft)
                .lineLimit(2)
                .multilineTextAlignment(alignment == .leading ? .leading : .trailing)
        }
        .frame(width: 104, alignment: alignment == .leading ? .leading : .trailing)
    }

    private func note(_ text: String, symbol: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .regular))
            Text(text)
                .font(.system(size: 13, weight: .medium))
        }
        .foregroundStyle(ShareCardView.ink)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(ShareCardView.wash, in: RoundedRectangle(cornerRadius: Theme.smallRadius))
    }

    private var total: some View {
        let legs = kind.legs
        let prices = legs.filter(\.hasGoWild).compactMap(\.priceCents)
        let complete = prices.count == legs.count
        return HStack(alignment: .firstTextBaseline) {
            Text("GoWild total")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(ShareCardView.soft)
            Spacer()
            Text(complete ? (Fmt.price(prices.reduce(0, +)) ?? "Not available") : "Not available")
                .font(.system(size: 20, weight: .medium, design: .rounded))
                .foregroundStyle(ShareCardView.ink)
        }
        .padding(.top, 12)
        .overlay(alignment: .top) {
            Rectangle().fill(ShareCardView.line).frame(height: 1)
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(foundLine)
                .font(.system(size: 12, weight: .regular))
                .foregroundStyle(ShareCardView.ink)
            Text("Frontier sets the final price.")
                .font(.system(size: 11))
                .foregroundStyle(ShareCardView.soft)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(ShareCardView.wash)
    }

    // MARK: Wording

    private var foundLine: String {
        var parts = ["Found with WildFare", ShareCardView.foundFormat.string(from: foundAt)]
        if adults > 1 { parts.append("\(adults) travelers") }
        return parts.joined(separator: " · ")
    }

    private func fareText(_ flight: Itinerary) -> String {
        guard flight.hasGoWild, let price = Fmt.price(flight.priceCents) else { return "No GoWild seats when found" }
        switch flight.seats {
        case .some(1): return "GoWild \(price) · 1 seat"
        case .some(let seats): return "GoWild \(price) · \(seats) seats"
        case .none: return "GoWild \(price)"
        }
    }

    private func stayText(_ pair: RoundTrip) -> String {
        guard let stay = Fmt.duration(pair.stayMinutes) else { return "Time in \(Airports.city(pair.destination)) unknown" }
        return "\(stay) in \(Airports.city(pair.destination))"
    }
}
