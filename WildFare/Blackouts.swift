import SwiftUI

/// GoWild calendar rules that the flight search itself does not report: blackout dates, peak
/// days, and when a day's seats should open. The date lists are kept by hand; see the notes on
/// each one for where they came from and when.
enum Blackouts {
    // MARK: Hand-kept lists

    /// Days on which a GoWild pass cannot be used at all, as "yyyy-MM-dd".
    ///
    /// Empty on purpose.
    /// Source: https://www.flyfrontier.com/deals/gowild-pass/ and
    /// https://faq.flyfrontier.com/help/are-there-blackout-dates-for-the-2027-annual-pass
    /// Retrieved: 2026-12-06.
    /// On that date Frontier's pages said the 2027 GoWild Annual Pass has no blackout dates, and
    /// listed no blackout dates for any other pass (the 2026-27 Annual Pass, Fall & Winter,
    /// Monthly). What they do publish is the peak-day list below. If your own pass has blackout
    /// dates, add them here from your pass's terms, for example
    /// `days(2027, 1, 1...3) + days(2027, 1, 14...15)`; everything that marks a blackout day
    /// (the date grid, `GoWildDayHint`) reads this set.
    static let blackoutDays: Set<String> = []

    /// Days Frontier lists as peak days, as "yyyy-MM-dd".
    ///
    /// Source: https://www.flyfrontier.com/deals/gowild-pass/ ("What are the peak-day dates?")
    /// Retrieved: 2026-12-06. The list ran from November 2026 to the end of 2028.
    /// The page says that "Peak days are not blackout dates.": GoWild fares can still be
    /// searched and booked on them, but a peak-day charge may apply. It states this for the 2027
    /// Annual Pass and does not say how other passes are treated on these days.
    static let peakDays: Set<String> = Set(peakDayTable.joined())

    private static let peakDayTable: [[String]] = [
        // 2026
        days(2026, 11, 24...25, 28...30),
        days(2026, 12, 19...31),
        // 2027
        days(2027, 1, 1...3, 14...15, 18...18),
        days(2027, 2, 11...12, 15...15),
        days(2027, 3, 12...14, 19...21, 26...29),
        days(2027, 4, 2...4),
        days(2027, 5, 27...28, 31...31),
        days(2027, 7, 1...5),
        days(2027, 9, 2...3, 6...6),
        days(2027, 10, 7...8, 11...11),
        days(2027, 11, 23...24, 27...29),
        days(2027, 12, 18...24, 26...31),
        // 2028
        days(2028, 1, 1...3, 13...14, 17...17),
        days(2028, 2, 17...18, 21...21),
        days(2028, 3, 10...12, 17...19, 24...26, 31...31),
        days(2028, 4, 1...2, 14...17),
        days(2028, 5, 25...26, 29...29),
        days(2028, 6, 29...30),
        days(2028, 7, 1...5, 8...9),
        days(2028, 8, 31...31),
        days(2028, 9, 1...1, 4...4),
        days(2028, 10, 5...6, 9...9),
        days(2028, 11, 21...22, 25...27),
        days(2028, 12, 20...24, 26...31),
    ]

    /// The last day the lists above were published for. Past it, an unmarked day is unknown
    /// rather than clear.
    static let listedThrough = "2028-12-31"

    /// Standard GoWild booking opens this many days before departure. Frontier's page (same
    /// source and date as above) gives the day before departure for domestic flights and 10 days
    /// before for international ones; earlier booking is sometimes offered for a charge.
    static let domesticLeadDays = 1
    static let internationalLeadDays = 10

    private static func days(_ year: Int, _ month: Int, _ ranges: ClosedRange<Int>...) -> [String] {
        ranges.flatMap { range in range.map { String(format: "%04d-%02d-%02d", year, month, $0) } }
    }

    // MARK: Lookups

    /// What, if anything, sets a day apart on the GoWild calendar.
    enum Mark: Hashable {
        case blackout
        case peak

        var symbol: String {
            switch self {
            case .blackout: return "nosign"
            case .peak: return "dollarsign.circle.fill"
            }
        }

        var tint: Color {
            switch self {
            case .blackout: return Theme.warning
            case .peak: return Theme.ember
            }
        }

        /// A couple of words, for a cell or a chip.
        var shortLabel: String {
            switch self {
            case .blackout: return "Blackout"
            case .peak: return "Peak day"
            }
        }

        /// One sentence, for a row under a date picker.
        var sentence: String {
            switch self {
            case .blackout: return "No GoWild on this day"
            case .peak: return "Peak day, may cost extra"
            }
        }
    }

    /// The device-calendar day as the lists write it.
    static func key(_ date: Date) -> String { Fmt.apiDay.string(from: date) }

