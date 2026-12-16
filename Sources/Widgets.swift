import AppKit
import Darwin

/// Pomodoro: keeps counting while the panel is closed.
@MainActor
final class FocusTimer: ObservableObject {
    static let length: TimeInterval = 25 * 60
    @Published private(set) var remaining = FocusTimer.length
    @Published private(set) var running = false
    private var end = Date()
    private var timer: Timer?

    func toggle() {
        if running {
            stop()
        } else {
            running = true
            end = Date().addingTimeInterval(remaining)
            let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.tick() }
            }
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        }
    }

    func reset() {
        stop()
        remaining = Self.length
    }

    private func stop() {
        running = false
        timer?.invalidate()
        timer = nil
    }

    private func tick() {
        guard running else { return }
        remaining = max(0, end.timeIntervalSinceNow)
        if remaining == 0 {
            NSSound(named: "Glass")?.play()
            reset()
        }
    }

    var text: String {
        let seconds = Int(remaining.rounded(.up))
        return String(format: "%02d:%02d", seconds / 60, seconds % 60)
    }
}

@MainActor
final class SystemStats: ObservableObject {
    @Published private(set) var cpu = 0.0
    @Published private(set) var ram = 0.0
    @Published private(set) var ramUsed = 0.0
    @Published private(set) var diskFree = 0.0
    @Published private(set) var diskTotal = 0.0
    @Published private(set) var load = 0.0
    let ramTotal = Double(ProcessInfo.processInfo.physicalMemory)
    private var previous: (busy: Double, total: Double)?

    func refresh() {
        readCPU()
        readRAM()
        var averages = [0.0, 0.0, 0.0]
        if getloadavg(&averages, 3) > 0 { load = averages[0] }
        let values = try? URL(fileURLWithPath: "/").resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey])
        diskFree = Double(values?.volumeAvailableCapacityForImportantUsage ?? 0)
        diskTotal = Double(values?.volumeTotalCapacity ?? 0)
    }

    var disk: Double { diskTotal > 0 ? (diskTotal - diskFree) / diskTotal * 100 : 0 }

    private func readCPU() {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return }
        let ticks = info.cpu_ticks
        let busy = Double(ticks.0) + Double(ticks.1) + Double(ticks.3)
        let total = busy + Double(ticks.2)
        if let previous, total > previous.total {
            cpu = (busy - previous.busy) / (total - previous.total) * 100
        }
        previous = (busy, total)
    }

    private func readRAM() {
        var info = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return }
        let pages = Double(info.active_count) + Double(info.wire_count) + Double(info.compressor_page_count)
        ramUsed = pages * Double(getpagesize())
        ram = ramUsed / ramTotal * 100
    }
}
