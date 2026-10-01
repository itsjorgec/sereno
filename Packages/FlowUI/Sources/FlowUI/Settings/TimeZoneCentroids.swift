// TimeZoneCentroids — "Prefill from time zone": a small zone → city-centroid table (PLAN 6.10, Jorge's decision
// 2026-09-30). Approximate on purpose: the pane labels it so and the user adjusts.

import Foundation

enum TimeZoneCentroids {
    struct Centroid: Sendable, Hashable {
        var city: String
        var latitude: Double
        var longitude: Double
    }

    static func centroid(for identifier: String) -> Centroid? {
        table[identifier]
    }

    static func centroid(for zone: TimeZone = .current) -> Centroid? {
        centroid(for: zone.identifier)
    }

    private static func c(_ city: String, _ lat: Double, _ lon: Double) -> Centroid {
        Centroid(city: city, latitude: lat, longitude: lon)
    }

    static let table: [String: Centroid] = [
        "America/New_York": c("New York", 40.7128, -74.0060),
        "America/Detroit": c("Detroit", 42.3314, -83.0458),
        "America/Toronto": c("Toronto", 43.6532, -79.3832),
        "America/Chicago": c("Chicago", 41.8781, -87.6298),
        "America/Winnipeg": c("Winnipeg", 49.8951, -97.1384),
        "America/Mexico_City": c("Mexico City", 19.4326, -99.1332),
        "America/Denver": c("Denver", 39.7392, -104.9903),
        "America/Edmonton": c("Edmonton", 53.5461, -113.4938),
        "America/Phoenix": c("Phoenix", 33.4484, -112.0740),
        "America/Los_Angeles": c("Los Angeles", 34.0522, -118.2437),
        "America/Vancouver": c("Vancouver", 49.2827, -123.1207),
        "America/Anchorage": c("Anchorage", 61.2181, -149.9003),
        "Pacific/Honolulu": c("Honolulu", 21.3069, -157.8583),
        "America/Halifax": c("Halifax", 44.6488, -63.5752),
        "America/St_Johns": c("St. John's", 47.5615, -52.7126),
        "America/Bogota": c("Bogotá", 4.7110, -74.0721),
        "America/Lima": c("Lima", -12.0464, -77.0428),
        "America/Santiago": c("Santiago", -33.4489, -70.6693),
        "America/Argentina/Buenos_Aires": c("Buenos Aires", -34.6037, -58.3816),
        "America/Sao_Paulo": c("São Paulo", -23.5505, -46.6333),
        "America/Caracas": c("Caracas", 10.4806, -66.9036),
        "America/Puerto_Rico": c("San Juan", 18.4655, -66.1057),
        "Europe/London": c("London", 51.5074, -0.1278),
        "Europe/Dublin": c("Dublin", 53.3498, -6.2603),
        "Europe/Lisbon": c("Lisbon", 38.7223, -9.1393),
        "Europe/Paris": c("Paris", 48.8566, 2.3522),
        "Europe/Madrid": c("Madrid", 40.4168, -3.7038),
        "Europe/Berlin": c("Berlin", 52.5200, 13.4050),
        "Europe/Amsterdam": c("Amsterdam", 52.3676, 4.9041),
        "Europe/Brussels": c("Brussels", 50.8503, 4.3517),
        "Europe/Zurich": c("Zurich", 47.3769, 8.5417),
        "Europe/Rome": c("Rome", 41.9028, 12.4964),
        "Europe/Vienna": c("Vienna", 48.2082, 16.3738),
        "Europe/Stockholm": c("Stockholm", 59.3293, 18.0686),
        "Europe/Oslo": c("Oslo", 59.9139, 10.7522),
        "Europe/Copenhagen": c("Copenhagen", 55.6761, 12.5683),
        "Europe/Warsaw": c("Warsaw", 52.2297, 21.0122),
        "Europe/Prague": c("Prague", 50.0755, 14.4378),
        "Europe/Athens": c("Athens", 37.9838, 23.7275),
        "Europe/Helsinki": c("Helsinki", 60.1699, 24.9384),
        "Europe/Kyiv": c("Kyiv", 50.4501, 30.5234),
        "Europe/Istanbul": c("Istanbul", 41.0082, 28.9784),
        "Europe/Moscow": c("Moscow", 55.7558, 37.6173),
        "Africa/Cairo": c("Cairo", 30.0444, 31.2357),
        "Africa/Johannesburg": c("Johannesburg", -26.2041, 28.0473),
        "Africa/Lagos": c("Lagos", 6.5244, 3.3792),
        "Africa/Nairobi": c("Nairobi", -1.2921, 36.8219),
        "Asia/Jerusalem": c("Jerusalem", 31.7683, 35.2137),
        "Asia/Dubai": c("Dubai", 25.2048, 55.2708),
        "Asia/Karachi": c("Karachi", 24.8607, 67.0011),
        "Asia/Kolkata": c("Kolkata", 22.5726, 88.3639),
        "Asia/Dhaka": c("Dhaka", 23.8103, 90.4125),
        "Asia/Bangkok": c("Bangkok", 13.7563, 100.5018),
        "Asia/Jakarta": c("Jakarta", -6.2088, 106.8456),
        "Asia/Singapore": c("Singapore", 1.3521, 103.8198),
        "Asia/Hong_Kong": c("Hong Kong", 22.3193, 114.1694),
        "Asia/Shanghai": c("Shanghai", 31.2304, 121.4737),
        "Asia/Manila": c("Manila", 14.5995, 120.9842),
        "Asia/Seoul": c("Seoul", 37.5665, 126.9780),
        "Asia/Tokyo": c("Tokyo", 35.6762, 139.6503),
        "Australia/Perth": c("Perth", -31.9505, 115.8605),
        "Australia/Sydney": c("Sydney", -33.8688, 151.2093),
        "Australia/Melbourne": c("Melbourne", -37.8136, 144.9631),
        "Australia/Brisbane": c("Brisbane", -27.4698, 153.0251),
        "Pacific/Auckland": c("Auckland", -36.8485, 174.7633),
    ]
}
