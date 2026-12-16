import CoreLocation
import Foundation

struct Conditions {
    let temperature: Double
    let high: Double
    let low: Double
    let humidity: Int
    let wind: Double
    let code: Int
    let isDay: Bool

    var symbol: String {
        switch code {
        case 0: return isDay ? "sun.max.fill" : "moon.stars.fill"
        case 1, 2: return isDay ? "cloud.sun.fill" : "cloud.moon.fill"
        case 3: return "cloud.fill"
        case 45, 48: return "cloud.fog.fill"
        case 51...57: return "cloud.drizzle.fill"
        case 61...67: return "cloud.rain.fill"
        case 71...77, 85, 86: return "cloud.snow.fill"
        case 80...82: return "cloud.heavyrain.fill"
        case 95...99: return "cloud.bolt.rain.fill"
        default: return "cloud.fill"
        }
    }

    var text: String {
        switch code {
        case 0: return L("Sereno", "Clear sky")
        case 1, 2: return L("Poco nuvoloso", "Partly cloudy")
        case 3: return L("Coperto", "Overcast")
        case 45, 48: return L("Nebbia", "Fog")
        case 51...57: return L("Pioviggine", "Drizzle")
        case 61...67, 80...82: return L("Pioggia", "Rain")
        case 71...77, 85, 86: return L("Neve", "Snow")
        case 95...99: return L("Temporale", "Thunderstorm")
        default: return ""
        }
    }
}

/// Current weather from Open-Meteo, which needs no API key. Only the city name set in Settings leaves the Mac.
@MainActor
final class Weather: ObservableObject {
    @Published private(set) var now: Conditions?
    @Published private(set) var place = ""
    @Published private(set) var problem: String?
    private let settings: Settings
    private var lastRead = Date.distantPast
    private var located: (city: String, latitude: Double, longitude: Double)?

    init(settings: Settings) { self.settings = settings }

    private lazy var position = Position { [weak self] in self?.lastRead = .distantPast; self?.refresh() }

    /// A city typed in Settings wins; otherwise the Mac's location, and the time zone's city if location is refused.
    func refresh() {
        var city = settings.city.trimmingCharacters(in: .whitespaces)
        if city.isEmpty, let here = position.current() {
            guard Date().timeIntervalSince(lastRead) > 900 || located?.city != here.key else { return }
            lastRead = Date()
            located = (here.key, here.latitude, here.longitude)
            place = here.name
            Task { await read(here.key) }
            return
        }
        if city.isEmpty { city = TimeZone.current.identifier.split(separator: "/").last.map { $0.replacingOccurrences(of: "_", with: " ") } ?? "" }
        guard !city.isEmpty else { now = nil; return }
        // Every 15 minutes, or at once when the city changed.
        guard Date().timeIntervalSince(lastRead) > 900 || located?.city != city else { return }
        lastRead = Date()
        Task { await read(city) }
    }

    private func read(_ city: String) async {
        if located?.city != city {
            var search = URLComponents(string: "https://geocoding-api.open-meteo.com/v1/search")!
            search.queryItems = [.init(name: "name", value: city), .init(name: "count", value: "1"),
                                 .init(name: "language", value: isItalian ? "it" : "en")]
            guard let root = await json(search.url!), let first = (root["results"] as? [[String: Any]])?.first,
                  let latitude = first["latitude"] as? Double, let longitude = first["longitude"] as? Double else {
                problem = L("Città non trovata: \(city)", "City not found: \(city)")
                now = nil
                return
            }
            located = (city, latitude, longitude)
            place = first["name"] as? String ?? city
        }
        guard let located else { return }
        var forecast = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
        forecast.queryItems = [
            .init(name: "latitude", value: "\(located.latitude)"), .init(name: "longitude", value: "\(located.longitude)"),
            .init(name: "current", value: "temperature_2m,relative_humidity_2m,weather_code,wind_speed_10m,is_day"),
            .init(name: "daily", value: "temperature_2m_max,temperature_2m_min"),
            .init(name: "timezone", value: "auto"), .init(name: "forecast_days", value: "1"),
        ]
        guard let root = await json(forecast.url!), let current = root["current"] as? [String: Any],
              let daily = root["daily"] as? [String: Any] else {
            problem = L("Meteo non disponibile", "Weather unavailable")
            return
        }
        func number(_ value: Any?) -> Double { (value as? NSNumber)?.doubleValue ?? 0 }
        now = Conditions(temperature: number(current["temperature_2m"]),
                         high: number((daily["temperature_2m_max"] as? [Any])?.first),
                         low: number((daily["temperature_2m_min"] as? [Any])?.first),
                         humidity: Int(number(current["relative_humidity_2m"])),
                         wind: number(current["wind_speed_10m"]),
                         code: Int(number(current["weather_code"])),
                         isDay: number(current["is_day"]) == 1)
        problem = nil
    }

    private func json(_ url: URL) async -> [String: Any]? {
        let result = await send(URLRequest(url: url))
        return result.status == 200 ? result.json as? [String: Any] : nil
    }
}

/// The Mac's approximate location, asked once and then kept up to date by Location Services.
@MainActor
final class Position: NSObject, CLLocationManagerDelegate {
    struct Here { let key: String; let latitude: Double; let longitude: Double; let name: String }
    private let manager = CLLocationManager()
    private var here: Here?
    private var started = false
    private let changed: () -> Void

    init(changed: @escaping () -> Void) {
        self.changed = changed
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyKilometer
        manager.distanceFilter = 2000
    }

    /// nil until a location arrives, or for good if access is refused.
    func current() -> Here? {
        if !started {
            started = true
            manager.requestWhenInUseAuthorization()
            manager.startUpdatingLocation()
        }
        return here
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last else { return }
        CLGeocoder().reverseGeocodeLocation(location) { marks, _ in
            let name = marks?.first.flatMap { $0.locality ?? $0.name } ?? L("Qui", "Here")
            let point = location.coordinate
            Task { @MainActor in
                // Rounded to about 1 km, so small moves keep the same reading.
                let key = String(format: "%.2f,%.2f", point.latitude, point.longitude)
                guard self.here?.key != key else { return }
                self.here = Here(key: key, latitude: point.latitude, longitude: point.longitude, name: name)
                self.changed()
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {}
}
