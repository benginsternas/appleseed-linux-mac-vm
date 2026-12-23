//
//  SettingsWindowController.swift
//  Linux
//

import Cocoa
import Virtualization

/// Native macOS preferences window for configuring VM hardware, directory sharing, Rosetta, and input behavior.
final class SettingsWindowController: NSWindowController {

    private let settings: VMSettings
    private let onCaptureSystemKeysChanged: (Bool) -> Void

    private var cpuValueLabel: NSTextField!
    private var cpuStepper: NSStepper!

    private var memoryValueLabel: NSTextField!
    private var memoryStepper: NSStepper!

    private var diskSizePopup: NSPopUpButton!

    private var sharedFolderCheckbox: NSButton!
    private var sharedFolderPathLabel: NSTextField!
    private var chooseSharedFolderButton: NSButton!
    private var revealSharedFolderButton: NSButton!

    private var rosettaCheckbox: NSButton?
    private var rosettaStatusLabel: NSTextField?
    private var installRosettaButton: NSButton?

    private var captureSystemKeysCheckbox: NSButton!

    private static let diskSizeChoicesGiB = [32, 64, 128, 256]

    init(
        settings: VMSettings = .shared,
        onCaptureSystemKeysChanged: @escaping (Bool) -> Void
    ) {
        self.settings = settings
        self.onCaptureSystemKeysChanged = onCaptureSystemKeysChanged

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 390),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "Linux VM Settings"
        window.isReleasedWhenClosed = false
        window.center()

        super.init(window: window)
        buildContentView()
        refreshControls()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func showSettings() {
        refreshControls()
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    // MARK: - UI Construction

    private func buildContentView() {
        guard let window else { return }

        let rootStack = NSStackView()
        rootStack.orientation = .vertical
        rootStack.alignment = .leading
        rootStack.spacing = 14
        rootStack.translatesAutoresizingMaskIntoConstraints = false
        rootStack.edgeInsets = NSEdgeInsets(top: 20, left: 24, bottom: 20, right: 24)

        // CPU row
        cpuValueLabel = NSTextField(labelWithString: "")
        cpuValueLabel.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)

        cpuStepper = NSStepper()
        cpuStepper.minValue = Double(VZVirtualMachineConfiguration.minimumAllowedCPUCount)
        cpuStepper.maxValue = Double(VZVirtualMachineConfiguration.maximumAllowedCPUCount)
        cpuStepper.increment = 1
        cpuStepper.valueWraps = false
        cpuStepper.target = self
        cpuStepper.action = #selector(cpuStepperChanged(_:))

        let cpuHint = makeSecondaryLabel("Recommended: \(VMSettings.recommendedCPUCount) P-Cores")
        let cpuControlRow = makeHorizontalRow([cpuValueLabel, cpuStepper, cpuHint])

        // Memory row
        memoryValueLabel = NSTextField(labelWithString: "")
        memoryValueLabel.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)

        memoryStepper = NSStepper()
        memoryStepper.minValue = Double(VMSettings.minimumAllowedMemorySizeGiB)
        memoryStepper.maxValue = Double(VMSettings.maximumAllowedMemorySizeGiB)
        memoryStepper.increment = 1
        memoryStepper.valueWraps = false
        memoryStepper.target = self
        memoryStepper.action = #selector(memoryStepperChanged(_:))

        let memoryHint = makeSecondaryLabel("Recommended: \(VMSettings.recommendedMemorySizeGiB) GB (Ballooning active)")
        let memoryControlRow = makeHorizontalRow([memoryValueLabel, memoryStepper, memoryHint])

        // Disk Size row
        diskSizePopup = NSPopUpButton(frame: .zero, pullsDown: false)
        for sizeGiB in Self.diskSizeChoicesGiB {
            diskSizePopup.addItem(withTitle: "\(sizeGiB) GB")
            diskSizePopup.lastItem?.tag = sizeGiB
        }
        diskSizePopup.target = self
        diskSizePopup.action = #selector(diskSizeChanged(_:))
        let diskHint = makeSecondaryLabel("Applies to fresh installations")
        let diskControlRow = makeHorizontalRow([diskSizePopup, diskHint])

        // Shared Folder section
        sharedFolderCheckbox = NSButton(
            checkboxWithTitle: "Enable VirtioFS Shared Folder (mount tag: share)",
            target: self,
            action: #selector(sharedFolderToggled(_:))
        )

