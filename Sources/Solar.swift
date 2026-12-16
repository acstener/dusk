import Foundation

enum Solar {
    /// Sun elevation in degrees (low-precision almanac, ~0.01° accuracy).
    static func elevation(at date: Date, lat: Double, lon: Double) -> Double {
        let rad = Double.pi / 180
        let n = date.timeIntervalSince1970 / 86400 + 2440587.5 - 2451545.0
        let L = (280.460 + 0.9856474 * n).truncatingRemainder(dividingBy: 360)
        let g = (357.528 + 0.9856003 * n).truncatingRemainder(dividingBy: 360) * rad
        let lambda = (L + 1.915 * sin(g) + 0.020 * sin(2 * g)) * rad
        let eps = (23.439 - 0.0000004 * n) * rad
        let ra = atan2(cos(eps) * sin(lambda), cos(lambda)) / rad
        let dec = asin(sin(eps) * sin(lambda))
        var gmst = (18.697374558 + 24.06570982441908 * n).truncatingRemainder(dividingBy: 24)
        if gmst < 0 { gmst += 24 }
        let h = (gmst * 15 + lon - ra) * rad
        let phi = lat * rad
        return asin(sin(phi) * sin(dec) + cos(phi) * cos(dec) * cos(h)) / rad
    }

    /// Sunrise and sunset for the local calendar day containing `date`.
    static func sunTimes(on date: Date, lat: Double, lon: Double) -> (rise: Date?, set: Date?) {
        crossings(of: -0.833, on: date, lat: lat, lon: lon)
    }

    static func crossings(of horizon: Double, on date: Date, lat: Double, lon: Double) -> (rise: Date?, set: Date?) {
        let start = Calendar.current.startOfDay(for: date)
        let f = { (t: Date) in elevation(at: t, lat: lat, lon: lon) - horizon }
        var rise: Date?, set: Date?
        var t = start, prev = f(start)
        while t < start + 86400 {
            let next = t + 300
            let v = f(next)
            if prev < 0, v >= 0, rise == nil { rise = refine(t, next, f) }
            if prev >= 0, v < 0, set == nil { set = refine(t, next, f) }
            prev = v; t = next
        }
        return (rise, set)
    }

    private static func refine(_ a: Date, _ b: Date, _ f: (Date) -> Double) -> Date {
        var lo = a, hi = b
        let rising = f(a) < 0
        for _ in 0..<20 {
            let mid = lo + hi.timeIntervalSince(lo) / 2
            if (f(mid) < 0) == rising { lo = mid } else { hi = mid }
        }
        return lo
    }

    /// Best-guess coordinates from the system time zone (no permission needed).
    static func timeZoneLocation() -> (lat: Double, lon: Double, name: String)? {
        let id = TimeZone.current.identifier
        guard let text = try? String(contentsOfFile: "/usr/share/zoneinfo/zone.tab", encoding: .utf8) else { return nil }
        for line in text.split(separator: "\n") where !line.hasPrefix("#") {
            let cols = line.split(separator: "\t")
            guard cols.count >= 3, cols[2] == id else { continue }
            guard let (lat, lon) = parseISO6709(String(cols[1])) else { return nil }
            let city = id.split(separator: "/").last.map { $0.replacingOccurrences(of: "_", with: " ") } ?? id
            return (lat, lon, city)
        }
        return nil
    }

    private static func parseISO6709(_ s: String) -> (Double, Double)? {
        // ±DDMM±DDDMM or ±DDMMSS±DDDMMSS
        guard let split = s.dropFirst().firstIndex(where: { $0 == "+" || $0 == "-" }) else { return nil }
        func parse(_ p: Substring, degDigits: Int) -> Double? {
            let sign: Double = p.first == "-" ? -1 : 1
            let d = Array(p.dropFirst())
            guard d.count >= degDigits + 2 else { return nil }
            let deg = Double(String(d[0..<degDigits])) ?? 0
            let min = Double(String(d[degDigits..<degDigits + 2])) ?? 0
            let sec = d.count >= degDigits + 4 ? Double(String(d[degDigits + 2..<degDigits + 4])) ?? 0 : 0
            return sign * (deg + min / 60 + sec / 3600)
        }
        guard let lat = parse(s[s.startIndex..<split], degDigits: 2),
              let lon = parse(s[split...], degDigits: 3) else { return nil }
        return (lat, lon)
    }
}

/// A "look" reshapes the blackbody curve: per-channel exponents on the green and
/// blue multipliers. Higher = that channel is cut harder as it gets warmer.
enum Look: String, CaseIterable, Identifiable {
    case natural, rich, golden, amber, rose, fire
    var id: String { rawValue }
    var name: String {
        switch self {
        case .natural: "Natural"; case .rich: "Rich"; case .golden: "Golden"; case .amber: "Amber"; case .rose: "Rosé"; case .fire: "Fire"
        }
    }
    var blurb: String {
        switch self {
        case .natural: "True blackbody light"
        case .rich: "Deeper, f.lux-style warmth"
        case .golden: "Honey yellow, blue cut hard"
        case .amber: "Low orange glow"
        case .rose: "Soft pink sunset"
        case .fire: "Deep red firelight"
        }
    }
    var exponents: (g: Double, b: Double) {
        switch self {
        case .natural: (1.0, 1.0)
        case .rich: (1.25, 1.5)
        case .golden: (0.75, 1.7)
        case .amber: (1.7, 2.3)
        case .rose: (1.7, 1.05)
        case .fire: (2.2, 3.0)
        }
    }
}

enum Kelvin {
    static func rgb(_ k: Double, look: Look) -> (r: Double, g: Double, b: Double) {
        let c = rgb(k), e = look.exponents
        return (c.r, pow(c.g, e.g), pow(c.b, e.b))
    }

    /// Channel multipliers for a colour temperature, normalised so 6500K = (1,1,1).
    static func rgb(_ k: Double) -> (r: Double, g: Double, b: Double) {
        func raw(_ k: Double) -> (Double, Double, Double) {
            let t = k / 100
            let r = t <= 66 ? 255 : 329.698727446 * pow(t - 60, -0.1332047592)
            let g = t <= 66 ? 99.4708025861 * log(t) - 161.1195681661 : 288.1221695283 * pow(t - 60, -0.0755148492)
            let b = t >= 66 ? 255 : (t <= 19 ? 0 : 138.5177312231 * log(t - 10) - 305.0447927307)
            return (max(0, r), max(0, g), max(0, b))
        }
        let w = raw(6500), c = raw(k)
        return (min(1, c.0 / w.0), min(1, c.1 / w.1), min(1, c.2 / w.2))
    }

    /// Slider position 0…1 ↔ Kelvin, spaced in mireds so the warm end gets room.
    static let warmest = 1000.0, coolest = 6500.0
    static func fromSlider(_ s: Double) -> Double {
        let hot = 1e6 / warmest, cold = 1e6 / coolest
        return 1e6 / (hot - s * (hot - cold))
    }
    static func toSlider(_ k: Double) -> Double {
        let hot = 1e6 / warmest, cold = 1e6 / coolest
        return (hot - 1e6 / k) / (hot - cold)
    }

    static func label(_ k: Double) -> String {
        switch k {
        case ..<1400: return "Fire"
        case ..<1700: return "Ember"
        case ..<2100: return "Candle"
        case ..<2500: return "Warm incandescent"
        case ..<3000: return "Incandescent"
        case ..<3800: return "Halogen"
        case ..<4700: return "Fluorescent"
        case ..<6000: return "Soft daylight"
        default: return "Daylight"
        }
    }
}
