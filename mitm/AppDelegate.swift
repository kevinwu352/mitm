//
//  AppDelegate.swift
//  mitm
//

import Cocoa

@main
class AppDelegate: NSObject, NSApplicationDelegate {
    private let configuration = AppConfiguration()
    private var isWaitingForMitmwebToStop = false
    private var terminationTimeout: DispatchWorkItem?

    func applicationDidFinishLaunching(_ notification: Notification) {
        do {
            try configuration.prepareFiles()
        } catch {
            let alert = NSAlert(error: error)
            alert.runModal()
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard !isWaitingForMitmwebToStop else { return .terminateCancel }

        guard let rootViewController = (sender.windows.first?.contentViewController as? RootViewController),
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
