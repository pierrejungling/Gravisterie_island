// SPDX-License-Identifier: MIT
import Darwin
import Foundation
import IOKit

/// One fan, as the system's management controller reports it.
public struct FanReading: Equatable, Sendable, Identifiable {
    public var id: Int
    public var rpm: Double
    public var minimum: Double
    public var maximum: Double

    /// Where the fan is between its slowest and its fastest, from 0 to 1.
    public var load: Double {
        guard maximum > minimum else { return 0 }
        return min(max((rpm - minimum) / (maximum - minimum), 0), 1)
    }
}

/// Reads the Mac's management controller (AppleSMC): fan speeds and the power the whole Mac draws.
/// Reading takes no privileges; only changing a fan would. Private to the system, so every call
/// can fail and the reader then says nothing instead of guessing.
final class SMCReader: @unchecked Sendable {
    private var connection: io_connect_t = 0

    init?() {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        guard IOServiceOpen(service, mach_task_self_, 0, &connection) == KERN_SUCCESS else { return nil }
    }

    deinit { if connection != 0 { IOServiceClose(connection) } }

    // The controller's request is 80 bytes: the key at 0, the value's size at 28 and type at 32, a
    // result at 40, the command at 42 and the value at 48, all little endian.
    private func call(_ input: [UInt8]) -> [UInt8]? {
        var output = [UInt8](repeating: 0, count: 80)
        var size = 80
        guard IOConnectCallStructMethod(connection, 2, input, 80, &output, &size) == KERN_SUCCESS,
            output[40] == 0
        else { return nil }
        return output
    }

    private static func put(_ bytes: inout [UInt8], _ offset: Int, _ value: UInt32) {
        for shift in 0..<4 { bytes[offset + shift] = UInt8((value >> UInt32(8 * shift)) & 255) }
    }

    private static func get(_ bytes: [UInt8], _ offset: Int) -> UInt32 {
        (0..<4).reduce(0) { $0 | UInt32(bytes[offset + $1]) << UInt32(8 * $1) }
    }

    /// A key's value as a number, or nil when this Mac doesn't have it.
    func value(_ key: String) -> Double? {
        guard key.utf8.count == 4 else { return nil }
        let code = key.utf8.reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        var ask = [UInt8](repeating: 0, count: 80)
        Self.put(&ask, 0, code)
        ask[42] = 9
        guard let info = call(ask) else { return nil }
        let size = Int(Self.get(info, 28))
        let type = Self.get(info, 32)
        guard (1...32).contains(size) else { return nil }
        var read = [UInt8](repeating: 0, count: 80)
        Self.put(&read, 0, code)
        Self.put(&read, 28, UInt32(size))
        Self.put(&read, 32, type)
        read[42] = 5
        guard let output = call(read) else { return nil }
        let bytes = Array(output[48..<(48 + size)])
        switch type {
        case 0x666C_7420:  // "flt "
            guard size == 4 else { return nil }
            let bits = (0..<4).reduce(UInt32(0)) { $0 | UInt32(bytes[$1]) << UInt32(8 * $1) }
            let number = Double(Float(bitPattern: bits))
            return number.isFinite ? number : nil
        case 0x7569_3820: return Double(bytes[0])  // "ui8 "
        case 0x7569_3136: return Double(UInt16(bytes[0]) << 8 | UInt16(bytes[1]))  // "ui16"
        case 0x7569_3332: return bytes.prefix(4).reduce(0) { $0 * 256 + Double($1) }  // "ui32"
        default: return nil
        }
    }

    /// Whether this Mac has `key` at all.
    func has(_ key: String) -> Bool { value(key) != nil }

    /// Writes a key, which only a program with administrator rights is allowed to do.
    @discardableResult
    func write(_ key: String, type: String, bytes: [UInt8]) -> Bool {
        guard key.utf8.count == 4, type.utf8.count == 4, (1...32).contains(bytes.count) else { return false }
        let code = key.utf8.reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        let kind = type.utf8.reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        var ask = [UInt8](repeating: 0, count: 80)
        Self.put(&ask, 0, code)
        Self.put(&ask, 28, UInt32(bytes.count))
        Self.put(&ask, 32, kind)
        ask[42] = 6
        for (index, byte) in bytes.enumerated() { ask[48 + index] = byte }
        return call(ask) != nil
    }

    func writeByte(_ key: String, _ value: UInt8) -> Bool { write(key, type: "ui8 ", bytes: [value]) }

    func writeFloat(_ key: String, _ value: Float) -> Bool {
        let bits = value.bitPattern
        return write(key, type: "flt ", bytes: (0..<4).map { UInt8((bits >> UInt32(8 * $0)) & 255) })
    }

