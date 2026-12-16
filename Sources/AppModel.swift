import AppKit
import ApplicationServices
import CoreLocation
import ServiceManagement
import SwiftUI

enum Phase { case day, dusk, night, dawn }

@MainActor
final class AppModel: NSObject, ObservableObject, CLLocationManagerDelegate {
    static let shared = AppModel()
    private let defaults = UserDefaults.standard

    // MARK: Settings
    @Published var brightness: Double { didSet { defaults.set(brightness, forKey: "brightness"); pushBrightness() } }
    @Published var nightKelvin: Double { didSet { defaults.set(nightKelvin, forKey: "nightKelvin"); refreshColor(animated: false) } }
    @Published var look: Look { didSet { defaults.set(look.rawValue, forKey: "look"); applyGamma() } }
    @Published var warmEnabled: Bool { didSet { defaults.set(warmEnabled, forKey: "warmEnabled"); refreshColor(animated: true) } }
    @Published var extraDim: Bool {
        didSet {
            guard extraDim != oldValue else { return }
            defaults.set(extraDim, forKey: "extraDim")
            // keep the monitor's hardware level where it is when the scale changes
            brightness = extraDim ? dimFloor + (1 - dimFloor) * brightness : max(0, (brightness - dimFloor) / (1 - dimFloor))
        }
    }
    @Published var pausedUntil: Date? { didSet { refreshColor(animated: true) } }
    @Published var launchAtLogin: Bool = SMAppService.mainApp.status == .enabled {
        didSet {
            guard launchAtLogin != (SMAppService.mainApp.status == .enabled) else { return }
            do { launchAtLogin ? try SMAppService.mainApp.register() : try SMAppService.mainApp.unregister() }
            catch { NSLog("Dusk: login item: \(error)") }
        }
    }

    // MARK: Live state
    @Published private(set) var currentKelvin: Double = 6500
    @Published private(set) var phase: Phase = .day
    @Published private(set) var sunrise: Date?
    @Published private(set) var sunset: Date?
    @Published private(set) var locationName = "—"
    @Published private(set) var hasAccessibility = false
    @Published private(set) var monitorName = "External display"
    @Published private(set) var hardwareBrightness = false
    @Published var previewNight = false { didSet { refreshColor(animated: true) } }

    private var lat: Double
    private var lon: Double
    private let dimFloor = 0.2
    private let gamma = Gamma()
    private var ddc: [CGDirectDisplayID: DDC] = [:]
    private let keyTap = KeyTap()
    private let hud = HUD()
    private var animTimer: Timer?
    private var locationManager: CLLocationManager?

    override init() {
        defaults.register(defaults: ["brightness": 0.6, "nightKelvin": 3400.0, "warmEnabled": true, "extraDim": true, "look": Look.rich.rawValue])
        look = Look(rawValue: defaults.string(forKey: "look") ?? "") ?? .rich
        brightness = defaults.double(forKey: "brightness")
        nightKelvin = defaults.double(forKey: "nightKelvin")
        warmEnabled = defaults.bool(forKey: "warmEnabled")
        extraDim = defaults.bool(forKey: "extraDim")
        if defaults.object(forKey: "lat") != nil {
            lat = defaults.double(forKey: "lat"); lon = defaults.double(forKey: "lon")
            locationName = defaults.string(forKey: "locationName") ?? "Your location"
        } else if let tz = Solar.timeZoneLocation() {
            lat = tz.lat; lon = tz.lon; locationName = tz.name
        } else {
            lat = 51.5; lon = -0.13; locationName = "London"
        }
        super.init()
    }

