//
//  ViewController.swift
//  Linux
//
//  Created by Bengin Sternas on 26.05.26.
//

import Cocoa
import Virtualization

class ViewController: NSViewController {

    private static let windowAutosaveName = NSWindow.FrameAutosaveName("MainVMWindow")
    private static let minimumWindowSize = NSSize(width: 800, height: 600)

    private var didConfigureWindow = false
    private var pendingSubtitle: String?

    private(set) lazy var virtualMachineView: VZVirtualMachineView = {
        let vmView = VZVirtualMachineView()
        vmView.translatesAutoresizingMaskIntoConstraints = false
        vmView.automaticallyReconfiguresDisplay = true
        vmView.capturesSystemKeys = VMSettings.shared.capturesSystemKeys
        return vmView
    }()

    override func viewDidLoad() {
        super.viewDidLoad()

        view.addSubview(virtualMachineView)
        NSLayoutConstraint.activate([
            virtualMachineView.topAnchor.constraint(equalTo: view.topAnchor),
            virtualMachineView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            virtualMachineView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            virtualMachineView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
    }

    override func viewDidAppear() {
        super.viewDidAppear()

        guard let window = view.window else { return }
        if !didConfigureWindow {
            didConfigureWindow = true
            window.minSize = Self.minimumWindowSize
            window.setFrameAutosaveName(Self.windowAutosaveName)
        }
        if let pendingSubtitle {
            window.subtitle = pendingSubtitle
        }
    }

    func attach(virtualMachine: VZVirtualMachine) {
        virtualMachineView.virtualMachine = virtualMachine
    }

    func setCapturesSystemKeys(_ enabled: Bool) {
        VMSettings.shared.capturesSystemKeys = enabled
        virtualMachineView.capturesSystemKeys = enabled
    }

    func updateWindowSubtitle(_ subtitle: String) {
        pendingSubtitle = subtitle
        view.window?.subtitle = subtitle
    }
}
