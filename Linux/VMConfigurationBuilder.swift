//
//  VMConfigurationBuilder.swift
//  Linux
//
//  Created by Bengin Sternas on 23.12.26.
//

import Foundation
import OSLog
import Virtualization

/// Builds and validates `VZVirtualMachineConfiguration` instances for ARM64/x86 Linux guests.
struct VMConfigurationBuilder {

    static let sharedFolderMountTag = "share"

    private let bundle: VMBundle
    private let settings: VMSettings
    private let logger: Logger

    init(
        bundle: VMBundle,
        settings: VMSettings = .shared,
        logger: Logger = Logger(
            subsystem: Bundle.main.bundleIdentifier ?? "com.benginsternas.Linux",
            category: "Configuration"
        )
    ) {
        self.bundle = bundle
        self.settings = settings
        self.logger = logger
    }

    func buildConfiguration(needsInstall: Bool, installerISOURL: URL?) throws -> VZVirtualMachineConfiguration {
        let configuration = VZVirtualMachineConfiguration()
        configuration.cpuCount = settings.cpuCount
        configuration.memorySize = settings.memorySizeBytes

        let platform = VZGenericPlatformConfiguration()
        let bootloader = VZEFIBootLoader()
        var storageDevices: [VZStorageDeviceConfiguration] = []

        if needsInstall {
            guard let installerISOURL else {
                throw VMError.missingInstallerISO
            }
            platform.machineIdentifier = try createAndSaveMachineIdentifier()
            bootloader.variableStore = try createEFIVariableStore()
            storageDevices.append(try createInstallerUSBDevice(isoURL: installerISOURL))
        } else {
            platform.machineIdentifier = try retrieveMachineIdentifier()
            bootloader.variableStore = try retrieveEFIVariableStore()
        }

        configuration.platform = platform
        configuration.bootLoader = bootloader

        storageDevices.append(try createMainBlockDevice())
        configuration.storageDevices = storageDevices

        configuration.networkDevices = [createNetworkDevice()]
        configuration.graphicsDevices = [createGraphicsDevice()]
        configuration.audioDevices = [createAudioDevice()]
        configuration.entropyDevices = [VZVirtioEntropyDeviceConfiguration()]
        configuration.memoryBalloonDevices = [VZVirtioTraditionalMemoryBalloonDeviceConfiguration()]
        configuration.keyboards = [VZUSBKeyboardConfiguration()]
        configuration.pointingDevices = [VZUSBScreenCoordinatePointingDeviceConfiguration()]
        configuration.consoleDevices = [createSpiceAgentConsoleDevice()]
        configuration.directorySharingDevices = createDirectorySharingDevices()

        try configuration.validate()
        logger.info("Validated VM configuration (\(self.settings.hardwareSummary, privacy: .public)).")
        return configuration
    }