    func start() {
        gamma.captureOriginals()
        rescanDisplays()
        currentKelvin = targetKelvin()
        applyGamma()
        tick()

        // Sunset ramps take ~an hour, so a lazy 15 s tick (with slack so macOS can
        // coalesce wakeups) is plenty and costs next to nothing on battery.
        let t = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        t.tolerance = 5

        let ws = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
            ws.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.applyGamma(); self?.tick() }
            }
        }
        CGDisplayRegisterReconfigurationCallback({ _, flags, _ in
            guard !flags.contains(.beginConfigurationFlag) else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                MainActor.assumeIsolated { AppModel.shared.displaysChanged() }
            }
        }, nil)

        keyTap.shouldHandle = { [weak self] in
            MainActor.assumeIsolated { self?.targetDisplayIsExternal() ?? false }
        }
        keyTap.onPress = { [weak self] up, fine in
            MainActor.assumeIsolated { self?.step(up: up, fine: fine) }
        }
        setUpKeys(prompt: true)
    }

    func quit() {
        gamma.restore()
        NSApp.terminate(nil)
    }

    // MARK: Brightness

    private func step(up: Bool, fine: Bool) {
        let s = fine ? 1.0 / 64 : 1.0 / 16
        let next = ((brightness + (up ? s : -s)) / s).rounded() * s
        brightness = min(1, max(0, next))
        let screen = screenUnderMouse() ?? NSScreen.main
        if let screen { hud.show(level: brightness, extraDim: extraDim && brightness < dimFloor, on: screen) }
    }

    /// How far into the extra-dim zone we are: 1 = not dimming, 0 = darkest.
    private var dimDepth: Double { extraDim && brightness < dimFloor ? brightness / dimFloor : 1 }

    /// Hardware brightness 0–100.
    private var hwLevel: Int {
        guard extraDim else { return Int((brightness * 100).rounded()) }
        return Int((max(0, brightness - dimFloor) / (1 - dimFloor) * 100).rounded())
    }

    private func pushBrightness() {
        for d in ddc.values { d.setBrightness(hwLevel) }
        applyGamma()
    }

    private func softDim(for id: CGDirectDisplayID) -> Double {
        if CGDisplayIsBuiltin(id) != 0 { return 1 }
        if ddc[id] != nil { return 0.35 + 0.65 * dimDepth }
        return 0.25 + 0.75 * brightness // no DDC: dim in software
    }

    private func targetDisplayIsExternal() -> Bool {
        guard let id = screenUnderMouse().flatMap(displayID) else { return true }
        return CGDisplayIsBuiltin(id) == 0
    }

    private func screenUnderMouse() -> NSScreen? {
        let p = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(p, $0.frame, false) }
    }

    private func displayID(_ s: NSScreen) -> CGDirectDisplayID? {
        (s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }

    private func rescanDisplays() {
        ddc = DDC.discover()
        hardwareBrightness = !ddc.isEmpty
        let ext = NSScreen.screens.first { displayID($0).map { CGDisplayIsBuiltin($0) == 0 } ?? false }
        monitorName = ext?.localizedName ?? "External display"
    }

    private func displaysChanged() {
        gamma.captureOriginals()
        rescanDisplays()
        applyGamma()
    }

    // MARK: Keys / Accessibility

    func setUpKeys(prompt: Bool) {
        let opts = ["AXTrustedCheckOptionPrompt": prompt] as CFDictionary
        hasAccessibility = AXIsProcessTrustedWithOptions(opts)
        if hasAccessibility {
            _ = keyTap.start()
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in self?.setUpKeys(prompt: false) }
        }
    }

    func openAccessibilitySettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }

    // MARK: Colour

    var isPaused: Bool { pausedUntil.map { $0 > Date() } ?? false }

    func togglePause() { pausedUntil = isPaused ? nil : Date().addingTimeInterval(3600) }

    private func nightFraction(_ date: Date = Date()) -> Double {
        let e = Solar.elevation(at: date, lat: lat, lon: lon)
        return min(1, max(0, (3 - e) / 9)) // fully day above +3°, fully night below −6°
    }

    private func targetKelvin() -> Double {
        if !warmEnabled || isPaused { return 6500 }
        let f = previewNight ? 1 : nightFraction()
        let mired = (1e6 / 6500) * (1 - f) + (1e6 / nightKelvin) * f
        return 1e6 / mired
    }

    private func tick() {
        if let p = pausedUntil, p <= Date() { pausedUntil = nil }
        let now = Date()
        (sunrise, sunset) = Solar.sunTimes(on: now, lat: lat, lon: lon)
        let f = nightFraction(now)
        let morning = Calendar.current.component(.hour, from: now) < 12
        phase = f <= 0 ? .day : f >= 1 ? .night : (morning ? .dawn : .dusk)
        refreshColor(animated: abs(targetKelvin() - currentKelvin) > 150)
    }

    private func refreshColor(animated: Bool) {
        let target = targetKelvin()
        animTimer?.invalidate()
        guard animated else { currentKelvin = target; applyGamma(); return }
        let from = 1e6 / currentKelvin, to = 1e6 / target
        let start = Date(), duration = 1.5
        animTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60, repeats: true) { [weak self] t in
            MainActor.assumeIsolated {
                guard let self else { return t.invalidate() }
                let p = min(1, Date().timeIntervalSince(start) / duration)
                let e = p < 0.5 ? 2 * p * p : 1 - pow(-2 * p + 2, 2) / 2
                self.currentKelvin = 1e6 / (from + (to - from) * e)
                self.applyGamma()
                if p >= 1 { t.invalidate() }
            }
        }
    }

    private func applyGamma() {
        let warm = Kelvin.rgb(currentKelvin, look: look)
        gamma.apply { [unowned self] id in
            let dim = softDim(for: id)
            return (warm.r * dim, warm.g * dim, warm.b * dim)
        }
    }

    private var previewEnd: DispatchWorkItem?

    /// Show the full night colour for a moment, even in the daytime.
    func preview(holding: Bool = false) {
        previewEnd?.cancel()
        if !previewNight { previewNight = true }
        guard !holding else { return }
        let w = DispatchWorkItem { [weak self] in self?.previewNight = false }
        previewEnd = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: w)
    }

    // MARK: Location

    func usePreciseLocation() {
        let m = CLLocationManager()
        m.delegate = self
        m.desiredAccuracy = kCLLocationAccuracyKilometer
        locationManager = m
        m.requestWhenInUseAuthorization()
        m.requestLocation()
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let c = locations.last?.coordinate else { return }
        Task { @MainActor in
            lat = c.latitude; lon = c.longitude; locationName = "Your location"
            defaults.set(lat, forKey: "lat"); defaults.set(lon, forKey: "lon"); defaults.set(locationName, forKey: "locationName")
            tick()
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        NSLog("Dusk: location failed: \(error)")
    }

    // MARK: Display text

    var menuIcon: String {
        switch phase { case .day: "sun.max"; case .dusk: "sunset"; case .dawn: "sunrise"; case .night: "moon.stars" }
    }

    var phaseTitle: String {
        if !warmEnabled { return "Warmth off" }
        if isPaused { return "Paused" }
        switch phase { case .day: return "Daylight"; case .dusk: return "Sunset"; case .dawn: return "Sunrise"; case .night: return "Night" }
    }

    var phaseSubtitle: String {
        let fmt = Date.FormatStyle(date: .omitted, time: .shortened)
        if isPaused, let p = pausedUntil { return "Back on at \(p.formatted(fmt))" }
        let now = Date()
        switch phase {
        case .day:
            if let s = sunset, s > now { return "Warming up around \(s.addingTimeInterval(-25 * 60).formatted(fmt))" }
            return "Warm light from sunset"
        case .dusk: return "Easing into warm light"
        case .dawn: return "Easing back to daylight"
        case .night:
            let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: now)!
            let rise = (sunrise.flatMap { $0 > now ? $0 : nil }) ?? Solar.sunTimes(on: tomorrow, lat: lat, lon: lon).rise
            return rise.map { "Daylight returns at \($0.formatted(fmt))" } ?? "Warm until sunrise"
        }
    }
}
