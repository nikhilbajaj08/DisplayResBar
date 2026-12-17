import AppKit
import CoreGraphics

private final class ModeActionPayload: NSObject {
    let displayID: CGDirectDisplayID
    let displayName: String
    let mode: CGDisplayMode

    init(displayID: CGDirectDisplayID, displayName: String, mode: CGDisplayMode) {
        self.displayID = displayID
        self.displayName = displayName
        self.mode = mode
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private let rootMenu = NSMenu()
    private let displayManager = DisplayManager()

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)

        if let button = statusItem.button {
            let image = NSImage(systemSymbolName: "display.2", accessibilityDescription: "Display Resolution")
                ?? NSImage(systemSymbolName: "display", accessibilityDescription: "Display Resolution")
            image?.isTemplate = true
            button.image = image
            button.toolTip = "DisplayResBar — Change Display Resolution"
        }

        rootMenu.delegate = self
        statusItem.menu = rootMenu
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu === rootMenu else { return }
        rebuildMenu()
    }

    private func rebuildMenu() {
        rootMenu.removeAllItems()

        let displays = displayManager.listDisplays()

        if displays.isEmpty {
            let emptyItem = NSMenuItem(title: "No Active Displays Found", action: nil, keyEquivalent: "")
            emptyItem.isEnabled = false
            rootMenu.addItem(emptyItem)
        } else {
            let externalDisplays = displays.filter { !$0.isBuiltIn }
            let builtInDisplays = displays.filter { $0.isBuiltIn }

            if !externalDisplays.isEmpty {
                addSectionHeader("External Displays", to: rootMenu)
                for display in externalDisplays {
                    rootMenu.addItem(makeDisplayMenuItem(for: display))
                }
            } else {
                let noExternalItem = NSMenuItem(title: "No External Displays Connected", action: nil, keyEquivalent: "")
                noExternalItem.isEnabled = false
                rootMenu.addItem(noExternalItem)
            }

            if !builtInDisplays.isEmpty {
                rootMenu.addItem(.separator())
                addSectionHeader("Built-in Display", to: rootMenu)
                for display in builtInDisplays {
                    rootMenu.addItem(makeDisplayMenuItem(for: display))
                }
            }
        }

        rootMenu.addItem(.separator())

        let settingsItem = NSMenuItem(
            title: "Open Display Settings…",
            action: #selector(openDisplaySettings),
            keyEquivalent: ","
        )
        settingsItem.target = self
        rootMenu.addItem(settingsItem)

        let quitItem = NSMenuItem(
            title: "Quit DisplayResBar",
            action: #selector(quitApp),
            keyEquivalent: "q"
        )
        quitItem.target = self
        rootMenu.addItem(quitItem)
    }

    private func makeDisplayMenuItem(for display: DisplayInfo) -> NSMenuItem {
        let title = "\(display.name)  (\(display.currentSummary))"
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")

        let symbolName = display.isBuiltIn ? "laptopcomputer" : "display"
        if let icon = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil) {
            icon.isTemplate = true
            item.image = icon
        }

        let submenu = NSMenu(title: display.name)

        // Header showing display info
        let headerTitle = display.isMain ? "\(display.name) • Primary" : display.name
        let headerItem = NSMenuItem(title: headerTitle, action: nil, keyEquivalent: "")
        headerItem.isEnabled = false
        submenu.addItem(headerItem)
        submenu.addItem(.separator())

        let hasHiDPI = !display.hiDPIModes.isEmpty
        let hasStandard = !display.standardModes.isEmpty

        if hasHiDPI {
            addSectionHeader("HiDPI (Retina)", to: submenu)
            for option in display.hiDPIModes {
                submenu.addItem(makeModeMenuItem(option: option, display: display))
            }

            if hasStandard {
                submenu.addItem(.separator())
                let standardSubmenuItem = NSMenuItem(title: "Standard (Non-HiDPI)", action: nil, keyEquivalent: "")
                let standardSubmenu = NSMenu(title: "Standard (Non-HiDPI)")
                var activeInStandard = false

                for option in display.standardModes {
                    if option.isCurrent { activeInStandard = true }
                    standardSubmenu.addItem(makeModeMenuItem(option: option, display: display))
                }

                if activeInStandard {
                    standardSubmenuItem.state = .mixed
                }
                standardSubmenuItem.submenu = standardSubmenu
                submenu.addItem(standardSubmenuItem)
            }
        } else if hasStandard {
            addSectionHeader("Standard Resolutions", to: submenu)
            for option in display.standardModes {
                submenu.addItem(makeModeMenuItem(option: option, display: display))
            }
        } else {
            let noneItem = NSMenuItem(title: "No Supported Resolutions", action: nil, keyEquivalent: "")
            noneItem.isEnabled = false
            submenu.addItem(noneItem)
        }

        item.submenu = submenu
        return item
    }

    private func makeModeMenuItem(option: DisplayModeOption, display: DisplayInfo) -> NSMenuItem {
        let item = NSMenuItem(
            title: option.detailLabel,
            action: #selector(selectDisplayMode(_:)),
            keyEquivalent: ""
        )
        item.target = self
        item.state = option.isCurrent ? .on : .off
        item.representedObject = ModeActionPayload(
            displayID: display.id,
            displayName: display.name,
            mode: option.cgMode
        )
        return item
    }

    private func addSectionHeader(_ title: String, to menu: NSMenu) {
        if #available(macOS 14.0, *) {
            menu.addItem(NSMenuItem.sectionHeader(title: title))
        } else {
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            item.isEnabled = false
            menu.addItem(item)
        }
    }

    @objc private func selectDisplayMode(_ sender: NSMenuItem) {
        guard let payload = sender.representedObject as? ModeActionPayload else { return }

        do {
            try displayManager.applyMode(payload.mode, to: payload.displayID)
        } catch {
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "Could Not Change Resolution"
            alert.informativeText = "\(payload.displayName): \(error.localizedDescription)"
            alert.addButton(withTitle: "OK")
            alert.runModal()
        }
    }

    @objc private func openDisplaySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Displays-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }
}
