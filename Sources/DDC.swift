import CoreGraphics
import Foundation
import IOKit

@_silgen_name("IOAVServiceCreateWithService")
private func IOAVServiceCreateWithService(_ allocator: CFAllocator?, _ service: io_service_t) -> Unmanaged<CFTypeRef>?
@_silgen_name("IOAVServiceWriteI2C")
private func IOAVServiceWriteI2C(_ service: CFTypeRef, _ chip: UInt32, _ offset: UInt32, _ buf: UnsafeMutableRawPointer, _ len: UInt32) -> IOReturn

/// DDC/CI over Apple Silicon's IOAVService. Writes are coalesced so holding a
/// key never queues up a backlog: only the latest value is sent.
final class DDC {
    private let service: CFTypeRef
    private let queue = DispatchQueue(label: "dusk.ddc", qos: .userInteractive)
    private let lock = NSLock()
    private var pending: [UInt8: UInt16] = [:]
    private var lastSent: [UInt8: UInt16] = [:] // touched only on `queue`
    private var draining = false

    enum Code: UInt8 { case brightness = 0x10 }

    init(service: CFTypeRef) { self.service = service }

    func setBrightness(_ value: Int) { set(.brightness, value) }

    /// Queue a VCP write. Only the latest value per code is sent, and unchanged values are skipped.
    func set(_ code: Code, _ value: Int) {
        lock.lock()
        pending[code.rawValue] = UInt16(max(0, min(100, value)))
        let start = !draining
        draining = true
        lock.unlock()
        if start { queue.async { self.drain() } }
    }

    private func drain() {
        while true {
            lock.lock()
            let batch = pending
            pending = [:]
            if batch.isEmpty { draining = false; lock.unlock(); return }
            lock.unlock()
            for (code, v) in batch where lastSent[code] != v {
                write(code: code, value: v)
                lastSent[code] = v
                usleep(25_000)
            }
        }
    }

    @discardableResult
    private func write(code: UInt8, value: UInt16) -> Bool {
        var d: [UInt8] = [0x84, 0x03, code, UInt8(value >> 8), UInt8(value & 0xFF), 0]
        d[5] = 0x6E ^ 0x51 ^ d[0] ^ d[1] ^ d[2] ^ d[3] ^ d[4]
        var ok = false
        for _ in 0..<2 { // monitors drop the odd packet; sending twice is harmless
            usleep(8_000)
            if IOAVServiceWriteI2C(service, 0x37, 0x51, &d, UInt32(d.count)) == kIOReturnSuccess { ok = true }
        }
        return ok
    }

    /// Pairs each external display with its DDC service, matching on EDID vendor/product/serial.
    static func discover() -> [CGDirectDisplayID: DDC] {
        struct Found { var vendor: Int?, product: Int?, serial: Int?, service: CFTypeRef }
        var found: [Found] = []
        var iter = io_iterator_t()
        let root = IORegistryGetRootEntry(kIOMainPortDefault)
        guard IORegistryEntryCreateIterator(root, kIOServicePlane, IOOptionBits(kIORegistryIterateRecursively), &iter) == KERN_SUCCESS else { return [:] }
        defer { IOObjectRelease(iter) }
        var lastAttrs: [String: Any]?
        while case let entry = IOIteratorNext(iter), entry != 0 {
            defer { IOObjectRelease(entry) }
            let cls = (IOObjectCopyClass(entry)?.takeRetainedValue() as String?) ?? ""
            func prop(_ k: String) -> Any? { IORegistryEntryCreateCFProperty(entry, k as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() }
            if cls == "AppleCLCD2" || cls == "IOMobileFramebufferShim" {
                if let a = prop("DisplayAttributes") as? [String: Any] { lastAttrs = a }
            } else if cls == "DCPAVServiceProxy" {
                guard prop("Location") as? String == "External",
                      let svc = IOAVServiceCreateWithService(kCFAllocatorDefault, entry)?.takeRetainedValue() else { continue }
                let p = lastAttrs?["ProductAttributes"] as? [String: Any]
                found.append(Found(vendor: p?["LegacyManufacturerID"] as? Int, product: p?["ProductID"] as? Int,
                                   serial: p?["SerialNumber"] as? Int, service: svc))
                lastAttrs = nil
            }
        }

        var result: [CGDirectDisplayID: DDC] = [:]
        var unused = Array(found.indices)
        let externals = activeDisplays().filter { CGDisplayIsBuiltin($0) == 0 }
        for id in externals {
            let v = Int(CGDisplayVendorNumber(id)), m = Int(CGDisplayModelNumber(id)), s = Int(CGDisplaySerialNumber(id))
            let scored = unused.map { i -> (Int, Int) in
                let f = found[i]
                return (i, (f.vendor == v ? 1 : 0) + (f.product == m ? 2 : 0) + (f.serial == s && s != 0 ? 4 : 0))
            }
            guard let best = scored.max(by: { $0.1 < $1.1 }) else { break }
            if best.1 == 0 && !(externals.count == 1 && found.count == 1) && scored.count > 1 { continue }
            result[id] = DDC(service: found[best.0].service)
            unused.removeAll { $0 == best.0 }
        }
        return result
    }
}
