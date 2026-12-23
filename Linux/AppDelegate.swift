//
//  AppDelegate.swift
//  Linux
//
//  Created by Bengin Sternas on 26.05.26.
//  Copyright © 2026 Bengin Sternas. All rights reserved.
//

import Cocoa
import Darwin
import OSLog
import UniformTypeIdentifiers
import Virtualization

// MARK: - VM Bundle Paths & Validation

private struct VMBundle {
    let bundleURL: URL

    var diskImageURL: URL { bundleURL.appendingPathComponent("Disk.img", isDirectory: false) }
    var efiVariableStoreURL: URL { bundleURL.appendingPathComponent("NVRAM", isDirectory: false) }
    var machineIdentifierURL: URL { bundleURL.appendingPathComponent("MachineIdentifier", isDirectory: false) }

    enum State {
        case missing
        case complete
        case incomplete(missingFiles: [String])
    }

    static var `default`: VMBundle {
        let url = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Virtual Machines", isDirectory: true)
            .appendingPathComponent("Linux", isDirectory: true)
            .appendingPathComponent("GUI Linux VM.bundle", isDirectory: true)
        return VMBundle(bundleURL: url)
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
}

// MARK: - VM Errors

private enum VMError: LocalizedError {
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

@main
class AppDelegate: NSObject, NSApplicationDelegate, VZVirtualMachineDelegate {

    // MARK: - Constants

    private static let defaultDiskSizeBytes: UInt64 = 64 * 1024 * 1024 * 1024 // 64 GiB
    private static let defaultMemorySizeBytes: UInt64 = 4 * 1024 * 1024 * 1024 // 4 GiB
    private static let gracefulShutdownTimeoutSeconds: Int = 15

    // MARK: - Private Properties

    private let logger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "com.benginsternas.Linux",
        category: "VirtualMachine"
    )

    private let vmBundle = VMBundle.default
    private var virtualMachine: VZVirtualMachine?
    private var shutdownTimeoutTask: Task<Void, Never>?
    private var isTerminating = false

    // MARK: - VM Bundle & Disk Initialization

    /// Creates the virtual machine bundle directory and its 64 GiB sparse primary disk image.
    private func createVMBundleAndDisk() throws {
        try FileManager.default.createDirectory(
            at: vmBundle.bundleURL,
            withIntermediateDirectories: true
        )

        guard FileManager.default.createFile(
            atPath: vmBundle.diskImageURL.path,
            contents: nil,
            attributes: nil
        ) else {
            throw VMError.diskCreationFailed(vmBundle.diskImageURL)
        }

        let diskFileHandle = try FileHandle(forWritingTo: vmBundle.diskImageURL)
        defer {
            try? diskFileHandle.close()
        }

        try diskFileHandle.truncate(atOffset: Self.defaultDiskSizeBytes)
    }

    // MARK: - Virtual Device Configurations

    private func createBlockDeviceConfiguration() throws -> VZVirtioBlockDeviceConfiguration {
        let mainDiskAttachment = try VZDiskImageStorageDeviceAttachment(
            url: vmBundle.diskImageURL,
            readOnly: false
        )
        return VZVirtioBlockDeviceConfiguration(attachment: mainDiskAttachment)
    }

    /// Computes the CPU count for the guest VM based on physical performance cores.
    ///
    /// Dynamically queries physical performance cores (P-Cores) on Apple Silicon to ensure threads execute
    /// primarily on high-speed hardware blocks, avoiding scheduling overhead with efficiency (E) cores.
    private func computeCPUCount() -> Int {
        var performanceCores: Int32 = 0
        var size = MemoryLayout<Int32>.size
        let result = sysctlbyname("hw.perflevel0.physicalcpu", &performanceCores, &size, nil, 0)

        var virtualCPUCount: Int
        if result == 0 && performanceCores > 0 {
            virtualCPUCount = Int(performanceCores)
        } else {
            let totalAvailableCPUs = ProcessInfo.processInfo.processorCount
            virtualCPUCount = totalAvailableCPUs <= 1 ? 1 : totalAvailableCPUs - 1
        }

        virtualCPUCount = max(virtualCPUCount, VZVirtualMachineConfiguration.minimumAllowedCPUCount)
        virtualCPUCount = min(virtualCPUCount, VZVirtualMachineConfiguration.maximumAllowedCPUCount)

        return virtualCPUCount
    }