    /// Checks whether the given validated configuration supports saving and restoring VM state.
    func supportsSaveRestore(_ configuration: VZVirtualMachineConfiguration) -> Bool {
        do {
            try configuration.validateSaveRestoreSupport()
            return true
        } catch {
            logger.info("Save/restore state unavailable for this configuration: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    // MARK: - Platform & Persistence

    private func createAndSaveMachineIdentifier() throws -> VZGenericMachineIdentifier {
        let machineIdentifier = VZGenericMachineIdentifier()
        try machineIdentifier.dataRepresentation.write(to: bundle.machineIdentifierURL, options: .atomic)
        return machineIdentifier
    }

    private func retrieveMachineIdentifier() throws -> VZGenericMachineIdentifier {
        let data = try Data(contentsOf: bundle.machineIdentifierURL)
        guard let machineIdentifier = VZGenericMachineIdentifier(dataRepresentation: data) else {
            throw VMError.invalidMachineIdentifier(bundle.machineIdentifierURL)
        }
        return machineIdentifier
    }

    private func createEFIVariableStore() throws -> VZEFIVariableStore {
        return try VZEFIVariableStore(creatingVariableStoreAt: bundle.efiVariableStoreURL)
    }

    private func retrieveEFIVariableStore() throws -> VZEFIVariableStore {
        guard FileManager.default.fileExists(atPath: bundle.efiVariableStoreURL.path) else {
            throw VMError.missingEFIVariableStore(bundle.efiVariableStoreURL)
        }
        return VZEFIVariableStore(url: bundle.efiVariableStoreURL)
    }

    // MARK: - Storage Devices

    private func createMainBlockDevice() throws -> VZVirtioBlockDeviceConfiguration {
        let attachment = try VZDiskImageStorageDeviceAttachment(
            url: bundle.diskImageURL,
            readOnly: false
        )
        return VZVirtioBlockDeviceConfiguration(attachment: attachment)
    }

    private func createInstallerUSBDevice(isoURL: URL) throws -> VZUSBMassStorageDeviceConfiguration {
        let attachment = try VZDiskImageStorageDeviceAttachment(url: isoURL, readOnly: true)
        return VZUSBMassStorageDeviceConfiguration(attachment: attachment)
    }

    // MARK: - Paravirtualized Devices

    private func createNetworkDevice() -> VZVirtioNetworkDeviceConfiguration {
        let networkDevice = VZVirtioNetworkDeviceConfiguration()
        networkDevice.attachment = VZNATNetworkDeviceAttachment()
        return networkDevice
    }

    private func createGraphicsDevice() -> VZVirtioGraphicsDeviceConfiguration {
        let graphicsDevice = VZVirtioGraphicsDeviceConfiguration()
        graphicsDevice.scanouts = [
            VZVirtioGraphicsScanoutConfiguration(widthInPixels: 1280, heightInPixels: 720)
        ]
        return graphicsDevice
    }

    /// Combines microphone input and speaker output into a single Virtio sound device
    /// so Linux PipeWire/PulseAudio sees one clean bidirectional audio card.
    private func createAudioDevice() -> VZVirtioSoundDeviceConfiguration {
        let audioDevice = VZVirtioSoundDeviceConfiguration()

        let inputStream = VZVirtioSoundDeviceInputStreamConfiguration()
        inputStream.source = VZHostAudioInputStreamSource()

        let outputStream = VZVirtioSoundDeviceOutputStreamConfiguration()
        outputStream.sink = VZHostAudioOutputStreamSink()

        audioDevice.streams = [inputStream, outputStream]
        return audioDevice
    }

    private func createSpiceAgentConsoleDevice() -> VZVirtioConsoleDeviceConfiguration {
        let consoleDevice = VZVirtioConsoleDeviceConfiguration()
        let spiceAgentPort = VZVirtioConsolePortConfiguration()
        spiceAgentPort.name = VZSpiceAgentPortAttachment.spiceAgentPortName

        let spiceAttachment = VZSpiceAgentPortAttachment()
        spiceAttachment.sharesClipboard = true
        spiceAgentPort.attachment = spiceAttachment

        consoleDevice.ports[0] = spiceAgentPort
        return consoleDevice
    }

    // MARK: - Directory Sharing (VirtioFS)

    private func createDirectorySharingDevices() -> [VZDirectorySharingDeviceConfiguration] {
        guard settings.sharedFolderEnabled, let sharedFolderDevice = createSharedFolderDevice() else {
            return []
        }
        return [sharedFolderDevice]
    }

    private func createSharedFolderDevice() -> VZVirtioFileSystemDeviceConfiguration? {
        let sharedURL = settings.sharedFolderURL
        do {
            try FileManager.default.createDirectory(at: sharedURL, withIntermediateDirectories: true)
            try VZVirtioFileSystemDeviceConfiguration.validateTag(Self.sharedFolderMountTag)

            let sharedDirectory = VZSharedDirectory(url: sharedURL, readOnly: false)
            let singleDirectoryShare = VZSingleDirectoryShare(directory: sharedDirectory)

            let sharingDevice = VZVirtioFileSystemDeviceConfiguration(tag: Self.sharedFolderMountTag)
            sharingDevice.share = singleDirectoryShare
            logger.info("Attached VirtioFS shared folder '\(Self.sharedFolderMountTag, privacy: .public)' -> \(sharedURL.path, privacy: .public)")
            return sharingDevice
        } catch {
            logger.warning("Skipping VirtioFS shared folder at \(sharedURL.path, privacy: .public): \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }
}
