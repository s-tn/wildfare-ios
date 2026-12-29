import SwiftUI
import UIKit

// MARK: - Accent

/// The one colour that is not ink. Chosen in Settings; everything that was ember follows it.
enum Accent: String, CaseIterable, Identifiable {
    case ember, rose, violet, jade, gold, cobalt

    static let key = "accentColour"
    /// What the app wears until one is chosen.
    static let fallback = Accent.gold

    var id: String { rawValue }

    var label: String {
        switch self {
        case .ember: return "Ember"
        case .rose: return "Rose"
        case .violet: return "Violet"
        case .jade: return "Forest"
        case .gold: return "Gold"
        case .cobalt: return "Cobalt"
        }
    }

    /// Deep enough to read on the day sky, pale enough to read on the night one.
    var hex: (light: UInt32, dark: UInt32) {
        switch self {
        case .ember: return (0xB8380A, 0xFFA06E)
        case .rose: return (0xB81456, 0xFF94B8)
        case .violet: return (0x5B34C4, 0xBBA6FF)
        case .jade: return (0x0B4A36, 0x63C79A)
        case .gold: return (0x8A5A00, 0xFFD166)
        case .cobalt: return (0x1648C8, 0x9DBDFF)
        }
    }

    static var current: Accent {
        UserDefaults.standard.string(forKey: key).flatMap(Accent.init(rawValue:)) ?? .fallback
    }

    var color: Color {
        let hex = hex
        return Color(UIColor { traits in UIColor(hex: traits.userInterfaceStyle == .dark ? hex.dark : hex.light) })
    }

    /// The chosen accent, read each time the colour is drawn. Inside the app the choice
    /// arrives as a trait, so a new one redraws what uses it without rebuilding anything.
    static func live(lightAlpha: CGFloat = 1, darkAlpha: CGFloat = 1) -> Color {
        Color(UIColor { traits in
            let hex = (Accent(rawValue: traits[AccentTrait.self]) ?? Accent.current).hex
            let dark = traits.userInterfaceStyle == .dark
            return UIColor(hex: dark ? hex.dark : hex.light).withAlphaComponent(dark ? darkAlpha : lightAlpha)
        })
    }
}

/// The accent as a trait, so colours that read it are resolved again when it changes.
struct AccentTrait: UITraitDefinition {
    static let defaultValue = ""
    static let affectsColorAppearance = true
}

private struct AccentNameKey: UITraitBridgedEnvironmentKey {
    static let defaultValue = ""

    static func read(from traitCollection: UITraitCollection) -> String {
        traitCollection[AccentTrait.self]
    }

    static func write(to mutableTraits: inout UIMutableTraits, value: String) {
        mutableTraits[AccentTrait.self] = value
    }
}

extension EnvironmentValues {
    /// The raw name of the chosen accent.
    var accentName: String {
        get { self[AccentNameKey.self] }
        set { self[AccentNameKey.self] = newValue }
    }
}

/// A row of swatches. Picking one redraws the app in that colour.
struct AccentPicker: View {
    @AppStorage(Accent.key) private var chosen = Accent.fallback.rawValue

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Accent")
                Spacer()
                Text((Accent(rawValue: chosen) ?? .fallback).label)
                    .aside(.subheadline)
            }
            HStack(spacing: 0) {
                ForEach(Accent.allCases) { accent in
                    let on = accent.rawValue == chosen
                    Button {
                        chosen = accent.rawValue
                    } label: {
                        Circle()
                            .fill(accent.color)
                            .frame(width: 28, height: 28)
                            .overlay(Circle().strokeBorder(.white.opacity(0.7), lineWidth: 1))
                            .padding(5)
                            .overlay(Circle().strokeBorder(Theme.ink, lineWidth: on ? 1.5 : 0))
                            .scaleEffect(on ? 1.08 : 1)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.press)
                    .accessibilityLabel(accent.label)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            .animation(Motion.press, value: chosen)
        }
    }
}

// MARK: - Poof

private struct Poof: ViewModifier {
    let away: Bool

    func body(content: Content) -> some View {
        content
            .blur(radius: away ? 10 : 0)
            .scaleEffect(away ? 0.94 : 1)
            .opacity(away ? 0 : 1)
    }
}

extension AnyTransition {
    /// Comes out of a cloud and goes back into one: soft, slightly small, then sharp.
    static var poof: AnyTransition {
        .modifier(active: Poof(away: true), identity: Poof(away: false))
    }
}

