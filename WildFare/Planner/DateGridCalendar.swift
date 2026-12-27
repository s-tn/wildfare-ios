import SwiftUI

/// The calendar part of the date grid: a weekday header and one tappable cell per day, each day
/// under its own weekday.
struct DateGridCalendar: View {
    struct Day: Identifiable {
        let date: Date
        /// "yyyy-MM-dd"
        let key: String
        let face: DateGridFace

        var id: String { key }

        /// The whole cell in words: "Monday, December 7, 2026. GoWild from $15.41 · 2 flights with seats. Peak day"
        var spoken: String {
            let day = date.formatted(date: .complete, time: .omitted)
            var parts = [Calendar.current.isDateInToday(date) ? "Today, \(day)" : day, face.status]
            if let mark = face.mark { parts.append(mark.shortLabel) }
            return parts.joined(separator: ". ")
        }
    }

    let days: [Day]
    let onPick: (Date) -> Void

    private static let columns = Array(repeating: GridItem(.flexible(), spacing: 4), count: 7)

    /// One letter per weekday, starting on the calendar's first day of the week.
    private static var weekdaySymbols: [String] {
        let calendar = Calendar.current
        let symbols = calendar.veryShortStandaloneWeekdaySymbols
        guard !symbols.isEmpty else { return [] }
        let shift = max(calendar.firstWeekday - 1, 0) % symbols.count
        return Array(symbols[shift...] + symbols[..<shift])
    }

    /// Empty cells before the first day, so each day sits under its weekday.
    private var leadingBlanks: Int {
        guard let first = days.first?.date else { return 0 }
        let calendar = Calendar.current
        return (calendar.component(.weekday, from: first) - calendar.firstWeekday + 7) % 7
    }

    var body: some View {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        LazyVGrid(columns: Self.columns, spacing: 4) {
            ForEach(Array(Self.weekdaySymbols.enumerated()), id: \.offset) { _, symbol in
                Text(symbol)
                    .font(.caption2.weight(.regular))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            ForEach(0..<leadingBlanks, id: \.self) { _ in
                Color.clear
                    .frame(height: 0)
                    .accessibilityHidden(true)
            }
            ForEach(days) { day in
                // The month is spelled out on the first cell and wherever a month begins.
                let showsMonth = day.key == days.first?.key || calendar.component(.day, from: day.date) == 1
                Button {
                    onPick(day.date)
                } label: {
                    DateGridCell(
                        title: showsMonth
                            ? day.date.formatted(.dateTime.month(.abbreviated).day())
                            : day.date.formatted(.dateTime.day()),
                        isToday: day.date == today,
                        face: day.face
                    )
                }
                .buttonStyle(.press)
                .accessibilityLabel(day.spoken)
                .accessibilityHint("Searches this day")
            }
        }
    }
}

/// The key under the grid: one row per kind of cell and mark.
struct DateGridLegend: View {
    var body: some View {
        row("Lowest GoWild fare, and flights with seats") {
            DateGridSwatch(kind: .open, text: "$15")
        }
        row("No GoWild seats") {
            DateGridSwatch(kind: .none, text: "None")
        }
        row("Not open yet, with the odds") {
            DateGridSwatch(kind: .notYet, text: "Not yet")
        }
        row("No flights") {
            DateGridSwatch(kind: .unscheduled, text: "–")
        }
        row("Last seen, still checking") {
            DateGridSwatch(kind: .open, text: "$15").opacity(0.5)
        }
        row(Blackouts.Mark.peak.sentence) {
            Image(systemName: Blackouts.Mark.peak.symbol).foregroundStyle(Blackouts.Mark.peak.tint)
        }
        // Frontier publishes no blackout dates at present, so this line only shows once some are entered.
        if !Blackouts.blackoutDays.isEmpty {
            row(Blackouts.Mark.blackout.sentence) {
                Image(systemName: Blackouts.Mark.blackout.symbol).foregroundStyle(Blackouts.Mark.blackout.tint)
            }
        }
    }

    private func row<Swatch: View>(_ text: String, @ViewBuilder swatch: () -> Swatch) -> some View {
        HStack(alignment: .center, spacing: 12) {
            swatch()
                .frame(width: 52, height: 30)
                .accessibilityHidden(true)
            Text(text)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct DateGridBackground: View {
    let kind: DateGridFace.Kind

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.smallRadius, style: .continuous)
        switch kind {
        case .open:
            shape.fill(Theme.sand)
        case .none:
            shape.fill(Color.secondary.opacity(0.18))
        case .notYet:
            shape.strokeBorder(Color.secondary.opacity(0.4), lineWidth: 1)
        case .unscheduled:
            shape.strokeBorder(Color.secondary.opacity(0.4), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
        case .waiting, .checking, .failed:
            shape.fill(Color.secondary.opacity(0.08))
        }
    }
}

private struct DateGridCell: View {
    let title: String
    let isToday: Bool
    let face: DateGridFace

    var body: some View {
        VStack(spacing: 2) {
            // The blackout or peak mark sits beside the day number, so it can never cover it.
            HStack(spacing: 2) {
                Text(title)
                    .font(.caption.weight(isToday ? .bold : .regular))
                    .foregroundStyle(isToday ? Theme.accent : Color.secondary)
                if let mark = face.mark {
                    Image(systemName: mark.symbol)
                        .font(.system(size: 9))
                        .foregroundStyle(mark.tint)
                }
            }

            switch face.kind {
            case .checking:
                SkyLoader()
                    .controlSize(.mini)
                    .frame(height: 18)
            case .failed:
                Image(systemName: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(Theme.warning)
                    .frame(height: 18)
            case .waiting:
                Text(" ")
                    .font(.footnote)
                    .frame(height: 18)
            default:
                Text(face.main)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(face.kind == .open ? Color.primary : Color.secondary)
                    .frame(minHeight: 18)
            }

            detail
                .font(.caption2)
                .frame(minHeight: 13)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .padding(.horizontal, 2)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity)
        .background(DateGridBackground(kind: face.kind))
        .opacity(face.stale ? 0.5 : 1)
        // Over the faded earlier answer, so the mark itself is not faded.
        .overlay(alignment: .topTrailing) {
            if face.failed, face.kind != .failed {
                Image(systemName: "exclamationmark.triangle")
                    .font(.system(size: 9))
                    .foregroundStyle(Theme.warning)
                    .padding(3)
            }
        }
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private var detail: some View {
        if let count = face.openFlights {
            HStack(spacing: 2) {
                Text("\(count)")
                Image(systemName: "airplane")
            }
            .foregroundStyle(.secondary)
        } else if let percent = face.percent {
            Text("\(percent)%")
                .fontWeight(.medium)
                .foregroundStyle(DateGridFace.tint(percent: percent))
        } else {
            Text(" ")
        }
    }
}

/// A small sample cell for the key.
private struct DateGridSwatch: View {
    let kind: DateGridFace.Kind
    let text: String

    var body: some View {
        Text(text)
            .font(.caption2.weight(.medium))
            .foregroundStyle(kind == .open ? Color.primary : Color.secondary)
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .padding(.horizontal, 3)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(DateGridBackground(kind: kind))
    }
}