    func fans() -> [FanReading] {
        let count = Int(value("FNum") ?? 0)
        return (0..<count).compactMap { index in
            guard let rpm = value("F\(index)Ac") else { return nil }
            return FanReading(
                id: index, rpm: max(rpm, 0), minimum: value("F\(index)Mn") ?? 0, maximum: value("F\(index)Mx") ?? 0)
        }
    }

    /// What the whole Mac draws, in watts.
    var watts: Double? { value("PSTR").flatMap { $0 >= 0 && $0 < 500 ? $0 : nil } }
}

/// The chip's temperature sensors, as the system's sensor hub lists them. Each sensor is read for
/// its present value; none is changed.
final class TemperatureReader: @unchecked Sendable {
    private typealias Client = UnsafeMutableRawPointer
    private let client: Client
    private let copyServices: @convention(c) (Client) -> Unmanaged<CFArray>?
    private let copyProperty: @convention(c) (UnsafeMutableRawPointer, CFString) -> Unmanaged<CFTypeRef>?
    private let copyEvent: @convention(c) (UnsafeMutableRawPointer, Int64, Int32, Int64) -> UnsafeMutableRawPointer?
    private let floatValue: @convention(c) (UnsafeMutableRawPointer, Int32) -> Double

    init?() {
        guard let handle = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_NOW) else { return nil }
        func load<T>(_ name: String, as _: T.Type) -> T? {
            dlsym(handle, name).map { unsafeBitCast($0, to: T.self) }
        }
        guard
            let create = load("IOHIDEventSystemClientCreate", as: (@convention(c) (CFAllocator?) -> Client?).self),
            let setMatching = load(
                "IOHIDEventSystemClientSetMatching", as: (@convention(c) (Client, CFDictionary) -> Int32).self),
            let services = load(
                "IOHIDEventSystemClientCopyServices", as: (@convention(c) (Client) -> Unmanaged<CFArray>?).self),
            let property = load(
                "IOHIDServiceClientCopyProperty",
                as: (@convention(c) (UnsafeMutableRawPointer, CFString) -> Unmanaged<CFTypeRef>?).self),
            let event = load(
                "IOHIDServiceClientCopyEvent",
                as: (@convention(c) (UnsafeMutableRawPointer, Int64, Int32, Int64) -> UnsafeMutableRawPointer?).self),
            let number = load(
                "IOHIDEventGetFloatValue", as: (@convention(c) (UnsafeMutableRawPointer, Int32) -> Double).self),
            let made = create(kCFAllocatorDefault)
        else { return nil }
        // Temperature sensors: usage page 0xff00, usage 5.
        _ = setMatching(made, ["PrimaryUsagePage": 0xff00, "PrimaryUsage": 5] as CFDictionary)
        client = made
        copyServices = services
        copyProperty = property
        copyEvent = event
        floatValue = number
    }

    /// Each sensor's name and its temperature in degrees, several of one name averaged.
    func read() -> [String: Double] {
        guard let list = copyServices(client)?.takeRetainedValue() as? [AnyObject] else { return [:] }
        var sums: [String: (total: Double, count: Int)] = [:]
        for service in list {
            let pointer = Unmanaged.passUnretained(service).toOpaque()
            guard let name = copyProperty(pointer, "Product" as CFString)?.takeRetainedValue() as? String,
                let event = copyEvent(pointer, 15, 0, 0)
            else { continue }
            let degrees = floatValue(event, 15 << 16)
            // A sensor with nothing to say reads far below zero.
            guard degrees > 0, degrees < 150 else { continue }
            let old = sums[name] ?? (0, 0)
            sums[name] = (old.total + degrees, old.count + 1)
        }
        return sums.mapValues { $0.total / Double($0.count) }
    }
}

/// How busy each core is, from the ticks since the last reading.
final class CPULoadReader: @unchecked Sendable {
    private var last: [[UInt32]] = []

    /// The load of each core, from 0 to 1, and nil the first time, when there is nothing to compare.
    func read() -> [Double]? {
        var count: natural_t = 0
        var info: processor_info_array_t?
        var size: mach_msg_type_number_t = 0
        guard host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &count, &info, &size) == KERN_SUCCESS,
            let info
        else { return nil }
        defer { vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info), vm_size_t(size) * vm_size_t(MemoryLayout<integer_t>.size)) }
        let states = Int(CPU_STATE_MAX)
        let now: [[UInt32]] = (0..<Int(count)).map { core in
            (0..<states).map { UInt32(bitPattern: info[core * states + $0]) }
        }
        defer { last = now }
        guard last.count == now.count else { return nil }
        return zip(now, last).map { current, before in
            let delta = (0..<states).map { Double(current[$0] &- before[$0]) }
            let busy = delta[Int(CPU_STATE_USER)] + delta[Int(CPU_STATE_SYSTEM)] + delta[Int(CPU_STATE_NICE)]
            let total = busy + delta[Int(CPU_STATE_IDLE)]
            return total > 0 ? busy / total : 0
        }
    }
}
