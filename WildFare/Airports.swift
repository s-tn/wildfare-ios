import Foundation

struct Airport: Identifiable, Hashable {
    let code: String
    let city: String
    let region: String

    var id: String { code }
}

/// Airports Frontier serves or has recently served. Search still accepts any
/// three-letter code, so a missing entry only affects the label.
enum Airports {
    static let all: [Airport] = [
        Airport(code: "AGU", city: "Aguascalientes", region: "Mexico"),
        Airport(code: "ANU", city: "Antigua", region: "Antigua and Barbuda"),
        Airport(code: "ATL", city: "Atlanta", region: "GA"),
        Airport(code: "AUA", city: "Aruba", region: "Aruba"),
        Airport(code: "AUS", city: "Austin", region: "TX"),
        Airport(code: "BDL", city: "Hartford", region: "CT"),
        Airport(code: "BHM", city: "Birmingham", region: "AL"),
        Airport(code: "BJX", city: "León–Guanajuato", region: "Mexico"),
        Airport(code: "BNA", city: "Nashville", region: "TN"),
        Airport(code: "BOI", city: "Boise", region: "ID"),
        Airport(code: "BOS", city: "Boston", region: "MA"),
        Airport(code: "BQN", city: "Aguadilla", region: "PR"),
        Airport(code: "BTV", city: "Burlington", region: "VT"),
        Airport(code: "BUF", city: "Buffalo", region: "NY"),
        Airport(code: "BUR", city: "Burbank", region: "CA"),
        Airport(code: "BWI", city: "Baltimore", region: "MD"),
        Airport(code: "BZN", city: "Bozeman", region: "MT"),
        Airport(code: "CHS", city: "Charleston", region: "SC"),
        Airport(code: "CID", city: "Cedar Rapids", region: "IA"),
        Airport(code: "CLE", city: "Cleveland", region: "OH"),
        Airport(code: "CLT", city: "Charlotte", region: "NC"),
        Airport(code: "CMH", city: "Columbus", region: "OH"),
        Airport(code: "CUL", city: "Culiacán", region: "Mexico"),
        Airport(code: "CUN", city: "Cancún", region: "Mexico"),
        Airport(code: "CVG", city: "Cincinnati", region: "OH"),
        Airport(code: "DCA", city: "Washington National", region: "DC"),
        Airport(code: "DEN", city: "Denver", region: "CO"),
        Airport(code: "DFW", city: "Dallas–Fort Worth", region: "TX"),
        Airport(code: "DSM", city: "Des Moines", region: "IA"),
        Airport(code: "DTW", city: "Detroit", region: "MI"),
        Airport(code: "ELP", city: "El Paso", region: "TX"),
        Airport(code: "EWR", city: "Newark", region: "NJ"),
        Airport(code: "FAR", city: "Fargo", region: "ND"),
        Airport(code: "FLL", city: "Fort Lauderdale", region: "FL"),
        Airport(code: "FSD", city: "Sioux Falls", region: "SD"),
        Airport(code: "GDL", city: "Guadalajara", region: "Mexico"),
        Airport(code: "GRR", city: "Grand Rapids", region: "MI"),
        Airport(code: "GSP", city: "Greenville–Spartanburg", region: "SC"),
        Airport(code: "GUA", city: "Guatemala City", region: "Guatemala"),
        Airport(code: "HRL", city: "Harlingen", region: "TX"),
        Airport(code: "IAD", city: "Washington Dulles", region: "VA"),
        Airport(code: "IAH", city: "Houston", region: "TX"),
        Airport(code: "IND", city: "Indianapolis", region: "IN"),
        Airport(code: "ISP", city: "Long Island Islip", region: "NY"),
        Airport(code: "JAX", city: "Jacksonville", region: "FL"),
        Airport(code: "JFK", city: "New York JFK", region: "NY"),
        Airport(code: "KIN", city: "Kingston", region: "Jamaica"),
        Airport(code: "LAS", city: "Las Vegas", region: "NV"),
        Airport(code: "LAX", city: "Los Angeles", region: "CA"),
        Airport(code: "LGA", city: "New York LaGuardia", region: "NY"),
        Airport(code: "LIR", city: "Liberia", region: "Costa Rica"),
        Airport(code: "LIT", city: "Little Rock", region: "AR"),
        Airport(code: "MBJ", city: "Montego Bay", region: "Jamaica"),
        Airport(code: "MCI", city: "Kansas City", region: "MO"),
        Airport(code: "MCO", city: "Orlando", region: "FL"),
        Airport(code: "MDT", city: "Harrisburg", region: "PA"),
        Airport(code: "MDW", city: "Chicago Midway", region: "IL"),
        Airport(code: "MEM", city: "Memphis", region: "TN"),
        Airport(code: "MEX", city: "Mexico City", region: "Mexico"),
        Airport(code: "MFE", city: "McAllen", region: "TX"),
        Airport(code: "MIA", city: "Miami", region: "FL"),
        Airport(code: "MKE", city: "Milwaukee", region: "WI"),
        Airport(code: "MLM", city: "Morelia", region: "Mexico"),
        Airport(code: "MSN", city: "Madison", region: "WI"),
        Airport(code: "MSO", city: "Missoula", region: "MT"),
        Airport(code: "MSP", city: "Minneapolis–St. Paul", region: "MN"),
        Airport(code: "MSY", city: "New Orleans", region: "LA"),
        Airport(code: "MYR", city: "Myrtle Beach", region: "SC"),
        Airport(code: "NAS", city: "Nassau", region: "Bahamas"),
        Airport(code: "OAK", city: "Oakland", region: "CA"),
        Airport(code: "OKC", city: "Oklahoma City", region: "OK"),
        Airport(code: "OMA", city: "Omaha", region: "NE"),
        Airport(code: "ONT", city: "Ontario", region: "CA"),
        Airport(code: "ORD", city: "Chicago O'Hare", region: "IL"),
        Airport(code: "ORF", city: "Norfolk", region: "VA"),
        Airport(code: "PBC", city: "Puebla", region: "Mexico"),
        Airport(code: "PBI", city: "West Palm Beach", region: "FL"),
        Airport(code: "PDX", city: "Portland", region: "OR"),
        Airport(code: "PHL", city: "Philadelphia", region: "PA"),
        Airport(code: "PHX", city: "Phoenix", region: "AZ"),
        Airport(code: "PIT", city: "Pittsburgh", region: "PA"),
        Airport(code: "PNS", city: "Pensacola", region: "FL"),
        Airport(code: "PSE", city: "Ponce", region: "PR"),
        Airport(code: "PSP", city: "Palm Springs", region: "CA"),
        Airport(code: "PUJ", city: "Punta Cana", region: "Dominican Republic"),
        Airport(code: "PVD", city: "Providence", region: "RI"),
        Airport(code: "PVR", city: "Puerto Vallarta", region: "Mexico"),
        Airport(code: "PWM", city: "Portland", region: "ME"),
        Airport(code: "QRO", city: "Querétaro", region: "Mexico"),
        Airport(code: "RDU", city: "Raleigh–Durham", region: "NC"),
        Airport(code: "RIC", city: "Richmond", region: "VA"),
        Airport(code: "RNO", city: "Reno", region: "NV"),
        Airport(code: "RSW", city: "Fort Myers", region: "FL"),
        Airport(code: "SAL", city: "San Salvador", region: "El Salvador"),
        Airport(code: "SAN", city: "San Diego", region: "CA"),
        Airport(code: "SAP", city: "San Pedro Sula", region: "Honduras"),
        Airport(code: "SAT", city: "San Antonio", region: "TX"),
        Airport(code: "SAV", city: "Savannah", region: "GA"),
        Airport(code: "SDF", city: "Louisville", region: "KY"),
        Airport(code: "SDQ", city: "Santo Domingo", region: "Dominican Republic"),
        Airport(code: "SEA", city: "Seattle", region: "WA"),
        Airport(code: "SFO", city: "San Francisco", region: "CA"),
        Airport(code: "SJC", city: "San Jose", region: "CA"),
        Airport(code: "SJD", city: "Los Cabos", region: "Mexico"),
        Airport(code: "SJO", city: "San José", region: "Costa Rica"),
        Airport(code: "SJU", city: "San Juan", region: "PR"),
        Airport(code: "SLC", city: "Salt Lake City", region: "UT"),
        Airport(code: "SLP", city: "San Luis Potosí", region: "Mexico"),
        Airport(code: "SMF", city: "Sacramento", region: "CA"),
        Airport(code: "SNA", city: "Orange County", region: "CA"),
        Airport(code: "SRQ", city: "Sarasota", region: "FL"),
        Airport(code: "STL", city: "St. Louis", region: "MO"),
        Airport(code: "STT", city: "St. Thomas", region: "USVI"),
        Airport(code: "STX", city: "St. Croix", region: "USVI"),
        Airport(code: "SXM", city: "St. Maarten", region: "Sint Maarten"),
        Airport(code: "SYR", city: "Syracuse", region: "NY"),
        Airport(code: "TPA", city: "Tampa", region: "FL"),
        Airport(code: "TTN", city: "Trenton", region: "NJ"),
        Airport(code: "TUL", city: "Tulsa", region: "OK"),
        Airport(code: "TUS", city: "Tucson", region: "AZ"),
        Airport(code: "TYS", city: "Knoxville", region: "TN"),
        Airport(code: "VPS", city: "Destin–Fort Walton Beach", region: "FL"),
        Airport(code: "XNA", city: "Northwest Arkansas", region: "AR"),
        Airport(code: "ZCL", city: "Zacatecas", region: "Mexico"),
    ]

