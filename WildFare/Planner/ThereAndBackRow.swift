import SwiftUI

/// One destination of the there-and-back score: the fare out, the flights out, and what is known
/// about a seat home.
struct ThereAndBackRow: View {
    let destination: ThereAndBackStore.Destination
    let verdict: HomeVerdict

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(Airports.city(destination.code))
                    .font(.serif(.title3))
                    .foregroundStyle(Theme.ink)
                Text(outText).aside(.subheadline, color: Theme.seats(destination.out.seats))
                HStack(spacing: 6) {
                    Text(verdict.headline)
                        .font(.subheadline)
                        .foregroundStyle(verdict.tint)
                    if verdict.checking { SkyLoader().controlSize(.mini) }
                }
                if !verdict.detail.isEmpty { Text(verdict.detail).aside() }
                if verdict.failed { Text("Couldn't check live").aside(color: Theme.warning) }
            }
            Spacer(minLength: 8)
            if let fare = destination.out.priceCents {
                Text(HomeFare.rounded(fare))
                    .font(.figure(.title3))
                    .monospacedDigit()
                    .foregroundStyle(Theme.ember)
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }

    private var outText: String {
        let out = destination.out
        var parts = [out.openFlights == 1 ? "1 flight out" : "\(out.openFlights) flights out"]
        if out.nonstopOpen > 0 {
            parts.append(out.nonstopOpen == out.openFlights ? "nonstop" : "\(out.nonstopOpen) nonstop")
        }
        if let seats = out.seats { parts.append(seats == 1 ? "up to 1 seat" : "up to \(seats) seats") }
        return parts.joined(separator: ", ")
    }
}