    /// Computes the RAM allocation for the guest VM.
    private func computeMemorySize() -> UInt64 {
        var memorySize = Self.defaultMemorySizeBytes
        memorySize = max(memorySize, VZVirtualMachineConfiguration.minimumAllowedMemorySize)
        memorySize = min(memorySize, VZVirtualMachineConfiguration.maximumAllowedMemorySize)

        return memorySize
    }

    private func createAndSaveMachineIdentifier() throws -> VZGenericMachineIdentifier {
        let machineIdentifier = VZGenericMachineIdentifier()
        try machineIdentifier.dataRepresentation.write(to: vmBundle.machineIdentifierURL, options: .atomic)
        return machineIdentifier
    }

    private func retrieveMachineIdentifier() throws -> VZGenericMachineIdentifier {
        let data = try Data(contentsOf: vmBundle.machineIdentifierURL)
        guard let machineIdentifier = VZGenericMachineIdentifier(dataRepresentation: data) else {
            throw VMError.invalidMachineIdentifier(vmBundle.machineIdentifierURL)
        }
        return machineIdentifier
    }

    private func createEFIVariableStore() throws -> VZEFIVariableStore {
        return try VZEFIVariableStore(creatingVariableStoreAt: vmBundle.efiVariableStoreURL)
    }

    private func retrieveEFIVariableStore() throws -> VZEFIVariableStore {
        guard FileManager.default.fileExists(atPath: vmBundle.efiVariableStoreURL.path) else {
            throw VMError.missingEFIVariableStore(vmBundle.efiVariableStoreURL)
        }
        return VZEFIVariableStore(url: vmBundle.efiVariableStoreURL)
    }

    private func createUSBMassStorageDeviceConfiguration(isoURL: URL) throws -> VZUSBMassStorageDeviceConfiguration {
        let installerDiskAttachment = try VZDiskImageStorageDeviceAttachment(url: isoURL, readOnly: true)
        return VZUSBMassStorageDeviceConfiguration(attachment: installerDiskAttachment)
    }

    private func createNetworkDeviceConfiguration() -> VZVirtioNetworkDeviceConfiguration {
        let networkDevice = VZVirtioNetworkDeviceConfiguration()
        networkDevice.attachment = VZNATNetworkDeviceAttachment()
        return networkDevice
    }

    private func createGraphicsDeviceConfiguration() -> VZVirtioGraphicsDeviceConfiguration {
        let graphicsDevice = VZVirtioGraphicsDeviceConfiguration()
        graphicsDevice.scanouts = [
            VZVirtioGraphicsScanoutConfiguration(widthInPixels: 1280, heightInPixels: 720)
        ]
        return graphicsDevice
    }

    private func createInputAudioDeviceConfiguration() -> VZVirtioSoundDeviceConfiguration {
        let inputAudioDevice = VZVirtioSoundDeviceConfiguration()
        let inputStream = VZVirtioSoundDeviceInputStreamConfiguration()
        inputStream.source = VZHostAudioInputStreamSource()
        inputAudioDevice.streams = [inputStream]
        return inputAudioDevice
    }

    private func createOutputAudioDeviceConfiguration() -> VZVirtioSoundDeviceConfiguration {
        let outputAudioDevice = VZVirtioSoundDeviceConfiguration()
        let outputStream = VZVirtioSoundDeviceOutputStreamConfiguration()
        outputStream.sink = VZHostAudioOutputStreamSink()
        outputAudioDevice.streams = [outputStream]
        return outputAudioDevice
    }

