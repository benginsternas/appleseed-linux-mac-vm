//
//  AppDelegate.swift
//  Linux
//
//  Created by Bengin Sternas on 26.05.26.
//  Copyright © 2026 Bengin Sternas. All rights reserved.
//

import Cocoa
import OSLog
import UniformTypeIdentifiers
import Virtualization

@main
class AppDelegate: NSObject, NSApplicationDelegate, VZVirtualMachineDelegate, NSMenuItemValidation {

    // MARK: - Constants

    private static let gracefulShutdownTimeoutSeconds: Int = 15
    private static let projectRepositoryURL = URL(string: "https://github.com/benginsternas/appleseed-linux-mac-vm")!

    // MARK: - Properties

    private let logger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "com.benginsternas.Linux",
        category: "VirtualMachine"
    )

    private let vmBundle = VMBundle.default
    private let settings = VMSettings.shared
    private lazy var configurationBuilder = VMConfigurationBuilder(bundle: vmBundle, settings: settings)

    private var virtualMachine: VZVirtualMachine?
    private var shutdownTimeoutTask: Task<Void, Never>?
    private var supportsSaveRestore = false
    private var isSavingState = false
    private var isTerminating = false
    private var isReinstalling = false

    private lazy var settingsWindowController: SettingsWindowController = {
        SettingsWindowController(settings: settings) { [weak self] capturesSystemKeys in
            self?.mainViewController?.setCapturesSystemKeys(capturesSystemKeys)
        }
    }()

    // MARK: - Window & View Access

    private var mainWindow: NSWindow? {
        NSApp.windows.first(where: { $0.contentViewController is ViewController })
            ?? NSApp.windows.first(where: { $0.isKeyWindow || $0.isVisible })
            ?? NSApp.windows.first
    }

    private var mainViewController: ViewController? {
        mainWindow?.contentViewController as? ViewController
    }

    private func attachToMainView(_ vm: VZVirtualMachine) throws {
        guard let window = mainWindow else {
            throw VMError.missingMainWindow
        }

        if let viewController = window.contentViewController as? ViewController {
            viewController.attach(virtualMachine: vm)
            viewController.updateWindowSubtitle(settings.hardwareSummary)
            return
        }

        // Programmatic fallback if the storyboard's contentViewController was replaced.
        guard let contentView = window.contentView else {
            throw VMError.missingMainWindow
        }

        let vmView = VZVirtualMachineView(frame: contentView.bounds)
        vmView.autoresizingMask = [.width, .height]
        vmView.automaticallyReconfiguresDisplay = true
        vmView.capturesSystemKeys = settings.capturesSystemKeys
        vmView.virtualMachine = vm
        contentView.addSubview(vmView)
        window.subtitle = settings.hardwareSummary
    }

    // MARK: - VM Lifecycle

    private func configureAndStartVirtualMachine(needsInstall: Bool, installerISOURL: URL?) {
        Task {
            var createdBundleDuringSetup = false
            do {
                if needsInstall {
                    try vmBundle.createBundleAndDisk(diskSizeBytes: settings.diskSizeBytes)
                    createdBundleDuringSetup = true
                }

                let configuration = try configurationBuilder.buildConfiguration(
                    needsInstall: needsInstall,
                    installerISOURL: installerISOURL
                )

                let vm = VZVirtualMachine(configuration: configuration)
                try attachToMainView(vm)

                self.supportsSaveRestore = configurationBuilder.supportsSaveRestore(configuration)
                vm.delegate = self
                self.virtualMachine = vm

                if !needsInstall && supportsSaveRestore && vmBundle.hasSavedState {
                    mainViewController?.updateWindowSubtitle("Restoring Saved State…")
                    do {
                        try await vm.restoreMachineStateFrom(url: vmBundle.savedStateURL)
                        vmBundle.removeSavedState()
                        try await vm.resume()
                        mainViewController?.updateWindowSubtitle(settings.hardwareSummary)
                        isReinstalling = false
                        logger.info("Virtual machine restored from saved state.")
                        return
                    } catch {
                        logger.warning("Failed to restore saved state; falling back to clean boot: \(error.localizedDescription, privacy: .public)")
                        vmBundle.removeSavedState()
                        mainViewController?.updateWindowSubtitle(settings.hardwareSummary)
                    }
                } else if vmBundle.hasSavedState {
                    vmBundle.removeSavedState()
                }

                try await vm.start()
                isReinstalling = false
                logger.info("Virtual machine started successfully.")
            } catch {
                logger.error("Failed to start virtual machine: \(error.localizedDescription, privacy: .public)")

                if createdBundleDuringSetup {
                    try? vmBundle.remove()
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
                try vmBundle.remove()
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

    // MARK: - Menu Actions

    @IBAction func openSettings(_ sender: Any?) {
        settingsWindowController.showSettings()
    }

    @IBAction func togglePauseResume(_ sender: Any?) {
        guard let vm = virtualMachine else { return }

        Task {
            do {
                if vm.canPause {
                    try await vm.pause()
                    mainViewController?.updateWindowSubtitle("Paused · \(settings.hardwareSummary)")
                    logger.info("Virtual machine paused.")
                } else if vm.canResume {
                    try await vm.resume()
                    mainViewController?.updateWindowSubtitle(settings.hardwareSummary)
                    logger.info("Virtual machine resumed.")
                }
            } catch {
                logger.error("Failed to toggle pause/resume: \(error.localizedDescription, privacy: .public)")
                presentErrorAlert(
                    title: "Unable to Change VM State",
                    message: error.localizedDescription
                )
            }
        }
    }

    @IBAction func saveStateAndQuit(_ sender: Any?) {
        guard let vm = virtualMachine, supportsSaveRestore, !isSavingState, !isTerminating else { return }

        isSavingState = true
        mainViewController?.updateWindowSubtitle("Saving VM State…")

        Task {
            do {
                if vm.canPause {
                    try await vm.pause()
                }

                vmBundle.removeSavedState()
                try await vm.saveMachineStateTo(url: vmBundle.savedStateURL)
                logger.info("Saved virtual machine state to \(self.vmBundle.savedStateURL.path, privacy: .public).")

                isSavingState = false
                if isTerminating {
                    NSApp.reply(toApplicationShouldTerminate: true)
                } else {
                    NSApp.terminate(nil)
                }
            } catch {
                logger.error("Failed to save VM state: \(error.localizedDescription, privacy: .public)")
                vmBundle.removeSavedState()
                isSavingState = false

                if vm.canResume {
                    try? await vm.resume()
                }
                mainViewController?.updateWindowSubtitle(settings.hardwareSummary)

                presentErrorAlert(
                    title: "Unable to Save VM State",
                    message: error.localizedDescription
                )

                if isTerminating {
                    isTerminating = false
                    NSApp.reply(toApplicationShouldTerminate: false)
                }
            }
        }
    }

    @IBAction func gracefulShutdown(_ sender: Any?) {
        guard let vm = virtualMachine, vm.canRequestStop else { return }

        do {
            try vm.requestStop()
            mainViewController?.updateWindowSubtitle("Shutting Down…")
            logger.info("User triggered graceful ACPI shutdown from menu.")
        } catch {
            logger.error("Failed to send graceful shutdown: \(error.localizedDescription, privacy: .public)")
            presentErrorAlert(
                title: "Shutdown Request Failed",
                message: error.localizedDescription
            )
        }
    }

    @IBAction func forceStopVM(_ sender: Any?) {
        guard let vm = virtualMachine, vm.canStop else { return }

        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Force Stop Virtual Machine?"
        alert.informativeText = "Force stopping powers off the Linux guest immediately and may cause unsaved data loss."
        let stopButton = alert.addButton(withTitle: "Force Stop")
        stopButton.hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")

        guard alert.runModal() == .alertFirstButtonReturn else { return }

        Task {
            do {
                try await vm.stop()
                logger.info("Virtual machine force-stopped from menu.")
                NSApp.terminate(nil)
            } catch {
                logger.error("Failed to force-stop VM: \(error.localizedDescription, privacy: .public)")
                presentErrorAlert(
                    title: "Force Stop Failed",
                    message: error.localizedDescription
                )
            }
        }
    }

    @IBAction func toggleCaptureSystemKeys(_ sender: Any?) {
        let newState = !settings.capturesSystemKeys
        mainViewController?.setCapturesSystemKeys(newState)
        logger.info("Capture system keys toggled to \(newState).")
    }

    @IBAction func revealVMBundle(_ sender: Any?) {
        let targetURL = FileManager.default.fileExists(atPath: vmBundle.bundleURL.path)
            ? vmBundle.bundleURL
            : VMBundle.baseDirectoryURL
        NSWorkspace.shared.activateFileViewerSelecting([targetURL])
    }

    @IBAction func revealSharedFolder(_ sender: Any?) {
        let url = settings.sharedFolderURL
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    @IBAction func resetAndReinstallVM(_ sender: Any?) {
        let alert = NSAlert()
        alert.alertStyle = .critical
        alert.messageText = "Reset & Reinstall Linux?"
        alert.informativeText = """
            This permanently deletes your virtual disk, NVRAM, and machine identifier at:
            \(vmBundle.bundleURL.path)

            Your Shared Folder is not affected.
            """
        let resetButton = alert.addButton(withTitle: "Delete & Reinstall")
        resetButton.hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")

        guard alert.runModal() == .alertFirstButtonReturn else { return }

        Task {
            isReinstalling = true
            cancelShutdownTimeout()

            if let vm = virtualMachine, vm.canStop {
                try? await vm.stop()
            }
            virtualMachine = nil

            do {
                try vmBundle.remove()
                promptForInstallerISO()
            } catch {
                isReinstalling = false
                presentErrorAlert(
                    title: "Failed to Delete VM Bundle",
                    message: error.localizedDescription
                )
            }
        }
    }

    @IBAction func openProjectHelp(_ sender: Any?) {
        NSWorkspace.shared.open(Self.projectRepositoryURL)
    }

    // MARK: - NSMenuItemValidation

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(togglePauseResume(_:)):
            guard let vm = virtualMachine else {
                menuItem.title = "Pause"
                return false
            }
            if vm.canResume {
                menuItem.title = "Resume"
                return true
            }
            menuItem.title = "Pause"
            return vm.canPause

        case #selector(saveStateAndQuit(_:)):
            guard let vm = virtualMachine, supportsSaveRestore, !isSavingState, !isTerminating else {
                return false
            }
            return vm.canPause || vm.state == .paused

        case #selector(gracefulShutdown(_:)):
            return !isSavingState && (virtualMachine?.canRequestStop ?? false)

        case #selector(forceStopVM(_:)):
            return !isSavingState && (virtualMachine?.canStop ?? false)

        case #selector(toggleCaptureSystemKeys(_:)):
            menuItem.state = settings.capturesSystemKeys ? .on : .off
            return true

        case #selector(revealSharedFolder(_:)):
            return settings.sharedFolderEnabled

        default:
            return true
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
                self.mainViewController?.updateWindowSubtitle(self.settings.hardwareSummary)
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
        if isSavingState {
            isTerminating = true
            return .terminateLater
        }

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
                mainViewController?.updateWindowSubtitle("Shutting Down…")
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
            mainViewController?.updateWindowSubtitle("Stopping…")
            forceStopAndTerminate()
            return .terminateLater
        }

        return .terminateNow
    }

    // MARK: - VZVirtualMachineDelegate

    func virtualMachine(_ virtualMachine: VZVirtualMachine, didStopWithError error: Error) {
        guard !isReinstalling else { return }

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
        guard !isReinstalling else { return }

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
