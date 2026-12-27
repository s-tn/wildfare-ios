import SwiftUI

/// The top of a planning screen: what it is about, and everything that can be changed, in place.
struct PlanHeader<Controls: View>: View {
    /// The plan this is a part of, to change to another way of planning it.
    var plan: PlanShare?
    let title: String
    let detail: String
    /// The detail says why these choices can't be searched.
    var warns = false
    @ViewBuilder var controls: Controls

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let plan { PlanKindRow(plan: plan) }
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.serif(.largeTitle))
                    .foregroundStyle(Theme.ink)
                    .contentTransition(.numericText())
                    .accessibilityAddTraits(.isHeader)
                Text(detail).aside(.body, color: warns ? Theme.warning : Theme.muted)
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 16)
            controls
        }
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
        .listRowInsets(EdgeInsets())
    }
}

/// Chips that wrap onto as many lines as they need.
struct PlanChips<Chips: View>: View {
    @ViewBuilder var chips: Chips

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        // Chips keep clear space around them until large text fills it.
        FlowLayout(spacing: 8, lineSpacing: typeSize.isAccessibilitySize ? 8 : 0) { chips }
            .padding(.horizontal, 16)
    }
}

/// An airport, or several, as a chip that opens the picker. Filled in while it waits for an answer.
struct AirportChip: View {
    let label: String
    let codes: [String]
    var symbol: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ChipLabel(text: codes.isEmpty ? "\(label)…" : "\(label) \(GroupStore.shared.headline(codes))", systemImage: symbol, on: codes.isEmpty)
        }
        .buttonStyle(.press)
        .accessibilityLabel("\(label): \(codes.isEmpty ? "not chosen" : GroupStore.shared.headline(codes))")
    }
}

/// A number as a chip with a menu of what it can be.
struct NumberChip: View {
    let name: String
    @Binding var value: Int
    let options: [Int]
    var symbol: String?
    let text: (Int) -> String

    var body: some View {
        Menu {
            Picker(name, selection: $value) {
                ForEach(options, id: \.self) { Text(text($0)).tag($0) }
            }
        } label: {
            ChipLabel(text: text(value), systemImage: symbol)
        }
        .buttonStyle(.press)
        .accessibilityLabel("\(name): \(text(value))")
    }
}

struct TravelersChip: View {
    @Binding var adults: Int

    var body: some View {
        NumberChip(name: "Travelers", value: $adults, options: Array(1...9), symbol: "person") {
            $0 == 1 ? "1 traveler" : "\($0) travelers"
        }
    }
}

/// One day to choose: the days around it in a row, and the whole month behind its date.
struct PlanDay: View {
    let label: String
    @Binding var selection: Date
    var earliest: Date?
    var latest: Date?
    var isOpen: (Date) -> Bool = { _ in true }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showsMonth = false

    /// A day the pass can't be used on, or may cost extra on, says so.
    private var markName: String? {
        Blackouts.isBlackout(selection) ? "No GoWild" : Blackouts.isPeak(selection) ? "Peak day" : nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                withAnimation(reduceMotion ? nil : Motion.glass) { showsMonth.toggle() }
            } label: {
                HStack(spacing: 8) {
                    Text(label).capsLabel()
                    Text(Fmt.deviceDayLabel.string(from: selection)).aside(.subheadline, color: Theme.ink)
                    Image(systemName: "chevron.down")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(Theme.muted)
                        .rotationEffect(.degrees(showsMonth ? 180 : 0))
                    if let markName { Text(markName).font(.caption).foregroundStyle(Blackouts.isBlackout(selection) ? Theme.warning : Theme.ember) }
                }
                .frame(minHeight: 32)
                .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                .contentShape(Rectangle())
            }
            .buttonStyle(.press)
            .padding(.horizontal, 16)
            .accessibilityLabel("\(label), \(Fmt.deviceDayLabel.string(from: selection))\(markName.map { ", \($0)" } ?? "")")
            .accessibilityHint(showsMonth ? "Closes the calendar" : "Opens the calendar")

            if showsMonth {
                SkyCalendar(selection: $selection, earliest: earliest, latest: latest) {
                    withAnimation(reduceMotion ? nil : Motion.glass.delay(0.12)) { showsMonth = false }
                }
                .padding(12)
                .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
                .transition(.poof)
            } else {
                DayRow(chosen: selection, earliest: earliest, latest: latest, inset: 16, isOpen: isOpen) { selection = $0 }
                    .transition(.opacity)
            }
        }
    }
}

extension Date {
    /// This day moved by as much as another one was, and never before it.
    func following(_ old: Date, to new: Date) -> Date {
        let calendar = Calendar.current
        let moved = calendar.dateComponents([.day], from: calendar.startOfDay(for: old), to: calendar.startOfDay(for: new)).day ?? 0
        return max(calendar.date(byAdding: .day, value: moved, to: self) ?? self, new)
    }
}

enum PlanWords {
    /// "2 nights away"
    static func away(_ out: Date, _ back: Date) -> String {
        let calendar = Calendar.current
        let nights = calendar.dateComponents([.day], from: calendar.startOfDay(for: out), to: calendar.startOfDay(for: back)).day ?? 0
        return nights == 0 ? "Out and back the same day" : nights == 1 ? "1 night away" : "\(nights) nights away"
    }
}
