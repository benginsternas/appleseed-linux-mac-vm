//
//  VMSettings.swift
//  Linux
//

import Darwin
import Foundation
import Virtualization

/// Persisted user preferences and hardware defaults for the Linux virtual machine.
final class VMSettings {

    static let shared = VMSettings()

    private enum Key {
        static let cpuCount = "vm.cpuCount"
        static let memorySizeGiB = "vm.memorySizeGiB"
        static let diskSizeGiB = "vm.diskSizeGiB"
        static let capturesSystemKeys = "vm.capturesSystemKeys"
        static let sharedFolderEnabled = "vm.sharedFolderEnabled"
        static let sharedFolderPath = "vm.sharedFolderPath"
        static let rosettaEnabled = "vm.rosettaEnabled"
    }

    static let bytesPerGiB: UInt64 = 1024 * 1024 * 1024

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    // MARK: - Dynamic Hardware Defaults

    /// Recommends the number of physical performance cores (P-Cores) on Apple Silicon,
    /// falling back to `processorCount - 1` on systems where the sysctl is unavailable.
    static var recommendedCPUCount: Int {
        var performanceCores: Int32 = 0
        var size = MemoryLayout<Int32>.size
        let result = sysctlbyname("hw.perflevel0.physicalcpu", &performanceCores, &size, nil, 0)

        let rawCount: Int
        if result == 0 && performanceCores > 0 {
            rawCount = Int(performanceCores)
        } else {
            let totalAvailableCPUs = ProcessInfo.processInfo.processorCount
            rawCount = totalAvailableCPUs <= 1 ? 1 : totalAvailableCPUs - 1
        }

        return clampCPUCount(rawCount)
    }

    /// Recommends a balanced RAM allocation in GiB based on host physical memory:
    /// - ≤ 12 GiB host: 4 GiB
    /// - 13–20 GiB host: 6 GiB
    /// - > 20 GiB host: 8 GiB
    static var recommendedMemorySizeGiB: Int {
        let hostGiB = Int(ProcessInfo.processInfo.physicalMemory / bytesPerGiB)
        let targetGiB: Int
        switch hostGiB {
        case ...12:
            targetGiB = 4
        case 13...20:
            targetGiB = 6
        default:
            targetGiB = 8
        }
        return clampMemorySizeGiB(targetGiB)
    }

    static var minimumAllowedMemorySizeGiB: Int {
        max(1, Int((VZVirtualMachineConfiguration.minimumAllowedMemorySize + bytesPerGiB - 1) / bytesPerGiB))
    }

    static var maximumAllowedMemorySizeGiB: Int {
        // Leave at least 2 GiB headroom for macOS on the host.
        let hostGiB = Int(ProcessInfo.processInfo.physicalMemory / bytesPerGiB)
        let hostCappedGiB = max(minimumAllowedMemorySizeGiB, hostGiB - 2)
        let vzMaxGiB = Int(VZVirtualMachineConfiguration.maximumAllowedMemorySize / bytesPerGiB)
        return min(hostCappedGiB, vzMaxGiB)
    }

    static func clampCPUCount(_ value: Int) -> Int {
        min(
            max(value, VZVirtualMachineConfiguration.minimumAllowedCPUCount),
            VZVirtualMachineConfiguration.maximumAllowedCPUCount
        )
    }

    static func clampMemorySizeGiB(_ value: Int) -> Int {
        min(max(value, minimumAllowedMemorySizeGiB), maximumAllowedMemorySizeGiB)
    }

    // MARK: - Persisted Settings

    var cpuCount: Int {
        get {
            let stored = defaults.integer(forKey: Key.cpuCount)
            return stored > 0 ? Self.clampCPUCount(stored) : Self.recommendedCPUCount
        }
        set {
            defaults.set(Self.clampCPUCount(newValue), forKey: Key.cpuCount)
        }
    }

    var memorySizeGiB: Int {
        get {
            let stored = defaults.integer(forKey: Key.memorySizeGiB)
            return stored > 0 ? Self.clampMemorySizeGiB(stored) : Self.recommendedMemorySizeGiB
        }
        set {
            defaults.set(Self.clampMemorySizeGiB(newValue), forKey: Key.memorySizeGiB)
        }
    }

    var memorySizeBytes: UInt64 {
        let raw = UInt64(memorySizeGiB) * Self.bytesPerGiB
        return min(
            max(raw, VZVirtualMachineConfiguration.minimumAllowedMemorySize),
            VZVirtualMachineConfiguration.maximumAllowedMemorySize
        )
    }

    /// Disk size in GiB used when creating a new virtual disk image.
    var diskSizeGiB: Int {
        get {
            let stored = defaults.integer(forKey: Key.diskSizeGiB)
            return stored >= 16 ? stored : 64
        }
        set {
            defaults.set(max(16, newValue), forKey: Key.diskSizeGiB)
        }
    }

    var diskSizeBytes: UInt64 {
        UInt64(diskSizeGiB) * Self.bytesPerGiB
    }

    /// Whether macOS system keyboard shortcuts (e.g., Cmd+Tab, Spotlight) are forwarded to the guest.
    var capturesSystemKeys: Bool {
        get { defaults.bool(forKey: Key.capturesSystemKeys) }
        set { defaults.set(newValue, forKey: Key.capturesSystemKeys) }
    }

    /// Whether a host directory is exposed to the Linux guest via VirtioFS (`mount -t virtiofs share /mnt/share`).
    var sharedFolderEnabled: Bool {
        get {
            if defaults.object(forKey: Key.sharedFolderEnabled) == nil {
                return true
            }
            return defaults.bool(forKey: Key.sharedFolderEnabled)
        }
        set {
            defaults.set(newValue, forKey: Key.sharedFolderEnabled)
        }
    }

    var sharedFolderURL: URL {
        get {
            if let path = defaults.string(forKey: Key.sharedFolderPath), !path.isEmpty {
                return URL(fileURLWithPath: path, isDirectory: true)
            }
            return VMBundle.defaultSharedDirectoryURL
        }
        set {
            defaults.set(newValue.path, forKey: Key.sharedFolderPath)
        }
    }

    /// Whether Rosetta for Linux (`mount -t virtiofs rosetta /mnt/rosetta`) is attached when installed on Apple Silicon.
    var rosettaEnabled: Bool {
        get {
            if defaults.object(forKey: Key.rosettaEnabled) == nil {
                return true
            }
            return defaults.bool(forKey: Key.rosettaEnabled)
        }
        set {
            defaults.set(newValue, forKey: Key.rosettaEnabled)
        }
    }

    var hardwareSummary: String {
        "\(cpuCount) Cores · \(memorySizeGiB) GB RAM"
    }

    func resetToDefaults() {
        defaults.removeObject(forKey: Key.cpuCount)
        defaults.removeObject(forKey: Key.memorySizeGiB)
        defaults.removeObject(forKey: Key.diskSizeGiB)
        defaults.removeObject(forKey: Key.capturesSystemKeys)
        defaults.removeObject(forKey: Key.sharedFolderEnabled)
        defaults.removeObject(forKey: Key.sharedFolderPath)
        defaults.removeObject(forKey: Key.rosettaEnabled)
    }
}