    private static let byCode = Dictionary(uniqueKeysWithValues: all.map { ($0.code, $0) })

    static func airport(_ code: String) -> Airport? { byCode[code] }

    /// "Denver" for DEN, "Anywhere" for the wildcard, the code itself when unknown.
    static func city(_ code: String) -> String {
        if code == SearchQuery.anywhere { return "Anywhere" }
        return byCode[code]?.city ?? code
    }

    /// The code, or "Anywhere" for the wildcard.
    static func shortName(_ code: String) -> String {
        code == SearchQuery.anywhere ? "Anywhere" : code
    }

    /// Every airport by city, the way someone looks for one.
    static let byCity = all.sorted { $0.city.localizedStandardCompare($1.city) == .orderedAscending }

    /// Airports for what has been typed so far, the likeliest first: an exact code, then cities
    /// that start with it, codes that do, later words, then states and other names. Accents and
    /// punctuation do not matter.
    static func matching(_ text: String) -> [Airport] {
        let needle = plain(text)
        guard !needle.isEmpty else { return byCity }
        return index
            .compactMap { entry in entry.rank(needle).map { (entry.airport, $0) } }
            .enumerated()
            .sorted { ($0.element.1, $0.offset) < ($1.element.1, $1.offset) }
            .map(\.element.0)
    }