/// Which things on a screen have already made their entrance, so scrolling back to one
/// does not play it again.
final class PoofLedger {
    var seen = Set<AnyHashable>()
}

private struct PoofIn: ViewModifier {
    let key: AnyHashable?
    let ledger: PoofLedger?
    let order: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
    @State private var shown: Bool

    init(key: AnyHashable?, ledger: PoofLedger?, order: Int) {
        self.key = key
        self.ledger = ledger
        self.order = order
        // Something already seen starts in place instead of blinking in again.
        _shown = State(initialValue: key.map { ledger?.seen.contains($0) == true } ?? false)
    }

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .scaleEffect(shown || reduceMotion ? 1 : 0.95)
            // A puff of cloud that clears as the thing arrives.
            .overlay {
                if !reduceMotion {
                    Ellipse()
                        .fill(.white)
                        .blur(radius: 20)
                        .padding(.horizontal, 20)
                        .opacity(shown ? 0 : (scheme == .dark ? 0.16 : 0.75))
                        .scaleEffect(shown ? 1.2 : 0.8)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .onAppear {
                guard !shown else { return }
                if let key, let ledger {
                    if ledger.seen.contains(key) {
                        shown = true
                        return
                    }
                    ledger.seen.insert(key)
                }
                withAnimation(.easeOut(duration: 0.42).delay(Double(min(order, 7)) * 0.045)) { shown = true }
            }
    }
}

extension View {
    /// Arrives out of a puff of cloud the first time it is seen.
    func poofIn(_ key: AnyHashable? = nil, in ledger: PoofLedger? = nil, order: Int = 0) -> some View {
        modifier(PoofIn(key: key, ledger: ledger, order: order))
    }
}

// MARK: - Loader

/// Three dots brightening in turn, in place of the system spinner. They fade; they don't bounce.
struct SkyLoader: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var up = false

    var body: some View {
        HStack(spacing: 4) {
            ForEach(0..<3, id: \.self) { index in
                Circle()
                    .fill(Theme.ink)
                    .frame(width: 5, height: 5)
                    .opacity(reduceMotion ? 0.6 : (up ? 1 : 0.3))
                    .animation(.easeInOut(duration: 0.6).repeatForever(autoreverses: true).delay(Double(index) * 0.2), value: up)
            }
        }
        .frame(width: 26, height: 20)
        .onAppear { up = true }
        // Starts over if a list brings the row back.
        .onDisappear { up = false }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Loading")
    }
}

/// A way to Settings beside an error that is fixed there: the server's address. Draws
/// nothing for any other message. Presents Settings itself, as the error may already be
/// inside a sheet, where the app's own Settings sheet can't open.
struct SettingsFix: View {
    let message: String
    /// A text button, for errors set small in a footnote; otherwise an outlined one.
    var small = false
    @State private var showing = false

    init(_ message: String, small: Bool = false) {
        self.message = message
        self.small = small
    }

    /// Some messages lead with what failed ("Couldn't look for newer reports.") and then
    /// give the reason, so this looks at the end.
    static func applies(to message: String) -> Bool {
        message.hasSuffix(APIError.unreachable)
    }

    var body: some View {
        if SettingsFix.applies(to: message) {
            Group {
                if small {
                    Button("Open Settings") { showing = true }
                        .font(.footnote)
                } else {
                    Button("Open Settings") { showing = true }
                        .buttonStyle(OutlineButtonStyle())
                }
            }
            .sheet(isPresented: $showing) {
                SettingsView()
                    .tint(Theme.tint)
            }
        }
    }
}

/// "Try again" and, when it would help, "Open Settings": side by side, or stacked once
/// the text is too large for two buttons in a row.
struct FailureButtons: View {
    let message: String
    let retry: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
        layout {
            Button("Try again", action: retry)
                .buttonStyle(InkButtonStyle())
            SettingsFix(message)
        }
    }
}

/// "Nothing here", in the app's own hand.
struct SkyEmpty: View {
    let title: String
    let systemImage: String
    var description: Text?
    /// Nothing is here because looking did not work.
    var failed = false

