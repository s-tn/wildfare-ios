import SwiftUI

/// The round button at the end of a line to write in.
struct PlannerSendIcon: View {
    let systemImage: String
    let on: Bool

    var body: some View {
        Image(systemName: systemImage)
            .font(.subheadline.weight(.medium))
            .foregroundStyle(on ? Theme.onInk : Theme.ink)
            .frame(width: 34, height: 34)
            .background(on ? Theme.ink : .clear, in: Circle())
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
            .contentTransition(.symbolEffect(.replace))
    }
}

enum PlannerQuestions {
    /// Questions to start from, for someone who lives near `home`.
    static func starters(home: String?) -> [String] {
        let from = home.map { Airports.city($0) } ?? "home"
        return [
            "What is the best trip I can take from \(from) tomorrow, and can I get back?",
            "Where can I go from \(from) this weekend and be home Sunday night?",
            "Where can I fly from \(from) in the next two days that will be warm and sunny?",
            "What changed in my trip reports today, and is anything new worth taking?",
        ]
    }

    /// What people tend to ask next, about the place the answer was about.
    static func followUps(after message: PlannerMessage) -> [String] {
        guard message.failure == nil, !message.stopped, !message.text.isEmpty else { return [] }
        let named = message.namedCards
        guard let card = named.first ?? message.cards.first, let place = card.destinationCode else {
            return ["Try the next day", "Try airports nearby", "What is open tomorrow?"]
        }
        // Several places: ask about the choice. One place: ask about the trip.
        let places = Set((named.isEmpty ? message.cards : named).compactMap(\.destinationCode))
        if places.count > 1 {
            return ["Which has the best weather?", "Only nonstop", "Which is easiest to get home from?", "Try the next day"]
        }
        var questions = ["What will the weather be in \(Airports.city(place))?", "Try the next day"]
        if case .oneWay = card.kind { questions.insert("How do I get home?", at: 0) }
        if card.result.stops > 0 { questions.append("Only nonstop") }
        return questions
    }
}
