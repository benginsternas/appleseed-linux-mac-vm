# Appleseed Linux

A native, lightweight, paravirtualized macOS application for running high-performance GUI Linux virtual machines on Apple Silicon Macs using **Apple's Virtualization framework** (`Virtualization.framework`).

Built for stability, clean macOS integration, and zero-dependency local builds with `Sign to Run Locally`.

---

## Preview

![LinuxVM running Ubuntu 26.04 Desktop ARM64](Screenshots/Screenshot.png)
*Typical VM startup using `ubuntu-26.04-desktop-arm64.iso`.*

---

## Features

* **P-Core CPU Allocation & Dynamic RAM Defaults**: Automatically allocates your Mac's physical performance cores (`hw.perflevel0.physicalcpu`) and selects a balanced default RAM size based on host memory (4–8 GiB, leaving headroom for macOS) — both customizable in **Settings (`Cmd + ,`)**.
* **Virtio Memory Ballooning**: Attaches `VZVirtioTraditionalMemoryBalloonDeviceConfiguration` so the Linux guest dynamically returns unused memory pages back to macOS.
* **Hardware-Backed Entropy Device**: Configures `VZVirtioEntropyDeviceConfiguration` to feed macOS host entropy directly into the guest's `/dev/random` pool, preventing entropy starvation and ~1-minute app launch delays.
* **Auto-Scaling Display & Window Persistence**: Starts at a resource-friendly `1280 × 720` scanout with `automaticallyReconfiguresDisplay = true` so the Linux desktop adapts automatically as you resize the window, while remembering your window frame across launches.
* **Unified Bidirectional Audio**: Combines microphone input and speaker output into a single `VZVirtioSoundDeviceConfiguration` for clean PipeWire/PulseAudio detection (with `NSMicrophoneUsageDescription` configured).
* **Shared Clipboard (Spice Agent)**: Enables `VZSpiceAgentPortAttachment` with `sharesClipboard = true` for seamless host-guest copy/paste (install `spice-vdagent` inside the Linux guest).
* **VirtioFS Shared Folder**: Automatically exposes `~/Virtual Machines/Linux/Shared` (or any folder chosen in Settings) under mount tag `share`.
* **Rosetta for Linux (Apple Silicon)**: Automatically attaches `VZLinuxRosettaDirectoryShare` under mount tag `rosetta` when Rosetta is installed (with one-click Rosetta installation right inside Settings).
* **Native VM Menu & Settings (`Cmd + ,`)**: Includes a dedicated **Machine** menu for Pause/Resume, Graceful Shutdown, Force Stop, Capture System Keys (`Cmd + Option + K`), Reveal VM Bundle / Shared Folder in Finder, and Reset & Reinstall.
* **Graceful ACPI Shutdown with Timeout Protection**: Quitting the app sends an ACPI shutdown signal so Linux unmounts its filesystem cleanly. If the guest stops responding, a 15-second timeout sheet offers **Force Stop**, **Keep Waiting**, or **Cancel Quit**.
* **Safe Setup & Bundle Validation**: Prompts for an `.iso` before creating disk images, validates `Disk.img`, `NVRAM`, and `MachineIdentifier` on every launch, and offers clean recovery instead of crashing on incomplete bundles.
* **Tidy Filesystem Footprint**: Stores all VM artifacts in `~/Virtual Machines/Linux/GUI Linux VM.bundle/` and shared files in `~/Virtual Machines/Linux/Shared/`.

---

## Architecture

