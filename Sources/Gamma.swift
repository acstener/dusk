import CoreGraphics

func activeDisplays() -> [CGDirectDisplayID] {
    var count: UInt32 = 0
    CGGetActiveDisplayList(0, nil, &count)
    var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
    CGGetActiveDisplayList(count, &ids, &count)
    return Array(ids.prefix(Int(count)))
}

/// Owns every display's gamma table: warmth and software dimming are multiplied
/// onto the display's own calibrated curve, captured once.
final class Gamma {
    private var originals: [CGDirectDisplayID: (r: [CGGammaValue], g: [CGGammaValue], b: [CGGammaValue])] = [:]

    func captureOriginals() {
        CGDisplayRestoreColorSyncSettings()
        originals.removeAll()
        for id in activeDisplays() { capture(id) }
    }

    private func capture(_ id: CGDirectDisplayID) {
        let cap = CGDisplayGammaTableCapacity(id)
        guard cap > 0 else { return }
        var r = [CGGammaValue](repeating: 0, count: Int(cap))
        var g = r, b = r
        var n: UInt32 = 0
        guard CGGetDisplayTransferByTable(id, cap, &r, &g, &b, &n) == .success, n > 1 else { return }
        let c = Int(n)
        originals[id] = (Array(r.prefix(c)), Array(g.prefix(c)), Array(b.prefix(c)))
    }

    func apply(_ multipliers: (CGDirectDisplayID) -> (r: Double, g: Double, b: Double)) {
        for id in activeDisplays() {
            if originals[id] == nil { capture(id) }
            guard let o = originals[id] else { continue }
            let m = multipliers(id)
            let r = o.r.map { $0 * CGGammaValue(m.r) }
            let g = o.g.map { $0 * CGGammaValue(m.g) }
            let b = o.b.map { $0 * CGGammaValue(m.b) }
            CGSetDisplayTransferByTable(id, UInt32(r.count), r, g, b)
        }
    }

    func restore() { CGDisplayRestoreColorSyncSettings() }
}
