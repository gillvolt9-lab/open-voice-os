import Foundation

public struct SearchResult: Equatable, Sendable {
    public var title: String
    public var url: String
    public var snippet: String

    public init(title: String, url: String, snippet: String) {
        self.title = title
        self.url = url
        self.snippet = snippet
    }
}

/// Documented search APIs only. Wikipedia needs no key; the others are the user's choice.
public struct WebSearch: Sendable {
    public enum Engine: String, Codable, CaseIterable, Sendable {
        case wikipedia, searxng, brave, tavily

        public var title: String {
            switch self {
            case .wikipedia: "Wikipedia (no key)"
            case .searxng: "SearXNG (your server)"
            case .brave: "Brave Search (your key)"
            case .tavily: "Tavily (your key)"
            }
        }

        public var requiresKey: Bool { self == .brave || self == .tavily }
    }

    private let engine: Engine
    private let key: String
    private let base: URL

    public init(engine: Engine, key: String = "", address: String = "") throws {
        if engine.requiresKey, key.isEmpty { throw ChatError("Add your \(engine.title) key in Settings.") }
        let text = switch engine {
        case .wikipedia: "https://en.wikipedia.org/w/api.php"
        case .searxng: address
        case .brave: "https://api.search.brave.com/res/v1/web/search"
        case .tavily: "https://api.tavily.com/search"
        }
        guard let url = URL(string: text), url.host() != nil, ["http", "https"].contains(url.scheme) else {
            throw ChatError("Enter your SearXNG server address in Settings.")
        }
        self.engine = engine
        self.key = key
        base = url
    }

    public func request(_ query: String) throws -> URLRequest {
        var url = engine == .searxng ? base.appending(path: "search") : base
        let items: [URLQueryItem] = switch engine {
        case .wikipedia:
            [("action", "query"), ("format", "json"), ("generator", "search"), ("gsrsearch", query),
             ("gsrlimit", "4"), ("prop", "extracts"), ("exintro", "1"), ("explaintext", "1"), ("exlimit", "4")]
                .map { URLQueryItem(name: $0.0, value: $0.1) }
        case .searxng: [URLQueryItem(name: "q", value: query), URLQueryItem(name: "format", value: "json")]
        case .brave: [URLQueryItem(name: "q", value: query), URLQueryItem(name: "count", value: "5")]
        case .tavily: []
        }
        if !items.isEmpty { url.append(queryItems: items) }
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.setValue("open-voice-os/0.2 (https://github.com/gillvolt9-lab/open-voice-os)", forHTTPHeaderField: "User-Agent")
        if engine == .brave { request.setValue(key, forHTTPHeaderField: "X-Subscription-Token") }
        if engine == .tavily {
            request.httpMethod = "POST"
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: ["query": query, "max_results": 5])
        }
        return request
    }

    public func search(_ query: String) async throws -> [SearchResult] {
        let (data, status) = try await HTTP.send(request(query))
        guard status == 200 else { throw ChatError("The search service answered with status \(status).") }
        return try parse(data)
    }

    func parse(_ data: Data) throws -> [SearchResult] {
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { throw ChatError("The search service sent something unreadable.") }
        if engine == .wikipedia {
            let pages = (object["query"] as? [String: Any])?["pages"] as? [String: [String: Any]] ?? [:]
            return pages.values.sorted { ($0["index"] as? Int ?? 0) < ($1["index"] as? Int ?? 0) }.compactMap { page in
                guard let title = page["title"] as? String else { return nil }
                let slug = title.replacingOccurrences(of: " ", with: "_")
                    .addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? ""
                return SearchResult(title: title, url: "https://en.wikipedia.org/wiki/\(slug)",
                                    snippet: String((page["extract"] as? String ?? "").prefix(500)))
            }
        }
        let list = engine == .brave ? (object["web"] as? [String: Any])?["results"] : object["results"]
        return (list as? [[String: Any]] ?? []).prefix(5).compactMap { item in
            guard let title = item["title"] as? String, let url = item["url"] as? String else { return nil }
            let snippet = item[engine == .brave ? "description" : "content"] as? String ?? ""
            return SearchResult(title: title, url: url, snippet: String(snippet.prefix(500)))
        }
    }
}

/// Forecasts from open-meteo.com, which needs no key (free for non-commercial use).
public enum Weather {
    public static let credit = "Weather data: Open-Meteo.com"

    public struct Place: Sendable {
        public let name: String
        let latitude: Double
        let longitude: Double
    }

    public static func report(for query: String) async throws -> String {
        var lookup = URLComponents(string: "https://geocoding-api.open-meteo.com/v1/search")
        lookup?.queryItems = [URLQueryItem(name: "name", value: query), URLQueryItem(name: "count", value: "1")]
        guard let lookupURL = lookup?.url else { throw ChatError("I couldn't read that place name.") }
        let found = try place(from: try await HTTP.send(URLRequest(url: lookupURL, timeoutInterval: 20)).0)
        var forecast = URLComponents(string: "https://api.open-meteo.com/v1/forecast")
        forecast?.queryItems = [
            ("latitude", "\(found.latitude)"), ("longitude", "\(found.longitude)"),
            ("current", "temperature_2m,weather_code"), ("forecast_days", "3"), ("timezone", "auto"),
            ("daily", "weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max"),
        ].map { URLQueryItem(name: $0.0, value: $0.1) }
        guard let url = forecast?.url else { throw ChatError("The forecast address was invalid.") }
        return try summary(of: try await HTTP.send(URLRequest(url: url, timeoutInterval: 20)).0, for: found.name)
    }

    static func place(from data: Data) throws -> Place {
        let object = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        guard let first = (object?["results"] as? [[String: Any]])?.first, let name = first["name"] as? String,
              let latitude = first["latitude"] as? Double, let longitude = first["longitude"] as? Double
        else { throw ChatError("I couldn't find that place.") }
        let country = (first["country"] as? String).map { ", \($0)" } ?? ""
        return Place(name: name + country, latitude: latitude, longitude: longitude)
    }

    static func summary(of data: Data, for name: String) throws -> String {
        let object = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        guard let current = object?["current"] as? [String: Any],
              let now = (current["temperature_2m"] as? NSNumber)?.doubleValue,
              let daily = object?["daily"] as? [String: Any], let days = daily["time"] as? [String]
        else { throw ChatError("The forecast was unreadable.") }
        func number(_ key: String, _ index: Int) -> Int {
            let list = daily[key] as? [NSNumber] ?? []
            return index < list.count ? Int(list[index].doubleValue.rounded()) : 0
        }
        let lines = days.enumerated().map { index, day in
            "\(day): \(number("temperature_2m_min", index)) to \(number("temperature_2m_max", index))°C, "
                + "\(sky(number("weather_code", index))), \(number("precipitation_probability_max", index))% rain or snow"
        }
        let code = (current["weather_code"] as? NSNumber)?.intValue ?? 0
        return (["\(name): \(Int(now.rounded()))°C, \(sky(code)) now."] + lines + [credit]).joined(separator: "\n")
    }

    /// WMO weather codes.
    private static func sky(_ code: Int) -> String {
        switch code {
        case 0: "clear"
        case 1, 2: "partly cloudy"
        case 3: "overcast"
        case 45, 48: "fog"
        case 51...57: "drizzle"
        case 61...67, 80...82: "rain"
        case 71...77, 85, 86: "snow"
        case 95...99: "thunderstorms"
        default: "mixed"
        }
    }
}