    private func createSpiceAgentConsoleDeviceConfiguration() -> VZVirtioConsoleDeviceConfiguration {
        let consoleDevice = VZVirtioConsoleDeviceConfiguration()
        let spiceAgentPort = VZVirtioConsolePortConfiguration()
        spiceAgentPort.name = VZSpiceAgentPortAttachment.spiceAgentPortName

        let spiceAttachment = VZSpiceAgentPortAttachment()
        spiceAttachment.sharesClipboard = true
        spiceAgentPort.attachment = spiceAttachment

        consoleDevice.ports[0] = spiceAgentPort
        return consoleDevice
    }

    private func createEntropyDeviceConfiguration() -> VZVirtioEntropyDeviceConfiguration {
        return VZVirtioEntropyDeviceConfiguration()
    }

    // MARK: - VM Creation and Startup

    private func buildVirtualMachine(needsInstall: Bool, installerISOURL: URL?) throws -> VZVirtualMachine {
        let configuration = VZVirtualMachineConfiguration()
        configuration.cpuCount = computeCPUCount()
        configuration.memorySize = computeMemorySize()

        let platform = VZGenericPlatformConfiguration()
        let bootloader = VZEFIBootLoader()
        var disks: [VZStorageDeviceConfiguration] = []

        if needsInstall {
            guard let installerISOURL else {
                throw VMError.missingInstallerISO
            }
            platform.machineIdentifier = try createAndSaveMachineIdentifier()
            bootloader.variableStore = try createEFIVariableStore()
            disks.append(try createUSBMassStorageDeviceConfiguration(isoURL: installerISOURL))
        } else {
            platform.machineIdentifier = try retrieveMachineIdentifier()
            bootloader.variableStore = try retrieveEFIVariableStore()
        }

        configuration.platform = platform
        configuration.bootLoader = bootloader

        disks.append(try createBlockDeviceConfiguration())
        configuration.storageDevices = disks

        configuration.networkDevices = [createNetworkDeviceConfiguration()]
        configuration.graphicsDevices = [createGraphicsDeviceConfiguration()]
        configuration.audioDevices = [
            createInputAudioDeviceConfiguration(),
            createOutputAudioDeviceConfiguration(),
        ]
        configuration.entropyDevices = [createEntropyDeviceConfiguration()]
        configuration.keyboards = [VZUSBKeyboardConfiguration()]
        configuration.pointingDevices = [VZUSBScreenCoordinatePointingDeviceConfiguration()]
        configuration.consoleDevices = [createSpiceAgentConsoleDeviceConfiguration()]

        try configuration.validate()
        return VZVirtualMachine(configuration: configuration)
    }

    private var mainWindow: NSWindow? {
        NSApp.windows.first(where: { $0.contentViewController is ViewController })
            ?? NSApp.windows.first(where: { $0.isKeyWindow || $0.isVisible })
            ?? NSApp.windows.first
    }

    private func attachToMainView(_ vm: VZVirtualMachine) throws {
        guard let window = mainWindow else {
            throw VMError.missingMainWindow
        }

        if let viewController = window.contentViewController as? ViewController {
            viewController.attach(virtualMachine: vm)
            return
        }

        // Programmatic fallback if the storyboard's contentViewController was customized or replaced.
        guard let contentView = window.contentView else {
            throw VMError.missingMainWindow
        }

        let vmView = VZVirtualMachineView(frame: contentView.bounds)
        vmView.autoresizingMask = [.width, .height]
        vmView.automaticallyReconfiguresDisplay = true
        vmView.virtualMachine = vm
        contentView.addSubview(vmView)
    }