    init(_ title: String, systemImage: String, description: Text? = nil, failed: Bool = false) {
        self.title = title
        self.systemImage = systemImage
        self.description = description
        self.failed = failed
    }

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: systemImage)
                .font(.system(size: 34, weight: .ultraLight))
                .foregroundStyle(failed ? Theme.warning : Theme.muted)
                .padding(.bottom, 4)
                .accessibilityHidden(true)
            Text(title)
                .font(.serif(.title2))
                .foregroundStyle(failed ? Theme.warning : Theme.ink)
            if let description {
                description
                    .aside(.subheadline)
            }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 36)
        .padding(.horizontal, 24)
        .poofIn()
    }
}

// MARK: - Toggle

/// A switch of glass with an ink knob that springs across.
struct SkyToggleStyle: ToggleStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 12) {
            configuration.label
            Spacer(minLength: 8)
            Capsule()
                .fill(configuration.isOn ? Theme.ink : Theme.ink.opacity(0.14))
                .overlay(Capsule().strokeBorder(.white.opacity(0.45), lineWidth: 1))
                .frame(width: 50, height: 30)
                .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                    Circle()
                        .fill(configuration.isOn ? Theme.onInk : .white)
                        .shadow(color: .black.opacity(0.18), radius: 2, y: 1)
                        .padding(3)
                }
                .animation(Motion.press, value: configuration.isOn)
        }
        .opacity(isEnabled ? 1 : 0.45)
        .contentShape(Rectangle())
        .onTapGesture { configuration.isOn.toggle() }
        .sensoryFeedback(.selection, trigger: configuration.isOn)
        .accessibilityRepresentation {
            Toggle(isOn: configuration.$isOn) { configuration.label }
        }
    }
}

// MARK: - Date and time

/// A date in a form: the day in italics, and under it, when tapped, a calendar of our own.
struct SkyDateField: View {
    let label: String
    @Binding var selection: Date
    var earliest: Date?
    var latest: Date?
    /// Also asks for the time of day.
    var showsTime = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var open = false

    init(_ label: String, selection: Binding<Date>, showsTime: Bool = false) {
        self.label = label
        _selection = selection
        self.showsTime = showsTime
    }

    init(_ label: String, selection: Binding<Date>, in range: PartialRangeFrom<Date>, showsTime: Bool = false) {
        self.init(label, selection: selection, showsTime: showsTime)
        earliest = range.lowerBound
    }

    init(_ label: String, selection: Binding<Date>, in range: ClosedRange<Date>, showsTime: Bool = false) {
        self.init(label, selection: selection, showsTime: showsTime)
        earliest = range.lowerBound
        latest = range.upperBound
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(reduceMotion ? nil : Motion.glass) { open.toggle() }
            } label: {
                HStack {
                    Text(label)
                        .foregroundStyle(Theme.ink)
                    Spacer()
                    Text(summary)
                        .font(.serif(.body)).italic()
                        .foregroundStyle(open ? Theme.ember : Theme.ink)
                        .contentTransition(.numericText())
                    Image(systemName: "chevron.down")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(Theme.muted)
                        .rotationEffect(.degrees(open ? 180 : 0))
                }
                .frame(minHeight: 30)
                .contentShape(Rectangle())
            }
            .buttonStyle(.press)
            .accessibilityLabel("\(label), \(summary)")
            .accessibilityHint(open ? "Closes the calendar" : "Opens the calendar")

            if open {
                VStack(spacing: 10) {
                    SkyCalendar(selection: $selection, earliest: earliest, latest: latest) {
                        if !showsTime { withAnimation(reduceMotion ? nil : Motion.glass.delay(0.12)) { open = false } }
                    }
                    if showsTime {
                        Divider().overlay(Theme.line)
                        TimePad(selection: $selection, earliest: earliest, latest: latest)
                    }
                }
                .padding(.top, 12)
                .padding(.bottom, 6)
                .clipped()
                .transition(.poof)
            }
        }
        .animation(reduceMotion ? nil : Motion.quick, value: selection)
    }

    private var summary: String {
        let day = Fmt.deviceDayLabel.string(from: selection)
        return showsTime ? "\(day), \(selection.formatted(date: .omitted, time: .shortened))" : day
    }
}

/// A month of days to pick one from.
struct SkyCalendar: View {
    @Binding var selection: Date
    var earliest: Date?
    var latest: Date?
    var onPick: () -> Void = {}

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var month: Date
    @State private var forward = true

    private let calendar = Calendar.current

    init(selection: Binding<Date>, earliest: Date? = nil, latest: Date? = nil, onPick: @escaping () -> Void = {}) {
        _selection = selection
        self.earliest = earliest
        self.latest = latest
        self.onPick = onPick
        _month = State(initialValue: selection.wrappedValue)
    }

