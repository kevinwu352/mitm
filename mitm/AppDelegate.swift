//
//  AppDelegate.swift
//  mitm
//

import Cocoa

@main
class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let configuration = AppConfiguration()
    private var mainWindow: NSWindow?
    private var statusItem: NSStatusItem?
    private var isWaitingForMitmwebToStop = false
    private var terminationTimeout: DispatchWorkItem?

    func applicationDidFinishLaunching(_ notification: Notification) {
        mainWindow = NSApp.windows.first { $0.contentViewController is RootViewController }
        mainWindow?.delegate = self

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            let icon = NSWorkspace.shared.icon(forFile: Bundle.main.bundlePath)
            icon.size = NSSize(width: 18, height: 18)
            button.image = icon
            button.setAccessibilityLabel("mitm")
            button.toolTip = "Show mitm"
            button.target = self
            button.action = #selector(statusItemClicked)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        statusItem = item

        do {
            try configuration.prepareFiles()
        } catch {
            let alert = NSAlert(error: error)
            alert.runModal()
        }
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard sender === mainWindow else { return true }
        sender.orderOut(nil)
        NSApp.setActivationPolicy(.accessory)
        return false
    }

    @objc private func statusItemClicked() {
        guard let button = statusItem?.button else { return }
        if NSApp.currentEvent?.type == .rightMouseUp {
            let menu = NSMenu()
            let quitItem = NSMenuItem(title: "Quit mitm", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
            quitItem.target = NSApp
            menu.addItem(quitItem)
            menu.popUp(positioning: nil, at: NSPoint(x: button.bounds.minX, y: button.bounds.minY), in: button)
        } else {
            showMainWindow()
        }
    }

    @objc private func showMainWindow() {
        guard let mainWindow else { return }
        NSApp.setActivationPolicy(.regular)
        DispatchQueue.main.async {
            NSApp.unhide(nil)
            NSApp.activate()
            if mainWindow.isMiniaturized {
                mainWindow.deminiaturize(nil)
            }
            mainWindow.makeKeyAndOrderFront(nil)
            mainWindow.makeMain()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showMainWindow()
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        return false
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard !isWaitingForMitmwebToStop else { return .terminateCancel }

        guard let rootViewController = mainWindow?.contentViewController as? RootViewController,
              rootViewController.isMitmwebRunning else {
            return .terminateNow
        }

        isWaitingForMitmwebToStop = true
        let timeout = DispatchWorkItem { [weak self] in
            self?.terminationTimeout = nil
            sender.reply(toApplicationShouldTerminate: true)
        }
        terminationTimeout = timeout
        DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: timeout)

        rootViewController.stopMitmweb {
            guard let timeout = self.terminationTimeout else { return }
            timeout.cancel()
            self.terminationTimeout = nil
            sender.reply(toApplicationShouldTerminate: true)
        }

        return .terminateLater
    }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
        true
    }
}
