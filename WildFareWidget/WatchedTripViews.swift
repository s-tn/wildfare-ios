import SwiftUI

extension WatchedTripAttributes.ContentState {
    var headline: String {
        seatsOpen ? "Seats open" : "Waiting for seats"
    }

    /// "Mon, Dec 7 · 3 options · checked 4:15 PM"
    func detail(day: String, isStale: Bool) -> String {
        var parts = [day]
        if seatsOpen, let optionCount { parts.append(WidgetFormat.options(optionCount)) }
        if let checkedAt {
            parts.append("checked \(checkedAt.formatted(.dateTime.hour().minute()))")
        } else {
            parts.append("first check running")
        }
        if isStale { parts.append("may be out of date") }
        return parts.joined(separator: " · ")
    }
}

/// The lock-screen banner: route, "Waiting for seats" or "Seats open", and the fare once there is one.
struct WatchedTripLockScreen: View {
    let attributes: WatchedTripAttributes
    let state: WatchedTripAttributes.ContentState
    let isStale: Bool

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: state.seatsOpen ? "airplane" : "hourglass")
                .font(.title2.weight(.light))
                .foregroundStyle(state.seatsOpen ? CardLook.gold : CardLook.muted)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(attributes.title)
                    .font(.system(.title3, design: .serif))
                    .foregroundStyle(CardLook.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text(state.headline)
                    .font(.system(.subheadline, design: .serif))
                    .foregroundStyle(state.seatsOpen ? CardLook.gold : CardLook.ink)
                Text(state.detail(day: attributes.dayLabel, isStale: isStale))
                    .font(.system(.caption, design: .serif)).italic()
                    .foregroundStyle(isStale ? CardLook.gold : CardLook.muted)
                    .lineLimit(2)
            }
            Spacer(minLength: 8)
            if state.seatsOpen, let cents = state.minPriceCents {
                VStack(alignment: .trailing, spacing: 0) {
                    Text("from")
                        .font(.caption2)
                        .foregroundStyle(CardLook.muted)
                    Text(WidgetFormat.price(cents))
                        .font(.system(.title2, weight: .light))
                        .foregroundStyle(CardLook.gold)
                        .monospacedDigit()
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}