    var body: some View {
        VStack(spacing: 10) {
            monthHeader
            weekdays
            days
                .id(calendar.dateComponents([.year, .month], from: month))
                .transition(.asymmetric(
                    insertion: .move(edge: forward ? .trailing : .leading).combined(with: .opacity),
                    removal: .move(edge: forward ? .leading : .trailing).combined(with: .opacity)
                ))
        }
        .clipped()
    }

    private var monthStart: Date {
        calendar.date(from: calendar.dateComponents([.year, .month], from: month)) ?? month
    }

    private func canStep(_ by: Int) -> Bool {
        guard let target = calendar.date(byAdding: .month, value: by, to: monthStart) else { return false }
        if by < 0, let earliest {
            // The month before is open if its last day is not before the earliest day.
            return monthStart > calendar.startOfDay(for: earliest)
        }
        if by > 0, let latest { return target <= latest }
        return true
    }

    private func step(_ by: Int) {
        guard canStep(by), let target = calendar.date(byAdding: .month, value: by, to: monthStart) else { return }
        forward = by > 0
        withAnimation(reduceMotion ? nil : Motion.quick) { month = target }
    }

    private var monthHeader: some View {
        HStack {
            arrow("chevron.left", by: -1, label: "Previous month")
            Spacer()
            Text(monthStart.formatted(.dateTime.month(.wide).year()))
                .font(.serif(.headline))
                .foregroundStyle(Theme.ink)
                .contentTransition(.numericText())
            Spacer()
            arrow("chevron.right", by: 1, label: "Next month")
        }
    }

    private func arrow(_ symbol: String, by: Int, label: String) -> some View {
        Button {
            step(by)
        } label: {
            Image(systemName: symbol)
                .font(.footnote.weight(.medium))
                .foregroundStyle(Theme.ink)
                .frame(width: 34, height: 34)
                .glassCapsule(interactive: true)
                .frame(width: 44, height: 40)
                .contentShape(Rectangle())
        }
        .buttonStyle(.press)
        .disabled(!canStep(by))
        .accessibilityLabel(label)
    }

    private var weekdays: some View {
        let symbols = calendar.veryShortStandaloneWeekdaySymbols
        let first = calendar.firstWeekday - 1
        return HStack(spacing: 0) {
            ForEach(0..<7, id: \.self) { index in
                Text(symbols[(first + index) % 7])
                    .font(.caption2.weight(.medium))
                    .tracking(1)
                    .foregroundStyle(Theme.muted)
                    .frame(maxWidth: .infinity)
            }
        }
        .accessibilityHidden(true)
    }

