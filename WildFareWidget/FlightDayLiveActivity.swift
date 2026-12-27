import ActivityKit
import SwiftUI
import WidgetKit

/// The app's colours and type, for what is drawn on the lock screen.
enum CardLook {
    static let ink = dynamic(0x0A1F44, 0xEEF3FF)
    static let muted = dynamic(0x0A1F44, 0xEEF3FF).opacity(0.74)
    static let gold = dynamic(0x8A5A00, 0xFFD166)
    static let sky = [dynamic(0xCFE6FF, 0x0A1540), dynamic(0xEAF4FF, 0x1B2B5E)]

    private static func dynamic(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(UIColor { traits in
            let hex = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        })
    }
}

extension FlightDayAttributes.ContentState {
    /// What matters now, in a few words.
    func headline(_ flight: FlightDayAttributes) -> String {
        switch stage {
        case "home": return "Leave by \(leaveBy.map { flight.from.clock($0) } ?? "")"   // on the same clock as the flight
        case "flying": return "\(estimated ? "Landing about" : "Due in at") \(flight.to.clock(landsAt))"
        case "landed": return "Landed in \(flight.to.city)"
        case "due": return "Due to have left at \(flight.from.clock(leavesAt))"
        case "over": return "Was due in at \(flight.to.clock(landsAt))"
        default: return "Leaves at \(flight.from.clock(leavesAt))"
        }
    }

    func detail(_ flight: FlightDayAttributes, isStale: Bool) -> String {
        if isStale { return "Last checked \(checkedAt.formatted(date: .omitted, time: .shortened))" }
        if let delay { return delay }
        switch stage {
        case "home": return "Flies at \(flight.from.clock(leavesAt)) to \(flight.to.city)"
        case "flying": return milesToGo.map { "\($0.formatted()) miles to go" } ?? "On its way to \(flight.to.city)"
        case "landed": return flight.flightNumber
        case "due", "over": return "Not seen in the air"
        default: return "Due in \(flight.to.city) at \(flight.to.clock(landsAt))"
        }
    }

    /// The one time to count down to.
    var nextMoment: Date? {
        switch stage {
        case "home": return leaveBy
        case "airport": return leavesAt
        case "flying": return landsAt
        default: return nil
        }
    }
}

/// How far along the flight is: a thin line from one airport to the other, with the plane on it.
private struct FlightLine: View {
    let progress: Double
    let flying: Bool

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let x = min(max(width * progress, 8), width - 8)
            ZStack(alignment: .leading) {
                Capsule().fill(CardLook.ink.opacity(0.22)).frame(height: 1)
                Capsule().fill(CardLook.gold).frame(width: width * progress, height: 1.5)
                Image(systemName: "airplane")
                    .font(.system(size: 13, weight: .light))
                    .foregroundStyle(flying ? CardLook.gold : CardLook.ink)
                    .position(x: x, y: proxy.size.height / 2)
            }
            .frame(maxHeight: .infinity)
        }
        .frame(height: 16)
        .accessibilityHidden(true)
    }
}

/// Counts down without the card being sent again.
private struct Countdown: View {
    let to: Date

    var body: some View {
        Text(timerInterval: min(.now, to)...to, countsDown: true, showsHours: true)
            .monospacedDigit()
            .multilineTextAlignment(.trailing)
    }
}

struct FlightDayLockScreen: View {
    let flight: FlightDayAttributes
    let state: FlightDayAttributes.ContentState
    let isStale: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(state.headline(flight))
                    .font(.system(.title3, design: .serif))
                    .foregroundStyle(CardLook.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Spacer(minLength: 4)
                if let next = state.nextMoment, next > .now, !isStale {
                    Countdown(to: next)
                        .font(.system(.title3, weight: .light))
                        .foregroundStyle(CardLook.gold)
                        .frame(maxWidth: 84, alignment: .trailing)
                }
            }
            HStack(spacing: 10) {
                Text(flight.from.code).font(.system(.subheadline, weight: .light))
                FlightLine(progress: state.progress, flying: state.stage == "flying")
                Text(flight.to.code).font(.system(.subheadline, weight: .light))
            }
            .foregroundStyle(CardLook.ink)
            Text(state.detail(flight, isStale: isStale))
                .font(.system(.footnote, design: .serif)).italic()
                .foregroundStyle(state.delay != nil && !isStale ? CardLook.gold : CardLook.muted)
                .lineLimit(2)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .background(LinearGradient(colors: CardLook.sky, startPoint: .top, endPoint: .bottom))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(flight.flightNumber), \(flight.from.city) to \(flight.to.city). \(state.headline(flight)). \(state.detail(flight, isStale: isStale))")
    }
}

/// A booked flight on the lock screen and in the Dynamic Island. The app or the server starts it.
struct FlightDayLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: FlightDayAttributes.self) { context in
            FlightDayLockScreen(flight: context.attributes, state: context.state, isStale: context.isStale)
                .widgetURL(context.attributes.link)
        } dynamicIsland: { context in
            let flight = context.attributes
            let state = context.state
            // The island is always black, so its colours are the night ones.
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Text(flight.from.code).font(.system(.title3, weight: .light)).padding(.leading, 6)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(flight.to.code).font(.system(.title3, weight: .light)).padding(.trailing, 6)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 2) {
                        FlightLine(progress: state.progress, flying: state.stage == "flying").padding(.bottom, 6)
                        Text(state.headline(flight)).font(.system(.headline, design: .serif, weight: .regular))
                        Text(state.detail(flight, isStale: context.isStale))
                            .font(.system(.footnote, design: .serif)).italic()
                            .foregroundStyle(state.delay == nil ? CardLook.muted : CardLook.gold)
                            .lineLimit(2)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 6)
                }
            } compactLeading: {
                Image(systemName: state.stage == "home" ? "figure.walk" : "airplane").foregroundStyle(CardLook.gold)
            } compactTrailing: {
                if let next = state.nextMoment, next > .now, !context.isStale {
                    Countdown(to: next).font(.caption.weight(.light)).frame(width: 52)
                } else {
                    Text(flight.to.code).font(.caption.weight(.light))
                }
            } minimal: {
                Image(systemName: "airplane").foregroundStyle(CardLook.gold)
            }
            .widgetURL(flight.link)
        }
    }
}
