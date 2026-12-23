//
//  VMBundle.swift
//  Linux
//
//  Created by Bengin Sternas on 23.12.26.
//

import Foundation

/// Manages file paths, validation, and lifecycle of the Linux virtual machine bundle on disk.
struct VMBundle {
    let bundleURL: URL

    var diskImageURL: URL { bundleURL.appendingPathComponent("Disk.img", isDirectory: false) }
    var efiVariableStoreURL: URL { bundleURL.appendingPathComponent("NVRAM", isDirectory: false) }
    var machineIdentifierURL: URL { bundleURL.appendingPathComponent("MachineIdentifier", isDirectory: false) }
    var savedStateURL: URL { bundleURL.appendingPathComponent("SaveState.vzvmsave", isDirectory: false) }

    var hasSavedState: Bool {
        FileManager.default.fileExists(atPath: savedStateURL.path)
    }

    enum State {
        case missing
        case complete
        case incomplete(missingFiles: [String])
    }

    static var baseDirectoryURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Virtual Machines", isDirectory: true)
            .appendingPathComponent("Linux", isDirectory: true)
    }

    static var `default`: VMBundle {
        VMBundle(bundleURL: baseDirectoryURL.appendingPathComponent("GUI Linux VM.bundle", isDirectory: true))
    }

    static var defaultSharedDirectoryURL: URL {
        baseDirectoryURL.appendingPathComponent("Shared", isDirectory: true)
    }

    var state: State {
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: bundleURL.path) else {
            return .missing
        }

        let requiredFiles: [(name: String, url: URL)] = [
            ("Disk.img", diskImageURL),
            ("NVRAM", efiVariableStoreURL),
            ("MachineIdentifier", machineIdentifierURL),
        ]

        let missing = requiredFiles
            .filter { !fileManager.fileExists(atPath: $0.url.path) }
            .map(\.name)

        return missing.isEmpty ? .complete : .incomplete(missingFiles: missing)
    }

    /// Creates the bundle directory and pre-allocates a sparse primary disk image.
    func createBundleAndDisk(diskSizeBytes: UInt64) throws {
        try FileManager.default.createDirectory(
            at: bundleURL,
            withIntermediateDirectories: true
        )

        guard FileManager.default.createFile(
            atPath: diskImageURL.path,
            contents: nil,
            attributes: nil
        ) else {
            throw VMError.diskCreationFailed(diskImageURL)
        }

        let diskFileHandle = try FileHandle(forWritingTo: diskImageURL)
        defer {
            try? diskFileHandle.close()
        }

        try diskFileHandle.truncate(atOffset: diskSizeBytes)
    }

    func removeSavedState() {
        if hasSavedState {
            try? FileManager.default.removeItem(at: savedStateURL)
        }
    }

    func remove() throws {
        if FileManager.default.fileExists(atPath: bundleURL.path) {
            try FileManager.default.removeItem(at: bundleURL)
        }
    }
}

enum VMError: LocalizedError {
    case diskCreationFailed(URL)
    case missingInstallerISO
    case invalidMachineIdentifier(URL)
    case missingEFIVariableStore(URL)
    case missingMainWindow

    var errorDescription: String? {
        switch self {
        case let .diskCreationFailed(url):
            return "Failed to create the virtual disk image at \(url.path)."
        case .missingInstallerISO:
            return "No Linux installation ISO image was selected."
        case let .invalidMachineIdentifier(url):
            return "The machine identifier at \(url.path) is missing or corrupted."
        case let .missingEFIVariableStore(url):
            return "The EFI NVRAM variable store at \(url.path) does not exist."
        case .missingMainWindow:
            return "Failed to locate the main application window for displaying the virtual machine."
        }
    }
}