    private var days: some View {
        let start = monthStart
        let count = calendar.range(of: .day, in: .month, for: start)?.count ?? 30
        let lead = (calendar.component(.weekday, from: start) - calendar.firstWeekday + 7) % 7
        let cells: [Date?] = Array(repeating: nil, count: lead)
            + (0..<count).map { calendar.date(byAdding: .day, value: $0, to: start) }
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 7), spacing: 2) {
            ForEach(Array(cells.enumerated()), id: \.offset) { _, day in
                if let day {
                    dayCell(day)
                } else {
                    Color.clear.frame(height: 38)
                }
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        // A flick sideways turns the page.
        .contentShape(Rectangle())
        .simultaneousGesture(
            DragGesture(minimumDistance: 24).onEnded { value in
                guard abs(value.translation.width) > abs(value.translation.height) * 1.5 else { return }
                step(value.translation.width < 0 ? 1 : -1)
            }
        )
    }

    private func allowed(_ day: Date) -> Bool {
        if let earliest, day < calendar.startOfDay(for: earliest) { return false }
        if let latest, calendar.startOfDay(for: day) > latest { return false }
        return true
    }

    private func dayCell(_ day: Date) -> some View {
        let chosen = calendar.isDate(day, inSameDayAs: selection)
        let today = calendar.isDateInToday(day)
        let open = allowed(day)
        return Button {
            pick(day)
        } label: {
            Text("\(calendar.component(.day, from: day))")
                .font(.figure(.body))
                .monospacedDigit()
                .foregroundStyle(chosen ? Theme.onInk : Theme.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .frame(width: 36, height: 36)
                .background {
                    if chosen {
                        Circle().fill(Theme.ink)
                    } else if today {
                        Circle().strokeBorder(Theme.ember, lineWidth: 1)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 38)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle(scale: 0.86))
        .disabled(!open)
        .accessibilityLabel((today ? "Today, " : "") + day.formatted(date: .complete, time: .omitted))
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }

    /// Takes the day and keeps the time of day that was already chosen.
    private func pick(_ day: Date) {
        let time = calendar.dateComponents([.hour, .minute], from: selection)
        var picked = calendar.date(bySettingHour: time.hour ?? 0, minute: time.minute ?? 0, second: 0, of: day) ?? day
        if let earliest, picked < earliest { picked = earliest }
        if let latest, picked > latest { picked = latest }
        selection = picked
        onPick()
    }
}

/// A time of day in a form, with our own pad of hours and minutes under it.
struct SkyTimeField: View {
    let label: String
    @Binding var selection: Date

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var open = false

    init(_ label: String, selection: Binding<Date>) {
        self.label = label
        _selection = selection
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(reduceMotion ? nil : Motion.glass) { open.toggle() }
            } label: {
                HStack {
                    Text(label)
                        .foregroundStyle(Theme.ink)
                    Spacer()
                    Text(selection.formatted(date: .omitted, time: .shortened))
                        .font(.serif(.body)).italic()
                        .foregroundStyle(open ? Theme.ember : Theme.ink)
                        .contentTransition(.numericText())
                    Image(systemName: "chevron.down")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(Theme.muted)
                        .rotationEffect(.degrees(open ? 180 : 0))
                }
                .frame(minHeight: 30)
                .contentShape(Rectangle())
            }
            .buttonStyle(.press)
            .accessibilityLabel("\(label), \(selection.formatted(date: .omitted, time: .shortened))")

            if open {
                TimePad(selection: $selection)
                    .padding(.top, 12)
                    .padding(.bottom, 6)
                    .transition(.poof)
            }
        }
        .animation(reduceMotion ? nil : Motion.quick, value: selection)
    }
}

/// Hours, minutes and morning or afternoon, as things to tap. Follows the device's
/// 12- or 24-hour clock, and will not leave the range it is given.
private struct TimePad: View {
    @Binding var selection: Date
    var earliest: Date?
    var latest: Date?
    private let calendar = Calendar.current

    private var hour: Int { calendar.component(.hour, from: selection) }
    private var minute: Int { calendar.component(.minute, from: selection) }