```mermaid
graph TD
    subgraph macOS Host [macOS Host System]
        AppDelegate[AppDelegate.swift] -->|Lifecycle & Menus| VZVM[VZVirtualMachine]
        Settings[VMSettings & SettingsWindow] -->|Hardware & Shares| Builder[VMConfigurationBuilder]
        Bundle[VMBundle] -->|Disk, NVRAM, MachineID| Builder
        Builder -->|Validated VZVirtualMachineConfiguration| VZVM
        VZVM -->|Display & System Keys| VC[ViewController / VZVirtualMachineView]

        subgraph Hardware [Paravirtualized Virtio Devices]
            BlockDev[Virtio Block + Optional USB ISO]
            BalloonDev[Virtio Memory Balloon]
            EntropyDev[Virtio Entropy RNG]
            AudioDev[Unified Virtio Audio]
            SpiceDev[Spice Agent Clipboard]
            FSDev[VirtioFS Share & Rosetta]
        end

        VZVM --- BlockDev
        VZVM --- BalloonDev
        VZVM --- EntropyDev
        VZVM --- AudioDev
        VZVM --- SpiceDev
        VZVM --- FSDev
    end

    subgraph Linux Guest [Linux Guest VM]
        Kernel[Linux Kernel arm64]
        BlockDev === Kernel
        BalloonDev === Kernel
        EntropyDev === Kernel
        AudioDev === Kernel
        SpiceDev === Kernel
        FSDev === Kernel
    end
```

### Components

* **`AppDelegate.swift`**: Orchestrates VM startup, bundle recovery, `Machine` menu actions, and graceful shutdown with timeout handling.
* **`ViewController.swift`**: Hosts `VZVirtualMachineView`, manages window sizing/autosave, live `capturesSystemKeys`, and status subtitles.
* **`VMBundle.swift`**: Manages bundle paths, completeness validation, sparse disk creation, and typed errors.
* **`VMSettings.swift`**: Persisted `UserDefaults` configuration and host-aware CPU/RAM recommendations.
* **`VMConfigurationBuilder.swift`**: Assembles and validates `VZVirtualMachineConfiguration` across all paravirtualized devices.
* **`SettingsWindowController.swift`**: Native macOS Settings window (`Cmd + ,`).
* **`Main.storyboard`**: Application window (`1280 × 720`, min `800 × 600`) and VM-focused menu bar.
* **`Linux.entitlements`**: macOS hypervisor entitlement (`com.apple.security.virtualization`).

---

## Quick Start

### Prerequisites
* An Apple Silicon Mac (M1, M2, M3, M4, etc.)
* macOS 14.0 or newer
* Xcode 15 or newer
* An ARM64 Linux installer ISO image (e.g., `ubuntu-26.04-desktop-arm64.iso`)

### Step 1: Open the Project
Double-click `Linux.xcodeproj` to open the project in Xcode. No Apple Developer Team setup is required — the project builds out of the box with **Sign to Run Locally**.

### Step 2: Build and Run
1. Press **`Cmd + R`** to build and launch the app.
2. On first launch, choose your ARM64 Linux `.iso` installer image.
3. Complete the Linux installation inside the VM window.

### Step 3: Everyday Use
Once installation finishes and the guest shuts down, launch the app again to boot **directly from your virtual disk** without needing the ISO.

---

## Linux Guest Tips

### Clipboard Sharing & Dynamic Resolution
Install the Spice guest agent inside your Linux VM (Debian/Ubuntu):
```bash
sudo apt update && sudo apt install -y spice-vdagent
```

### Mounting the Shared Folder (VirtioFS)
```bash
sudo mkdir -p /mnt/share
sudo mount -t virtiofs share /mnt/share
```

### Mounting Rosetta for Linux (x86_64 binaries on Apple Silicon)
```bash
sudo mkdir -p /mnt/rosetta
sudo mount -t virtiofs rosetta /mnt/rosetta
```

---

## Resetting the VM
You can reset the VM directly from the menu bar via **Machine → Reset & Reinstall Linux…**, or manually delete:
```text
~/Virtual Machines/Linux/GUI Linux VM.bundle/
```
*(Your Shared Folder at `~/Virtual Machines/Linux/Shared/` is preserved.)*

---

## Contributing

Contributions are welcome! Please read our [**Contributing Guidelines**](CONTRIBUTING.md) before opening an Issue or Pull Request.
