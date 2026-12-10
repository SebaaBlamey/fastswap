import AppKit
import ApplicationServices
import Combine
import FastSwapCore
import SwiftUI

// CLI mode: same binary, so it carries the same Accessibility grant. Useful for
// scripting and for testing the gesture without a keystroke.
if CommandLine.arguments.count > 1 {
    let command = CommandLine.arguments[1]
    if command == "left" || command == "right" {
        SpaceSwitcher.shared.switchSpace(right: command == "right")
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.2))
        exit(0)
    }
    if command == "version" {
        print("FastSwap \(appVersion)")
        exit(0)
    }
    if command != "settings" {
        FileHandle.standardError.write("usage: FastSwap [left | right | version | settings]\n".data(using: .utf8)!)
        exit(1)
    }
}

let openSettingsOnLaunch = CommandLine.arguments.contains("settings")

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
// .accessory: no Dock icon, no App Switcher entry, but it can still host the
// settings window.
app.setActivationPolicy(.accessory)
app.run()

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private static let readyIcon = NSImage(systemSymbolName: "arrow.left.arrow.right",
                                          accessibilityDescription: "FastSwap")
    private static let blockedIcon = NSImage(systemSymbolName: "exclamationmark.triangle",
                                             accessibilityDescription: "FastSwap needs Accessibility access")
    private var statusItem: NSStatusItem?
    private var settingsWindow: NSWindow?
    private var trustObservation: AnyCancellable?

    func applicationDidFinishLaunching(_ notification: Notification) {
        SpaceSwitcher.shared.start()
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        updateIcon()
        let menu = NSMenu()
        menu.delegate = self
        statusItem?.menu = menu
        trustObservation = SpaceSwitcher.shared.$isTrusted
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.updateIcon() }
        if openSettingsOnLaunch { openSettings() }
    }

    func applicationWillTerminate(_ notification: Notification) {
        SpaceSwitcher.shared.stop()
    }

    // MARK: - Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        updateIcon()
        menu.removeAllItems()
        add(menu, "Previous Space", #selector(spaceLeft))
        add(menu, "Next Space", #selector(spaceRight))
        menu.addItem(.separator())
        add(menu, "Settings…", #selector(openSettings))
        if !SpaceSwitcher.shared.isTrusted {
            add(menu, "Grant Accessibility Access…", #selector(grantAccessibility))
        }
        add(menu, "Restart FastSwap", #selector(restart))
        menu.addItem(.separator())
        let version = NSMenuItem(title: "FastSwap \(appVersion)", action: nil, keyEquivalent: "")
        version.isEnabled = false
        menu.addItem(version)
        add(menu, "Quit FastSwap", #selector(quit))
    }

    /// Without Accessibility nothing works and the app would look idle: show it.
    private func updateIcon() {
        statusItem?.button?.image = SpaceSwitcher.shared.isTrusted ? Self.readyIcon : Self.blockedIcon
    }

    private func add(_ menu: NSMenu, _ title: String, _ action: Selector) {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        menu.addItem(item)
    }

    @objc private func spaceLeft() { SpaceSwitcher.shared.switchSpace(right: false) }
    @objc private func spaceRight() { SpaceSwitcher.shared.switchSpace(right: true) }
    @objc private func grantAccessibility() { openAccessibilitySettings() }
    @objc private func quit() { NSApp.terminate(nil) }

    @objc private func restart() {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        process.arguments = ["-n", Bundle.main.bundlePath]
        try? process.run()
        NSApp.terminate(nil)
    }

    @objc private func openSettings() {
        if settingsWindow == nil {
            let window = NSWindow(contentViewController: NSHostingController(rootView: SettingsView()))
            window.title = "FastSwap"
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.center()
            settingsWindow = window
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }
}

func log(_ message: String) {
    FileHandle.standardError.write("FastSwap: \(message)\n".data(using: .utf8)!)
}

func openAccessibilitySettings() {
    let pane = "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
    if let url = URL(string: pane) {
        NSWorkspace.shared.open(url)
    }
}

var appVersion: String {
    Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev"
}
