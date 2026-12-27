import CoreLocation

/// Where each airport in `Airports.all` is, for the explore map and for "airports within
/// 100 miles". Positions are the airports' published reference points (aviationweather.gov
/// airport data, December 2026), good to well under a kilometre.
enum AirportCoordinates {
    /// Code, latitude, longitude in degrees. One row per airport in `Airports.all`, same order.
    private static let rows: [(code: String, latitude: Double, longitude: Double)] = [
        ("AGU", 21.7017, -102.318),
        ("ANU", 17.1359, -61.7942),
        ("ATL", 33.6367, -84.4279),
        ("AUA", 12.5012, -70.0128),
        ("AUS", 30.1945, -97.6699),
        ("BDL", 41.939, -72.6843),
        ("BHM", 33.5639, -86.7523),
        ("BJX", 20.9923, -101.4799),
        ("BNA", 36.1245, -86.6782),
        ("BOI", 43.5644, -116.2229),
        ("BOS", 42.3629, -71.0064),
        ("BQN", 18.4949, -67.1294),
        ("BTV", 44.472, -73.1533),
        ("BUF", 42.9404, -78.7306),
        ("BUR", 34.2007, -118.3587),
        ("BWI", 39.1757, -76.669),
        ("BZN", 45.7772, -111.1503),
        ("CHS", 32.8986, -80.0405),
        ("CID", 41.8847, -91.7108),
        ("CLE", 41.4094, -81.8547),
        ("CLT", 35.2132, -80.9514),
        ("CMH", 39.9969, -82.8922),
        ("CUL", 24.7658, -107.4746),
        ("CUN", 21.0402, -86.8716),
        ("CVG", 39.0488, -84.6678),
        ("DCA", 38.8514, -77.0377),
        ("DEN", 39.8617, -104.6732),
        ("DFW", 32.8972, -97.0377),
        ("DSM", 41.534, -93.6631),
        ("DTW", 42.2124, -83.3534),
        ("ELP", 31.8073, -106.3764),
        ("EWR", 40.6925, -74.1687),
        ("FAR", 46.9206, -96.8158),
        ("FLL", 26.0717, -80.1497),
        ("FSD", 43.582, -96.7419),
        ("GDL", 20.5197, -103.3059),
        ("GRR", 42.8808, -85.5228),
        ("GSP", 34.8957, -82.2189),
        ("GUA", 14.5867, -90.5267),
        ("HRL", 26.2266, -97.6553),
        ("IAD", 38.9475, -77.4599),
        ("IAH", 29.9844, -95.3414),
        ("IND", 39.7173, -86.2946),
        ("ISP", 40.7961, -73.1007),
        ("JAX", 30.494, -81.6878),
        ("JFK", 40.6399, -73.7787),
        ("KIN", 17.9345, -76.7842),
        ("LAS", 36.08, -115.1522),
        ("LAX", 33.9425, -118.408),
        ("LGA", 40.7772, -73.8726),
        ("LIR", 10.5946, -85.5414),
        ("LIT", 34.7294, -92.2248),
        ("MBJ", 18.5021, -77.9171),
        ("MCI", 39.2976, -94.7139),
        ("MCO", 28.4294, -81.309),
        ("MDT", 40.1932, -76.7626),
        ("MDW", 41.7856, -87.7527),
        ("MEM", 35.0424, -89.9767),
        ("MEX", 19.4355, -99.0749),
        ("MFE", 26.1758, -98.2386),
        ("MIA", 25.7954, -80.2901),
        ("MKE", 42.9469, -87.8971),
        ("MLM", 19.8477, -101.0288),
        ("MSN", 43.1399, -89.3375),
        ("MSO", 46.9163, -114.0906),
        ("MSP", 44.882, -93.2218),
        ("MSY", 29.9933, -90.259),
        ("MYR", 33.6797, -78.9283),
        ("NAS", 25.0391, -77.4664),
        ("OAK", 37.7213, -122.2212),
        ("OKC", 35.3931, -97.6008),
        ("OMA", 41.3032, -95.8941),
        ("ONT", 34.056, -117.6012),
        ("ORD", 41.9769, -87.9081),
        ("ORF", 36.8946, -76.2012),
        ("PBC", 19.164, -98.3718),
        ("PBI", 26.6832, -80.0956),
        ("PDX", 45.5887, -122.5969),
        ("PHL", 39.8721, -75.2407),
        ("PHX", 33.4343, -112.0116),
        ("PIT", 40.4914, -80.2327),
        ("PNS", 30.4734, -87.1866),
        ("PSE", 18.0088, -66.5645),
        ("PSP", 33.8297, -116.5067),
        ("PUJ", 18.5679, -68.3682),
        ("PVD", 41.7223, -71.4277),
        ("PVR", 20.6813, -105.2522),
        ("PWM", 43.6456, -70.3086),
        ("QRO", 20.6173, -100.1839),
        ("RDU", 35.8776, -78.7875),
        ("RIC", 37.5052, -77.3197),
        ("RNO", 39.4991, -119.7681),
        ("RSW", 26.5362, -81.7552),
        ("SAL", 13.4409, -89.0567),
        ("SAN", 32.7336, -117.1897),
        ("SAP", 15.452, -87.9245),
        ("SAT", 29.534, -98.4691),
        ("SAV", 32.1276, -81.2021),
        ("SDF", 38.1741, -85.7365),
        ("SDQ", 18.4299, -69.671),
        ("SEA", 47.4499, -122.3118),
        ("SFO", 37.6188, -122.3754),
        ("SJC", 37.363, -121.9286),
        ("SJD", 23.1497, -109.7204),
        ("SJO", 9.9934, -84.2105),
        ("SJU", 18.4394, -66.0021),
        ("SLC", 40.7884, -111.9778),
        ("SLP", 22.2575, -100.9328),
        ("SMF", 38.6954, -121.5908),
        ("SNA", 33.6757, -117.8682),
        ("SRQ", 27.3954, -82.5544),
        ("STL", 38.7487, -90.37),
        ("STT", 18.3373, -64.9733),
        ("STX", 17.7015, -64.802),
        ("SXM", 18.0409, -63.109),
        ("SYR", 43.1112, -76.1063),
        ("TPA", 27.9755, -82.5332),
        ("TTN", 40.2767, -74.8135),
        ("TUL", 36.1984, -95.8881),
        ("TUS", 32.1171, -110.9415),
        ("TYS", 35.8111, -83.9941),
        ("VPS", 30.4832, -86.526),
        ("XNA", 36.2816, -94.3078),
        ("ZCL", 22.9005, -102.6841),
        // Not in `Airports.all` yet: West Palm Beach's code changed from PBI to DJT in
        // August 2026, so search results may carry either. Same airport, same position.
        ("DJT", 26.6832, -80.0956),
    ]