    private static let twelveHour: Bool =
        DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: .current)?.contains("a") ?? true

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Hour").capsLabel()
                Spacer()
                if Self.twelveHour {
                    HStack(spacing: 0) {
                        half("AM", on: hour < 12, hour: hour % 12)
                        half("PM", on: hour >= 12, hour: hour % 12 + 12)
                    }
                    .padding(2)
                    .background(Theme.ink.opacity(0.08), in: Capsule())
                }
            }
            if Self.twelveHour {
                grid(Array(1...12)) { value in
                    chip("\(value)", on: (hour % 12 == 0 ? 12 : hour % 12) == value,
                         hour: value % 12 + (hour >= 12 ? 12 : 0))
                        .accessibilityLabel("\(value) o'clock")
                }
            } else {
                grid(Array(0...23)) { value in
                    chip(String(format: "%02d", value), on: hour == value, hour: value)
                        .accessibilityLabel("\(value) hours")
                }
            }
            HStack {
                Text("Minute").capsLabel()
                Spacer()
                // For the minutes between the fives.
                nudge("minus", by: -1, name: "One minute earlier")
                Text(String(format: ":%02d", minute))
                    .font(.figure(.subheadline))
                    .monospacedDigit()
                    .foregroundStyle(Theme.ink)
                    .contentTransition(.numericText())
                    .frame(minWidth: 34)
                    .accessibilityHidden(true)
                nudge("plus", by: 1, name: "One minute later")
            }
            grid(stride(from: 0, to: 60, by: 5).map { $0 }) { value in
                chip(String(format: "%02d", value), on: minute == value, minute: value)
                    .accessibilityLabel("\(value) minutes")
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    private func grid<Cell: View>(_ values: [Int], @ViewBuilder cell: @escaping (Int) -> Cell) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 6), spacing: 4) {
            ForEach(values, id: \.self) { cell($0) }
        }
    }

    private func chip(_ text: String, on: Bool, hour: Int? = nil, minute: Int? = nil) -> some View {
        let target = time(hour: hour, minute: minute)
        return Button {
            selection = target
        } label: {
            Text(text)
                .font(.figure(.body))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .foregroundStyle(on ? Theme.onInk : Theme.ink)
                .frame(maxWidth: .infinity, minHeight: 36)
                .background(on ? Theme.ink : Theme.ink.opacity(0.06), in: RoundedRectangle(cornerRadius: Theme.smallRadius, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle(scale: 0.9))
        .disabled(!allowed(target))
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func half(_ text: String, on: Bool, hour: Int) -> some View {
        let target = time(hour: hour)
        return Button {
            selection = clamped(target)
        } label: {
            Text(text)
                .font(.caption.weight(on ? .medium : .light))
                .foregroundStyle(on ? Theme.onInk : Theme.ink)
                .padding(.horizontal, 12)
                .frame(minHeight: 28)
                .background(on ? Theme.ink : Color.clear, in: Capsule())
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.press)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func nudge(_ symbol: String, by: Int, name: String) -> some View {
        let target = calendar.date(byAdding: .minute, value: by, to: selection) ?? selection
        // Stays on the same day: a minute past 11:59 PM is not offered.
        let sameDay = calendar.isDate(target, inSameDayAs: selection)
        return Button {
            selection = target
        } label: {
            Image(systemName: symbol)
                .font(.caption.weight(.medium))
                .foregroundStyle(Theme.ink)
                .frame(width: 28, height: 28)
                .background(Theme.ink.opacity(0.06), in: Circle())
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle(scale: 0.86))
        .disabled(!sameDay || !allowed(target))
        .accessibilityLabel(name)
        // The readout between the buttons is hidden, so each says the time it leaves.
        .accessibilityValue(selection.formatted(date: .omitted, time: .shortened))
    }

    private func time(hour: Int? = nil, minute: Int? = nil) -> Date {
        calendar.date(
            bySettingHour: hour ?? self.hour, minute: minute ?? self.minute, second: 0, of: selection
        ) ?? selection
    }

    private func allowed(_ date: Date) -> Bool {
        if let earliest, date < earliest { return false }
        if let latest, date > latest { return false }
        return true
    }

    private func clamped(_ date: Date) -> Date {
        if let earliest, date < earliest { return earliest }
        if let latest, date > latest { return latest }
        return date
    }
}

// MARK: - Navigation bars

enum SkyChrome {
    /// Screen titles in the app's serif, in ink, instead of the system's bold sans.
    static func apply() {
        let ink = UIColor { traits in UIColor(hex: traits.userInterfaceStyle == .dark ? 0xEEF3FF : 0x0A1F44) }
        let bar = UINavigationBar.appearance()
        bar.titleTextAttributes = [.font: Serif.uiFont(.headline, weight: .regular), .foregroundColor: ink]
        bar.largeTitleTextAttributes = [.font: Serif.uiFont(.largeTitle, weight: .light), .foregroundColor: ink]
    }
}

// MARK: - Stepper

/// One less, one more: two beads of glass in place of the system stepper.
struct SkyStepper<Label: View>: View {
    @Binding var value: Int
    let range: ClosedRange<Int>
    var step = 1
    @ViewBuilder var label: Label

    init(value: Binding<Int>, in range: ClosedRange<Int>, step: Int = 1, @ViewBuilder label: () -> Label) {
        _value = value
        self.range = range
        self.step = step
        self.label = label()
    }

    var body: some View {
        HStack(spacing: 8) {
            label
                .contentTransition(.numericText())
            Spacer(minLength: 8)
            bead("minus", to: value - step, name: "Less")
            bead("plus", to: value + step, name: "More")
        }
        .animation(Motion.quick, value: value)
        // VoiceOver gets the system stepper it already knows how to work.
        .accessibilityRepresentation {
            Stepper(value: $value, in: range, step: step) { label }
        }
    }

    private func bead(_ symbol: String, to next: Int, name: String) -> some View {
        Button {
            value = next
        } label: {
            Image(systemName: symbol)
                .font(.footnote.weight(.medium))
                .foregroundStyle(Theme.ink)
                .frame(width: 34, height: 34)
                .glassCapsule(interactive: true)
                .frame(width: 40, height: 40)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle(scale: 0.86))
        .disabled(!range.contains(next))
        .accessibilityLabel(name)
    }
}

extension SkyStepper where Label == Text {
    init(_ title: String, value: Binding<Int>, in range: ClosedRange<Int>, step: Int = 1) {
        self.init(value: value, in: range, step: step) { Text(title) }
    }
}
