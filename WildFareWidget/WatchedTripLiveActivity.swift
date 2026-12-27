import ActivityKit
import SwiftUI
import WidgetKit

/// How the Live Activity for a watched trip is drawn: on the lock screen, and in the Dynamic
/// Island on phones that have one. The app starts and updates it (`LiveActivityController`).
struct WatchedTripLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: WatchedTripAttributes.self) { context in
            WatchedTripLockScreen(attributes: context.attributes, state: context.state, isStale: context.isStale)
                .padding(.horizontal, 18)
                .padding(.vertical, 14)
                .background(LinearGradient(colors: CardLook.sky, startPoint: .top, endPoint: .bottom))
                .widgetURL(context.attributes.link)
        } dynamicIsland: { context in
            let state = context.state
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label(context.attributes.title, systemImage: "airplane")
                        .font(.system(.headline, design: .serif, weight: .regular))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    if state.seatsOpen, let cents = state.minPriceCents {
                        Text(WidgetFormat.price(cents))
                            .font(.system(.headline, design: .serif, weight: .regular))
                            .monospacedDigit()
                            .foregroundStyle(CardLook.gold)
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(state.headline)
                            .font(.system(.subheadline, design: .serif))
                            .foregroundStyle(state.seatsOpen ? CardLook.gold : .primary)
                        Text(state.detail(day: context.attributes.dayLabel, isStale: context.isStale))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } compactLeading: {
                Image(systemName: "airplane")
                    .foregroundStyle(state.seatsOpen ? CardLook.gold : .primary)
            } compactTrailing: {
                if state.seatsOpen {
                    Text(state.minPriceCents.map(WidgetFormat.shortPrice) ?? "Open")
                        .font(.caption.weight(.light))
                        .foregroundStyle(CardLook.gold)
                } else {
                    Image(systemName: "hourglass")
                }
            } minimal: {
                Image(systemName: state.seatsOpen ? "airplane.circle.fill" : "hourglass")
                    .foregroundStyle(state.seatsOpen ? CardLook.gold : .primary)
            }
            .widgetURL(context.attributes.link)
        }
    }
}