    static func mark(day: String) -> Mark? {
        if blackoutDays.contains(day) { return .blackout }
        if peakDays.contains(day) { return .peak }
        return nil
    }

    static func mark(for date: Date) -> Mark? { mark(day: key(date)) }
    static func isBlackout(_ date: Date) -> Bool { blackoutDays.contains(key(date)) }
    static func isPeak(_ date: Date) -> Bool { peakDays.contains(key(date)) }

    // MARK: Booking window

    /// Which booking window a route falls under.
    enum Market: Hashable {
        case domestic
        case international
        /// Anywhere, a mix of both, or an airport this app has no entry for.
        case either
    }

    /// True for an airport in a U.S. state, D.C. or a U.S. territory, false for one abroad, nil
    /// when the code is Anywhere or not in the bundled list. Puerto Rico and the U.S. Virgin
    /// Islands are counted as domestic: travel press reports that Frontier books them on the
    /// domestic window, but Frontier's own page does not spell it out.
    static func isDomestic(_ code: String) -> Bool? {
        guard let region = Airports.airport(code)?.region else { return nil }
        return region.count == 2 || region == "USVI"
    }

    static func market(origins: [String], destinations: [String]) -> Market {
        let sides: [[Bool?]] = [origins.map(isDomestic), destinations.map(isDomestic)]
        func all(_ side: [Bool?], _ wanted: Bool) -> Bool {
            !side.isEmpty && side.allSatisfy { $0 == wanted }
        }
        // Every flight touches an airport abroad when one whole side is abroad.
        if sides.contains(where: { all($0, false) }) { return .international }
        if sides.allSatisfy({ all($0, true) }) { return .domestic }
        return .either
    }

    /// What is known about one travel day on one route.
    struct DayInfo: Hashable {
        let mark: Mark?
        let market: Market
        /// The first device-calendar day on which standard booking is open for a domestic flight.
        let domesticOpens: Date
        /// The same for an international flight.
        let internationalOpens: Date
        /// Standard booking has started for every flight this route could mean.
        let isOpen: Bool
        /// One sentence saying when seats for the day should open, or that they have.
        let windowText: String
    }

    /// When GoWild seats for `day` should open on a route, and whether the day is marked.
    /// Airports are given as the search form holds them: one or more codes, or Anywhere.
    static func info(for day: Date, origins: [String], destinations: [String], now: Date = .now) -> DayInfo {
        let calendar = Calendar.current
        let travel = calendar.startOfDay(for: day)
        let today = calendar.startOfDay(for: now)
        func opens(_ lead: Int) -> Date { calendar.date(byAdding: .day, value: -lead, to: travel) ?? travel }
        func label(_ date: Date) -> String { Fmt.deviceDayLabel.string(from: date) }

        let domestic = opens(domesticLeadDays)
        let international = opens(internationalLeadDays)
        let route = market(origins: origins, destinations: destinations)

        let isOpen: Bool
        let text: String
        switch route {
        case .domestic:
            isOpen = today >= domestic
            text = isOpen
                ? "GoWild booking is open."
                : "Seats should open \(label(domestic))."
        case .international:
            isOpen = today >= international
            text = isOpen
                ? "GoWild booking is open."
                : "Seats should open about \(label(international))."
        case .either:
            isOpen = today >= domestic
            if isOpen {
                text = "GoWild booking is open."
            } else if today >= international {
                text = "Open abroad. US flights should open \(label(domestic))."
            } else {
                text = "Seats should open \(label(domestic)), or about \(label(international)) abroad."
            }
        }
        return DayInfo(
            mark: mark(for: travel),
            market: route,
            domesticOpens: domestic,
            internationalOpens: international,
            isOpen: isOpen,
            windowText: text
        )
    }
}

/// A line or two for under a date picker: whether the day is a blackout or peak day, and when
/// its GoWild seats should open.
///
///     DatePicker("Depart", selection: $query.departure, in: today..., displayedComponents: .date)
///     GoWildDayHint(date: query.departure, origins: query.origins, destinations: query.destinations)
struct GoWildDayHint: View {
    let date: Date
    let origins: [String]
    let destinations: [String]

    var body: some View {
        let info = Blackouts.info(for: date, origins: origins, destinations: destinations)
        if info.mark != nil || !info.isOpen {
        VStack(alignment: .leading, spacing: 4) {
            if let mark = info.mark {
                Label(mark.sentence, systemImage: mark.symbol)
                    .foregroundStyle(mark.tint)
            }
            if !info.isOpen {
                Label(info.windowText, systemImage: "clock").foregroundStyle(Theme.muted)
            }
        }
        .font(.footnote)
        // Wrap onto as many lines as the sentence needs rather than cutting it short.
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
        }
    }
}