    /// The airport that is clearly meant by what has been typed, if there is one: not merely a
    /// place in a state or country that starts that way.
    static func meant(by text: String) -> Airport? {
        let needle = plain(text)
        guard !needle.isEmpty, let top = matching(text).first,
              let entry = index.first(where: { $0.airport.code == top.code }),
              let rank = entry.rank(needle), rank < Entry.loose else { return nil }
        return top
    }

    private struct Entry {
        let airport: Airport
        let code: String
        let city: String
        /// What else people call the place.
        let nicknames: [String]
        /// The state or country, short and in full.
        let regions: [String]

        /// Ranks from here on only suggest an airport.
        static let loose = 10
        /// Airports that share a city's name but are not the one most people mean.
        private static let secondary: Set<String> = ["ISP", "BWI", "OAK", "MDW"]

        func rank(_ needle: String) -> Int? {
            if code == needle { return 0 }
            // Half a step back, behind the city's other airports.
            let step = Self.secondary.contains(airport.code) ? 1 : 0
            // "LA" is a name people use; it is not the start of "Las Vegas".
            if needle.count == 2, step == 0, nicknames.contains(needle) { return 1 }
            if city.hasPrefix(needle) { return 2 + step }
            if nicknames.contains(needle) { return 4 + step }
            if regions.contains(needle) { return 6 }
            if needle.count >= 2, nicknames.contains(where: { $0.hasPrefix(needle) }) { return 8 + step }
            if needle.count <= 3, code.hasPrefix(needle) { return Self.loose }
            if city.contains(" " + needle) { return Self.loose + 1 }
            // One letter would match most of the list.
            guard needle.count >= 2 else { return nil }
            let matches = (nicknames + regions).contains { $0.hasPrefix(needle) || $0.contains(" " + needle) }
            return matches ? Self.loose + 2 : nil
        }
    }

