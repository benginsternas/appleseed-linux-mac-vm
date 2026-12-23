# Contributing Guidelines

Thank you for your interest in contributing to **Appleseed Linux**! Whether you are fixing a bug, improving Virtualization.framework integration, polishing the macOS UI, or enhancing documentation, contributions are very welcome.

---

## Development Setup

### Prerequisites
* An Apple Silicon Mac (M1, M2, M3, M4, etc.)
* **macOS 14.0** or newer
* **Xcode 15** or newer
* An ARM64 Linux ISO image for testing (e.g. Ubuntu Desktop ARM64)

### Getting Started
1. **Fork** the repository on GitHub and clone your fork locally:
   ```bash
   git clone https://github.com/<your-username>/appleseed-linux-mac-vm.git
   cd appleseed-linux-mac-vm
   ```
2. Open `Linux.xcodeproj` in Xcode.
3. The project is configured for **Sign to Run Locally** (`CODE_SIGN_IDENTITY = "-"`), so no paid Apple Developer Team is required. Do not commit personal `DEVELOPMENT_TEAM` IDs or `xcuserdata/`.
4. Select the **Linux** scheme and press **`Cmd + R`** to build and run.

---

## Project Structure

The `Linux/` folder is managed as a filesystem-synchronized Xcode group (`PBXFileSystemSynchronizedRootGroup`), so new Swift files added inside `Linux/` are automatically included in the target:

* `Linux/AppDelegate.swift` – Application lifecycle, menu actions (`Machine` menu), ISO onboarding, and graceful shutdown/timeout handling.
* `Linux/ViewController.swift` – Hosts `VZVirtualMachineView`, manages Auto Layout, `capturesSystemKeys`, and window frame/subtitle persistence.
* `Linux/VMBundle.swift` – Manages bundle paths (`~/Virtual Machines/Linux/GUI Linux VM.bundle/`), completeness checks, sparse disk allocation, and `VMError`.
* `Linux/VMSettings.swift` – Persisted `UserDefaults` preferences and dynamic host-aware CPU/RAM recommendations.
* `Linux/VMConfigurationBuilder.swift` – Builds and validates `VZVirtualMachineConfiguration` (block storage, Virtio memory ballooning, entropy, unified audio, Spice clipboard, VirtioFS shared folder, and Rosetta for Linux).
* `Linux/SettingsWindowController.swift` – Native macOS Settings window (`Cmd + ,`).
* `Linux/Base.lproj/Main.storyboard` – Main application window and cleaned-up VM menu bar.
* `Linux/Linux.entitlements` – Virtualization entitlement (`com.apple.security.virtualization`).

---

## Code & Quality Standards

* **No silent crashes:** Avoid `fatalError`, `try!`, and force-unwraps (`!`) in runtime paths. Throw typed errors (`LocalizedError`) and surface actionable `NSAlert` dialogs to the user.
* **Structured logging:** Use `OSLog` (`Logger`) instead of `print(...)`.
* **Modern Swift concurrency:** The target uses `MainActor` default actor isolation; prefer `async`/`await` APIs (`try await vm.start()`, `pause()`, `resume()`, `stop()`).
* **Clean builds:** Ensure `xcodebuild` / Xcode builds cleanly with **zero new compiler warnings** at the `macOS 14.0` deployment target.
* **Public repo hygiene:** Never commit `.iso`, `.img`, `NVRAM`, `MachineIdentifier`, `xcuserdata/`, signing certificates, or personal `DEVELOPMENT_TEAM` values.

---

## Commit Message Guidelines

This project follows [**Conventional Commits**](https://www.conventionalcommits.org/):

```text
<type>(<scope>): <short imperative summary>
```

Common types:
* `feat(scope):` New feature (e.g. `feat(vm): add VirtioFS shared folder support`)
* `fix(scope):` Bug fix (e.g. `fix(shutdown): add timeout fallback for hanging guest`)
* `perf(scope):` Performance improvement (e.g. `perf(entropy): add VirtIO RNG device`)
* `refactor(scope):` Code restructuring without behavior change
* `docs(scope):` Documentation changes (README, CONTRIBUTING, comments)
* `chore(scope):` Maintenance, `.gitignore`, build settings

---

## Pull Request Checklist

Before opening a Pull Request, please verify:
- [ ] The app builds cleanly in Xcode on macOS 14.0+ without new warnings.
- [ ] You tested both fresh setup (or reset) and normal boot when touching lifecycle or configuration code.
- [ ] `git status` contains no personal team IDs, `xcuserdata`, or VM image artifacts.
- [ ] Documentation (`README.md` / `CONTRIBUTING.md`) is updated if user-facing behavior or settings changed.
- [ ] Commit messages follow Conventional Commits.

---

## Reporting Issues & Suggesting Features

When opening an issue, please include:
* Your Mac model (e.g. M1/M2/M3/M4) and host macOS version
* Your guest Linux distribution and ISO filename
* Clear reproduction steps and any relevant Console/Xcode log output