    private func configureAndStartVirtualMachine(needsInstall: Bool, installerISOURL: URL?) {
        Task {
            var createdBundleDuringSetup = false
            do {
                if needsInstall {
                    try createVMBundleAndDisk()
                    createdBundleDuringSetup = true
                }

                let vm = try buildVirtualMachine(needsInstall: needsInstall, installerISOURL: installerISOURL)
                try attachToMainView(vm)

                vm.delegate = self
                self.virtualMachine = vm

                try await vm.start()
                logger.info("Virtual machine started successfully.")
            } catch {
                logger.error("Failed to start virtual machine: \(error.localizedDescription, privacy: .public)")

                if createdBundleDuringSetup {
                    try? FileManager.default.removeItem(at: vmBundle.bundleURL)
                    logger.info("Cleaned up incomplete VM bundle after failed setup.")
                }

                presentErrorAlert(
                    title: "Unable to Start Virtual Machine",
                    message: error.localizedDescription
                )
                NSApp.terminate(nil)
            }
        }
    }

    // MARK: - First-Run ISO Selection & Incomplete Bundle Recovery

    private func promptForInstallerISO() {
        let openPanel = NSOpenPanel()
        openPanel.title = "Select Linux Installation ISO"
        openPanel.message = "Choose an ARM64 Linux installer ISO image to set up your virtual machine."
        openPanel.canChooseFiles = true
        openPanel.allowsMultipleSelection = false
        openPanel.canChooseDirectories = false
        openPanel.canCreateDirectories = false

        if let isoType = UTType(filenameExtension: "iso") {
            openPanel.allowedContentTypes = [isoType]
        }

        openPanel.begin { [weak self] result in
            guard let self else { return }

            guard result == .OK, let selectedURL = openPanel.url else {
                self.logger.info("ISO selection cancelled by user; exiting cleanly.")
                NSApp.terminate(nil)
                return
            }

            self.configureAndStartVirtualMachine(needsInstall: true, installerISOURL: selectedURL)
        }
    }

    private func handleIncompleteBundle(missingFiles: [String]) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Incomplete Virtual Machine Bundle"
        alert.informativeText = """
            The VM bundle at \(vmBundle.bundleURL.path) is missing required files (\(missingFiles.joined(separator: ", "))).

            You can reset the incomplete bundle and start a fresh installation, or quit to inspect the directory manually.
            """
        let resetButton = alert.addButton(withTitle: "Reset & Install Fresh")
        resetButton.hasDestructiveAction = true
        alert.addButton(withTitle: "Quit")

        let response = alert.runModal()
        if response == .alertFirstButtonReturn {
            do {
                try FileManager.default.removeItem(at: vmBundle.bundleURL)
                promptForInstallerISO()
            } catch {
                presentErrorAlert(
                    title: "Failed to Reset VM Bundle",
                    message: error.localizedDescription
                )
                NSApp.terminate(nil)
            }
        } else {
            NSApp.terminate(nil)
        }
    }

    // MARK: - Shutdown Timeout & Alerts