    private static let index: [Entry] = byCity.map { airport in
        Entry(
            airport: airport, code: airport.code.lowercased(), city: plain(airport.city),
            nicknames: (nicknames[airport.code] ?? []).map(plain),
            regions: [airport.region, states[airport.region]].compactMap { $0 }.map(plain)
        )
    }

    private static func plain(_ text: String) -> String {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US"))
            .replacingOccurrences(of: "[.'’]", with: "", options: .regularExpression)
            .replacingOccurrences(of: "[^a-z0-9]+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
    }

    private static let nicknames: [String: [String]] = [
        "JFK": ["NYC", "NY", "New York City"], "LGA": ["NYC", "NY", "New York City"], "EWR": ["NYC", "New York City"], "ISP": ["NYC", "New York City"],
        "DCA": ["Reagan", "Washington DC"], "IAD": ["Washington DC"], "BWI": ["Washington DC"],
        "DFW": ["Fort Worth"], "MSP": ["Saint Paul", "Twin Cities"], "STL": ["Saint Louis"], "MCO": ["Disney World"],
        "SNA": ["Santa Ana", "John Wayne", "Disneyland"], "VPS": ["Fort Walton"], "XNA": ["Bentonville", "Fayetteville"],
        "SJD": ["Cabo San Lucas", "San Jose del Cabo"], "PUJ": ["Dominican Republic"], "SFO": ["SF", "Bay Area"], "OAK": ["SF", "Bay Area"],
        "SJC": ["Silicon Valley"], "LAX": ["LA"], "BUR": ["Los Angeles area", "Hollywood"], "ONT": ["Los Angeles area"], "MSY": ["NOLA"], "LAS": ["Vegas"],
        "STT": ["Saint Thomas", "Virgin Islands"], "STX": ["Saint Croix", "Virgin Islands"], "SXM": ["Saint Martin"], 
    ]

    private static let states: [String: String] = [
        "AL": "Alabama", "AR": "Arkansas", "AZ": "Arizona", "CA": "California", "CO": "Colorado", "CT": "Connecticut",
        "DC": "District of Columbia", "FL": "Florida", "GA": "Georgia", "IA": "Iowa", "ID": "Idaho", "IL": "Illinois",
        "IN": "Indiana", "KY": "Kentucky", "LA": "Louisiana", "MA": "Massachusetts", "MD": "Maryland", "ME": "Maine",
        "MI": "Michigan", "MN": "Minnesota", "MO": "Missouri", "MT": "Montana", "NC": "North Carolina", "ND": "North Dakota",
        "NE": "Nebraska", "NJ": "New Jersey", "NV": "Nevada", "NY": "New York", "OH": "Ohio", "OK": "Oklahoma",
        "OR": "Oregon", "PA": "Pennsylvania", "PR": "Puerto Rico", "RI": "Rhode Island", "SC": "South Carolina",
        "SD": "South Dakota", "TN": "Tennessee", "TX": "Texas", "UT": "Utah", "VA": "Virginia", "VT": "Vermont",
        "WA": "Washington State", "WI": "Wisconsin",
    ]
}
