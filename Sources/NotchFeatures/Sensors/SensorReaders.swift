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

    /// Every key whose name starts with `prefix`, for finding which sensors a Mac has.
    func keys(prefix: String) -> [String] {
        let total = Int(value("#KEY") ?? 0)
        return (0..<total).compactMap { index in
            var ask = [UInt8](repeating: 0, count: 80)
            Self.put(&ask, 44, UInt32(index))
            ask[42] = 8
            guard let reply = call(ask) else { return nil }
            let code = Self.get(reply, 0)
            let name = String(bytes: [UInt8(code >> 24), UInt8(code >> 16 & 255), UInt8(code >> 8 & 255), UInt8(code & 255)], encoding: .ascii)
            return name.flatMap { $0.hasPrefix(prefix) ? $0 : nil }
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

    /// The sensors worth reading: the chip's dies, the storage, the battery. Found once, since asking the
    /// hub about all of its sensors, whatever they say, is what makes a reading slow.
    private lazy var wanted: [(service: AnyObject, name: String)] = {
        guard let list = copyServices(client)?.takeRetainedValue() as? [AnyObject] else { return [] }
        // One of each name: the hub lists a sensor several times, with the same value.
        var seen = Set<String>()
        return list.compactMap { service in
            let pointer = Unmanaged.passUnretained(service).toOpaque()
            guard let name = copyProperty(pointer, "Product" as CFString)?.takeRetainedValue() as? String,
                name.hasPrefix("PMU tdie") || name.contains("NAND") || name == "gas gauge battery",
                seen.insert(name).inserted
            else { return nil }
            return (service, name)
        }
    }()

    /// Each wanted sensor's name and its temperature in degrees, several of one name averaged.
    func read() -> [String: Double] {
        var sums: [String: (total: Double, count: Int)] = [:]
        for (service, name) in wanted {
            let pointer = Unmanaged.passUnretained(service).toOpaque()
            guard let event = copyEvent(pointer, 15, 0, 0) else { continue }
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

/// The graphics chip's load, and how much graphics time each process has used so far. Both come from
/// the accelerator's public registry entries, so reading them takes no privileges.
final class GPUReader: @unchecked Sendable {
    struct Client {
        var pid: Int32
        var name: String
        /// Nanoseconds of graphics work since the process started.
        var time: UInt64
    }

    private func properties(_ entry: io_registry_entry_t) -> [String: Any]? {
        var result: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(entry, &result, kCFAllocatorDefault, 0) == KERN_SUCCESS else { return nil }
        return result?.takeRetainedValue() as? [String: Any]
    }

    /// The load of the whole chip, from 0 to 1, and each process's graphics time.
    func read() -> (load: Double?, clients: [Client]) {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &iterator) == KERN_SUCCESS
        else { return (nil, []) }
        defer { IOObjectRelease(iterator) }
        var load: Double?
        var times: [Int32: (name: String, time: UInt64)] = [:]
        while case let accelerator = IOIteratorNext(iterator), accelerator != 0 {
            defer { IOObjectRelease(accelerator) }
            if let all = properties(accelerator), let stats = all["PerformanceStatistics"] as? [String: Any],
                let percent = (stats["Device Utilization %"] as? NSNumber)?.doubleValue
            {
                load = max(load ?? 0, min(max(percent / 100, 0), 1))
            }
            var children: io_iterator_t = 0
            guard IORegistryEntryGetChildIterator(accelerator, kIOServicePlane, &children) == KERN_SUCCESS else { continue }
            defer { IOObjectRelease(children) }
            while case let child = IOIteratorNext(children), child != 0 {
                defer { IOObjectRelease(child) }
                guard let all = properties(child), let creator = all["IOUserClientCreator"] as? String,
                    let usage = all["AppUsage"] as? [[String: Any]]
                else { continue }
                // "pid 432, WindowServer"
                let parts = creator.split(separator: ",", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
                guard parts.count == 2, let pid = Int32(parts[0].replacingOccurrences(of: "pid ", with: "")) else { continue }
                let time = usage.compactMap { ($0["accumulatedGPUTime"] as? NSNumber)?.uint64Value }.reduce(0, +)
                times[pid] = (parts[1], (times[pid]?.time ?? 0) + time)
            }
        }
        return (load, times.map { Client(pid: $0.key, name: $0.value.name, time: $0.value.time) })
    }
}

/// An application's share of the processor and the graphics chip.
public struct AppLoad: Identifiable, Equatable, Sendable {
    public var id: String
    public var name: String
    /// Where the app lives, for its icon; nil for a process that isn't an app.
    public var path: String?
    /// Percent of one core, as Activity Monitor says it: 100 is one core busy, 400 four.
    public var cpu: Double
    /// Percent of the graphics chip's time.
    public var gpu: Double
    /// Memory the app holds, in bytes, all its processes together.
    public var memory: UInt64 = 0
}

/// Works out each application's load between two readings: the processor time every process of the
/// user has used (all the processes of one app, helpers included, add up) and the graphics time.
final class AppLoadReader: @unchecked Sendable {
    private struct Identity {
        var key: String
        var name: String
        var path: String?
    }

    private var last: [Int32: (cpu: UInt64, gpu: UInt64)] = [:]
    private var lastAt: UInt64 = 0
    private var identities: [Int32: Identity] = [:]
    private let graphics = GPUReader()
    private let timebase: (numer: UInt64, denom: UInt64) = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return (UInt64(info.numer), UInt64(max(info.denom, 1)))
    }()

    /// Each app's load since the last reading, or nil the first time, when there is nothing to compare.
    func read() -> [AppLoad]? {
        let now = DispatchTime.now().uptimeNanoseconds
        let gpuTimes = Dictionary(uniqueKeysWithValues: graphics.read().clients.map { ($0.pid, $0) })
        var count = proc_listallpids(nil, 0)
        guard count > 0 else { return nil }
        var pids = [Int32](repeating: 0, count: Int(count) + 32)
        count = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<Int32>.size))
        pids = Array(pids.prefix(Int(max(count, 0)))).filter { $0 > 0 }

        var current: [Int32: (cpu: UInt64, gpu: UInt64)] = [:]
        var memories: [Int32: UInt64] = [:]
        for pid in pids {
            var usage = rusage_info_v4()
            let status = withUnsafeMutablePointer(to: &usage) {
                $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
            }
            let cpu = status == 0 ? (usage.ri_user_time &+ usage.ri_system_time) &* timebase.numer / timebase.denom : 0
            current[pid] = (cpu, gpuTimes[pid]?.time ?? 0)
            if status == 0 { memories[pid] = usage.ri_phys_footprint }
        }
        for (pid, client) in gpuTimes where current[pid] == nil { current[pid] = (0, client.time) }
        defer {
            last = current
            lastAt = now
            identities = identities.filter { current[$0.key] != nil }
        }
        guard lastAt > 0, now > lastAt else { return nil }
        let wall = Double(now - lastAt)

        var groups: [String: AppLoad] = [:]
        for (pid, time) in current {
            let before = last[pid]
            let cpu = before.map { Double(time.cpu &- $0.cpu) / wall * 100 } ?? 0
            let gpu = before.map { Double(time.gpu &- $0.gpu) / wall * 100 } ?? 0
            let memory = memories[pid] ?? 0
            guard cpu > 0.04 || gpu > 0.04 || memory > 0 else { continue }
            let who = identity(of: pid, fallback: gpuTimes[pid]?.name)
            var group = groups[who.key] ?? AppLoad(id: who.key, name: who.name, path: who.path, cpu: 0, gpu: 0)
            group.cpu += max(cpu, 0)
            group.gpu += max(gpu, 0)
            group.memory += memory
            groups[who.key] = group
        }
        return Array(groups.values)
    }

    private func identity(of pid: Int32, fallback: String?) -> Identity {
        if let known = identities[pid] { return known }
        var buffer = [CChar](repeating: 0, count: 4096)
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        var found: Identity
        if length > 0 {
            let path = String(decoding: buffer.prefix(Int(length)).map { UInt8(bitPattern: $0) }, as: UTF8.self)
            if let range = path.range(of: ".app/") ?? (path.hasSuffix(".app") ? path.range(of: ".app", options: .backwards) : nil) {
                let bundle = String(path[..<range.upperBound]).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                let appPath = "/" + bundle
                let info = Bundle(path: appPath)?.infoDictionary
                let name =
                    (info?["CFBundleDisplayName"] as? String) ?? (info?["CFBundleName"] as? String)
                    ?? URL(filePath: appPath).deletingPathExtension().lastPathComponent
                found = Identity(key: appPath, name: name, path: appPath)
            } else {
                let name = URL(filePath: path).lastPathComponent
                found = Identity(key: "process:" + name, name: name, path: nil)
            }
        } else {
            let name = fallback ?? "pid \(pid)"
            found = Identity(key: "process:" + name, name: name, path: nil)
        }
        identities[pid] = found
        return found
    }
}

/// What the memory is doing, as Activity Monitor adds it up.
public struct MemoryReading: Equatable, Sendable {
    public var total: UInt64
    public var used: UInt64
    public var compressed: UInt64
    /// Files kept in memory in case they're wanted again, which the system gives back when asked.
    public var cached: UInt64
    public var swap: UInt64
    /// 1 for normal, 2 for warning, 4 for critical, as the system says it.
    public var pressure: Int
}

final class MemoryReader: @unchecked Sendable {
    func read() -> MemoryReading? {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let status = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        guard status == KERN_SUCCESS else { return nil }
        let page = UInt64(getpagesize())
        let appMemory = UInt64(stats.internal_page_count) &- UInt64(min(stats.purgeable_count, stats.internal_page_count))
        let used = (appMemory + UInt64(stats.wire_count) + UInt64(stats.compressor_page_count)) * page
        var swapUsage = xsw_usage()
        var swapSize = MemoryLayout<xsw_usage>.size
        sysctlbyname("vm.swapusage", &swapUsage, &swapSize, nil, 0)
        var level: Int32 = 1
        var levelSize = MemoryLayout<Int32>.size
        sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &levelSize, nil, 0)
        return MemoryReading(
            total: ProcessInfo.processInfo.physicalMemory, used: used,
            compressed: UInt64(stats.compressor_page_count) * page, cached: UInt64(stats.external_page_count) * page,
            swap: swapUsage.xsu_used, pressure: Int(level))
    }
}

/// What kind each core is. The system numbers its cores from the slowest kind to the fastest, and
/// says how many there are of each.
enum CoreTopology {
    struct Core: Equatable, Sendable {
        var index: Int
        /// "Performance", "Super", "Efficacité"...
        var kind: String
    }

    static func read() -> [Core] {
        func number(_ name: String) -> Int? {
            var value: Int32 = 0
            var size = MemoryLayout<Int32>.size
            return sysctlbyname(name, &value, &size, nil, 0) == 0 ? Int(value) : nil
        }
        func text(_ name: String) -> String? {
            var size = 0
            guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
            var buffer = [CChar](repeating: 0, count: size)
            guard sysctlbyname(name, &buffer, &size, nil, 0) == 0 else { return nil }
            return String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
        }
        guard let levels = number("hw.nperflevels"), levels > 0 else { return [] }
        var cores: [Core] = []
        for level in (0..<levels).reversed() {
            let name = text("hw.perflevel\(level).name") ?? "Cœur"
            let kind = name == "Efficiency" ? "Efficacité" : name
            for _ in 0..<(number("hw.perflevel\(level).logicalcpu") ?? 0) {
                cores.append(Core(index: cores.count, kind: kind))
            }
        }
        return cores
    }
}