        sharedFolderPathLabel = NSTextField(labelWithString: "")
        sharedFolderPathLabel.lineBreakMode = .byTruncatingMiddle
        sharedFolderPathLabel.textColor = .secondaryLabelColor
        sharedFolderPathLabel.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        sharedFolderPathLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        chooseSharedFolderButton = NSButton(title: "Choose…", target: self, action: #selector(chooseSharedFolder(_:)))
        revealSharedFolderButton = NSButton(title: "Reveal", target: self, action: #selector(revealSharedFolder(_:)))

        let sharedFolderButtonsRow = makeHorizontalRow([sharedFolderPathLabel, chooseSharedFolderButton, revealSharedFolderButton])
        let sharedFolderStack = NSStackView(views: [sharedFolderCheckbox, sharedFolderButtonsRow])
        sharedFolderStack.orientation = .vertical
        sharedFolderStack.alignment = .leading
        sharedFolderStack.spacing = 6

        // Input section
        captureSystemKeysCheckbox = NSButton(
            checkboxWithTitle: "Capture macOS System Keys (Cmd+Tab, Spotlight, etc.)",
            target: self,
            action: #selector(captureSystemKeysToggled(_:))
        )
        let inputHint = makeSecondaryLabel("Takes effect immediately.")
        let inputStack = NSStackView(views: [captureSystemKeysCheckbox, inputHint])
        inputStack.orientation = .vertical
        inputStack.alignment = .leading
        inputStack.spacing = 4

        var gridRows: [[NSView]] = [
            [makeRowTitle("CPU Cores:"), cpuControlRow],
            [makeRowTitle("Memory:"), memoryControlRow],
            [makeRowTitle("Disk Size:"), diskControlRow],
            [makeRowTitle("Shared Folder:"), sharedFolderStack],
        ]

        // Rosetta for Linux row (Apple Silicon only)
        #if arch(arm64)
        let rCheckbox = NSButton(
            checkboxWithTitle: "Enable Rosetta for Linux (mount tag: rosetta)",
            target: self,
            action: #selector(rosettaToggled(_:))
        )
        let rStatus = makeSecondaryLabel("")
        let rInstall = NSButton(title: "Install Rosetta…", target: self, action: #selector(installRosetta(_:)))
        rosettaCheckbox = rCheckbox
        rosettaStatusLabel = rStatus
        installRosettaButton = rInstall

        let rosettaStatusRow = makeHorizontalRow([rStatus, rInstall])
        let rosettaStack = NSStackView(views: [rCheckbox, rosettaStatusRow])
        rosettaStack.orientation = .vertical
        rosettaStack.alignment = .leading
        rosettaStack.spacing = 6
        gridRows.append([makeRowTitle("Rosetta:"), rosettaStack])
        #endif

        gridRows.append([makeRowTitle("Keyboard:"), inputStack])

        let grid = NSGridView(views: gridRows)
        grid.rowSpacing = 14
        grid.columnSpacing = 12
        grid.column(at: 0).xPlacement = .trailing
        grid.column(at: 1).xPlacement = .leading
        grid.translatesAutoresizingMaskIntoConstraints = false

        let footnote = makeSecondaryLabel("Hardware, Shared Folder, and Rosetta changes take effect on the next VM launch.")
        footnote.lineBreakMode = .byWordWrapping
        footnote.maximumNumberOfLines = 2

        let resetButton = NSButton(title: "Reset to Recommended Defaults", target: self, action: #selector(resetDefaults(_:)))
        let footerRow = NSStackView(views: [resetButton])
        footerRow.orientation = .horizontal
        footerRow.alignment = .centerY

        let separator = NSBox()
        separator.boxType = .separator

        rootStack.addArrangedSubview(grid)
        rootStack.addArrangedSubview(separator)
        rootStack.addArrangedSubview(footnote)
        rootStack.addArrangedSubview(footerRow)

        let container = NSView()
        container.addSubview(rootStack)
        NSLayoutConstraint.activate([
            rootStack.topAnchor.constraint(equalTo: container.topAnchor),
            rootStack.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            rootStack.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            rootStack.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            separator.widthAnchor.constraint(equalTo: rootStack.widthAnchor, constant: -48),
            sharedFolderPathLabel.widthAnchor.constraint(lessThanOrEqualToConstant: 210),
        ])

        window.contentView = container
        window.setContentSize(container.fittingSize)
    }

    private func makeRowTitle(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .medium)
        return label
    }

    private func makeSecondaryLabel(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.textColor = .secondaryLabelColor
        label.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        return label
    }

    private func makeHorizontalRow(_ views: [NSView]) -> NSStackView {
        let row = NSStackView(views: views)
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 8
        return row
    }

    // MARK: - Refresh State

    private func refreshControls() {
        cpuStepper.integerValue = settings.cpuCount
        cpuValueLabel.stringValue = "\(settings.cpuCount) Cores"

        memoryStepper.integerValue = settings.memorySizeGiB
        memoryValueLabel.stringValue = "\(settings.memorySizeGiB) GB"

        if let matchingItem = diskSizePopup.itemArray.first(where: { $0.tag == settings.diskSizeGiB }) {
            diskSizePopup.select(matchingItem)
        } else {
            diskSizePopup.selectItem(at: 1) // 64 GB fallback
        }

        sharedFolderCheckbox.state = settings.sharedFolderEnabled ? .on : .off
        sharedFolderPathLabel.stringValue = settings.sharedFolderURL.path
        sharedFolderPathLabel.toolTip = settings.sharedFolderURL.path
        chooseSharedFolderButton.isEnabled = settings.sharedFolderEnabled
        revealSharedFolderButton.isEnabled = settings.sharedFolderEnabled

        captureSystemKeysCheckbox.state = settings.capturesSystemKeys ? .on : .off

        refreshRosettaStatus()
    }

    private func refreshRosettaStatus() {
        #if arch(arm64)
        rosettaCheckbox?.state = settings.rosettaEnabled ? .on : .off

        switch VZLinuxRosettaDirectoryShare.availability {
        case .installed:
            rosettaCheckbox?.isEnabled = true
            rosettaStatusLabel?.stringValue = "Status: Installed"
            installRosettaButton?.isHidden = true
        case .notInstalled:
            rosettaCheckbox?.isEnabled = true
            rosettaStatusLabel?.stringValue = "Status: Not installed on this Mac"
            installRosettaButton?.isHidden = false
            installRosettaButton?.isEnabled = true
        case .notSupported:
            rosettaCheckbox?.isEnabled = false
            rosettaStatusLabel?.stringValue = "Status: Not supported on this Mac"
            installRosettaButton?.isHidden = true
        @unknown default:
            rosettaCheckbox?.isEnabled = false
            rosettaStatusLabel?.stringValue = "Status: Unavailable"
            installRosettaButton?.isHidden = true
        }
        #endif
    }

    // MARK: - Actions

    @objc private func cpuStepperChanged(_ sender: NSStepper) {
        settings.cpuCount = sender.integerValue
        refreshControls()
    }

    @objc private func memoryStepperChanged(_ sender: NSStepper) {
        settings.memorySizeGiB = sender.integerValue
        refreshControls()
    }

    @objc private func diskSizeChanged(_ sender: NSPopUpButton) {
        if let selectedTag = sender.selectedItem?.tag, selectedTag >= 16 {
            settings.diskSizeGiB = selectedTag
        }
    }

    @objc private func sharedFolderToggled(_ sender: NSButton) {
        settings.sharedFolderEnabled = (sender.state == .on)
        refreshControls()
    }

    @objc private func chooseSharedFolder(_ sender: NSButton) {
        let panel = NSOpenPanel()
        panel.title = "Choose Shared Folder"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = settings.sharedFolderURL

        panel.begin { [weak self] response in
            guard let self, response == .OK, let url = panel.url else { return }
            self.settings.sharedFolderURL = url
            self.refreshControls()
        }
    }

    @objc private func revealSharedFolder(_ sender: NSButton) {
        let url = settings.sharedFolderURL
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    @objc private func captureSystemKeysToggled(_ sender: NSButton) {
        let enabled = (sender.state == .on)
        settings.capturesSystemKeys = enabled
        onCaptureSystemKeysChanged(enabled)
    }

    @objc private func rosettaToggled(_ sender: NSButton) {
        settings.rosettaEnabled = (sender.state == .on)
        refreshRosettaStatus()
    }

    @objc private func installRosetta(_ sender: NSButton) {
        #if arch(arm64)
        installRosettaButton?.isEnabled = false
        rosettaStatusLabel?.stringValue = "Installing Rosetta…"

        Task {
            do {
                try await VZLinuxRosettaDirectoryShare.installRosetta()
            } catch {
                let alert = NSAlert()
                alert.alertStyle = .warning
                alert.messageText = "Rosetta Installation Failed"
                alert.informativeText = error.localizedDescription
                alert.addButton(withTitle: "OK")
                alert.runModal()
            }
            refreshRosettaStatus()
        }
        #endif
    }

    @objc private func resetDefaults(_ sender: NSButton) {
        settings.resetToDefaults()
        onCaptureSystemKeysChanged(settings.capturesSystemKeys)
        refreshControls()
    }
}