    private static let byCode: [String: CLLocationCoordinate2D] = {
        let table = Dictionary(uniqueKeysWithValues: rows.map {
            ($0.code, CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude))
        })
        #if DEBUG
        let missing = Airports.all.map(\.code).filter { table[$0] == nil }
        assert(missing.isEmpty, "AirportCoordinates has no position for: \(missing.joined(separator: ", "))")
        #endif
        return table
    }()

    /// Nil for a code that isn't in the table, such as one typed in by hand.
    static func coordinate(for code: String) -> CLLocationCoordinate2D? {
        byCode[code]
    }

    /// Great-circle distance in statute miles.
    static func miles(from start: CLLocationCoordinate2D, to end: CLLocationCoordinate2D) -> Double {
        let earthRadiusMiles = 3958.7613
        let startLatitude = start.latitude * .pi / 180
        let endLatitude = end.latitude * .pi / 180
        let latitudeChange = endLatitude - startLatitude
        let longitudeChange = (end.longitude - start.longitude) * .pi / 180
        let haversine = sin(latitudeChange / 2) * sin(latitudeChange / 2)
            + cos(startLatitude) * cos(endLatitude) * sin(longitudeChange / 2) * sin(longitudeChange / 2)
        return 2 * earthRadiusMiles * asin(min(1, haversine.squareRoot()))
    }

    /// Great-circle distance in statute miles between two airports, or nil when either is unknown.
    static func miles(from origin: String, to destination: String) -> Double? {
        guard let start = byCode[origin], let end = byCode[destination] else { return nil }
        return miles(from: start, to: end)
    }

    /// Other airports in `Airports.all` no farther than `miles` from `code`, nearest first.
    static func codes(within miles: Double, of code: String) -> [String] {
        guard let center = byCode[code] else { return [] }
        return Airports.all
            .compactMap { airport -> (code: String, miles: Double)? in
                guard airport.code != code, let position = byCode[airport.code] else { return nil }
                let distance = self.miles(from: center, to: position)
                return distance <= miles ? (airport.code, distance) : nil
            }
            .sorted { $0.miles < $1.miles }
            .map(\.code)
    }
}
