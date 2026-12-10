import CoreLocation
import Foundation

/// A one-tap destination on the main screen (常用地點). The address is turned into coordinates the first
/// time it is used and cached until the address is edited.
struct QuickPlace: Codable, Identifiable, Equatable {
    var id: String
    var name: String
    var address: String {
        didSet { if address != oldValue { latitude = nil; longitude = nil } }
    }
    var latitude: Double?
    var longitude: Double?

    init(id: String, name: String, address: String) {
        self.id = id; self.name = name; self.address = address
    }
}

/// 常用地點 (three fixed slots, editable in Settings) and the last three destinations used.
final class QuickPlaces: ObservableObject {
    static let defaults: [QuickPlace] = [
        QuickPlace(id: "taichung", name: "台中", address: "台中市大容東街88號"),
        QuickPlace(id: "zhubei", name: "竹北", address: "新竹縣竹北市十興里莊敬六街29號"),
        QuickPlace(id: "office", name: "公司", address: "新竹縣湖口鄉光復北路39號"),
    ]
    static let maxRecents = 3

    @Published var places: [QuickPlace] { didSet { save(places, Keys.places) } }
    @Published private(set) var recents: [Destination] { didSet { save(recents, Keys.recents) } }

    private enum Keys {
        static let places = "quick.places"
        static let recents = "quick.recents"
    }

    init() {
        places = Self.load([QuickPlace].self, Keys.places) ?? Self.defaults
        recents = Self.load([Destination].self, Keys.recents) ?? []
    }

    func resetPlaces() { places = Self.defaults }

    /// Remember a destination the user searched for (newest first, no duplicates, at most three).
    func addRecent(_ d: Destination) {
        var list = recents.filter { !Self.samePlace($0, d) }
        list.insert(d, at: 0)
        recents = Array(list.prefix(Self.maxRecents))
    }

    func clearRecents() { recents = [] }

    /// Coordinates for a quick place: cached, else Apple geocoding, else Google Places (when a key is set).
    func resolve(_ place: QuickPlace, google: GooglePlacesClient?, near: CLLocationCoordinate2D?) async throws -> Destination {
        if let lat = place.latitude, let lon = place.longitude {
            return Destination(name: place.name, address: place.address, latitude: lat, longitude: lon)
        }
        let address = place.address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !address.isEmpty else { throw GoogleLinkResolver.Failure("「\(place.name)」還沒設定地址（設定 → 常用地點）") }

        var coordinate: CLLocationCoordinate2D?
        if let client = google {
            // Google knows Taiwanese street numbers better than Apple's geocoder.
            if let first = try? await client.autocomplete(address, sessionToken: UUID().uuidString, near: near).first,
               let d = try? await client.details(first.placeId, sessionToken: nil) {
                coordinate = CLLocationCoordinate2D(latitude: d.latitude, longitude: d.longitude)
            }
        }
        if coordinate == nil {
            let marks = try? await CLGeocoder().geocodeAddressString(address, in: nil, preferredLocale: Locale(identifier: "zh_TW"))
            coordinate = marks?.first?.location?.coordinate
        }
        guard let c = coordinate else { throw GoogleLinkResolver.Failure("找不到「\(place.name)」的地址：\(address)") }

        await MainActor.run {
            if let i = places.firstIndex(where: { $0.id == place.id && $0.address == place.address }) {
                places[i].latitude = c.latitude
                places[i].longitude = c.longitude
            }
        }
        return Destination(name: place.name, address: address, latitude: c.latitude, longitude: c.longitude)
    }

    private static func samePlace(_ a: Destination, _ b: Destination) -> Bool {
        a.name == b.name || (abs(a.latitude - b.latitude) < 0.0002 && abs(a.longitude - b.longitude) < 0.0002)
    }

    private func save<T: Encodable>(_ value: T, _ key: String) {
        if let data = try? JSONEncoder().encode(value) { UserDefaults.standard.set(data, forKey: key) }
    }

    private static func load<T: Decodable>(_ type: T.Type, _ key: String) -> T? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }
}
