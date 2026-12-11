//
//  AppDelegate.swift
//  mitm
//

import Cocoa

@main
class AppDelegate: NSObject, NSApplicationDelegate {
    private let configuration = AppConfiguration()

    func applicationDidFinishLaunching(_ notification: Notification) {
        do {
            try configuration.prepareFiles()
        } catch {
            let alert = NSAlert(error: error)
            alert.runModal()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {}

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
        true
    }
}