    private func scheduleShutdownTimeout() {
        shutdownTimeoutTask?.cancel()
        shutdownTimeoutTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.gracefulShutdownTimeoutSeconds))
            guard !Task.isCancelled, let self, self.isTerminating else { return }
            guard let vm = self.virtualMachine, vm.state == .running || vm.state == .starting else { return }

            self.logger.warning("Graceful shutdown timed out after \(Self.gracefulShutdownTimeoutSeconds)s.")
            self.presentShutdownTimeoutAlert()
        }
    }

    private func cancelShutdownTimeout() {
        shutdownTimeoutTask?.cancel()
        shutdownTimeoutTask = nil
    }

    private func dismissAttachedSheetIfNeeded() {
        if let window = mainWindow, let sheet = window.attachedSheet {
            window.endSheet(sheet)
        }
    }

    private func presentShutdownTimeoutAlert() {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Virtual Machine Is Still Shutting Down"
        alert.informativeText = "The Linux guest has not responded to the graceful shutdown request yet. Force stopping may cause unsaved data loss."

        let forceStopButton = alert.addButton(withTitle: "Force Stop")
        forceStopButton.hasDestructiveAction = true
        alert.addButton(withTitle: "Keep Waiting")
        alert.addButton(withTitle: "Cancel Quit")

        let handleResponse: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard let self, self.isTerminating else { return }

            switch response {
            case .alertFirstButtonReturn:
                self.forceStopAndTerminate()
            case .alertSecondButtonReturn:
                self.scheduleShutdownTimeout()
            default:
                self.isTerminating = false
                self.cancelShutdownTimeout()
                NSApp.reply(toApplicationShouldTerminate: false)
            }
        }

        if let window = mainWindow {
            alert.beginSheetModal(for: window, completionHandler: handleResponse)
        } else {
            handleResponse(alert.runModal())
        }
    }

    private func forceStopAndTerminate() {
        cancelShutdownTimeout()

        guard let vm = virtualMachine, vm.canStop else {
            NSApp.reply(toApplicationShouldTerminate: true)
            return
        }

        Task {
            do {
                try await vm.stop()
                logger.info("Virtual machine force-stopped.")
            } catch {
                logger.error("Failed to force-stop virtual machine: \(error.localizedDescription, privacy: .public)")
            }
            NSApp.reply(toApplicationShouldTerminate: true)
        }
    }

    private func presentErrorAlert(title: String, message: String) {
        let alert = NSAlert()
        alert.alertStyle = .critical
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }

    // MARK: - NSApplicationDelegate

    func applicationDidFinishLaunching(_ aNotification: Notification) {
        NSApp.activate(ignoringOtherApps: true)

        switch vmBundle.state {
        case .missing:
            promptForInstallerISO()
        case .complete:
            configureAndStartVirtualMachine(needsInstall: false, installerISOURL: nil)
        case let .incomplete(missingFiles):
            handleIncompleteBundle(missingFiles: missingFiles)
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        return true
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if isTerminating {
            return .terminateLater
        }

        guard let vm = virtualMachine, vm.state == .running || vm.state == .starting else {
            return .terminateNow
        }

        if vm.canRequestStop {
            do {
                isTerminating = true
                try vm.requestStop()
                logger.info("Sent graceful ACPI shutdown request to guest OS.")
                scheduleShutdownTimeout()
                return .terminateLater
            } catch {
                logger.error("Failed to request graceful stop: \(error.localizedDescription, privacy: .public)")
                isTerminating = false
            }
        }

        if vm.canStop {
            isTerminating = true
            forceStopAndTerminate()
            return .terminateLater
        }

        return .terminateNow
    }

    // MARK: - VZVirtualMachineDelegate

    func virtualMachine(_ virtualMachine: VZVirtualMachine, didStopWithError error: Error) {
        logger.error("Virtual machine encountered runtime error: \(error.localizedDescription, privacy: .public)")
        cancelShutdownTimeout()
        dismissAttachedSheetIfNeeded()

        presentErrorAlert(
            title: "Virtual Machine Stopped Unexpectedly",
            message: error.localizedDescription
        )

        if isTerminating {
            NSApp.reply(toApplicationShouldTerminate: true)
        } else {
            NSApp.terminate(nil)
        }
    }

    func guestDidStop(_ virtualMachine: VZVirtualMachine) {
        logger.info("Guest OS gracefully shut down the virtual machine.")
        cancelShutdownTimeout()
        dismissAttachedSheetIfNeeded()

        if isTerminating {
            NSApp.reply(toApplicationShouldTerminate: true)
        } else {
            NSApp.terminate(nil)
        }
    }

    func virtualMachine(
        _ virtualMachine: VZVirtualMachine,
        networkDevice: VZNetworkDevice,
        attachmentWasDisconnectedWithError error: Error
    ) {
        logger.warning("Network attachment disconnected: \(error.localizedDescription, privacy: .public)")
    }
}
