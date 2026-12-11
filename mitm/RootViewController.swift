//
//  RootViewController.swift
//  mitm
//

import Cocoa

final class RootViewController: NSViewController {
    private let configuration = AppConfiguration()
    private var applicationNameSaveTask: DispatchWorkItem?
    private let startStopButton = NSButton()
    private let regularModeCheckbox = NSButton(checkboxWithTitle: "Regular", target: nil, action: nil)
    private let localModeCheckbox = NSButton(checkboxWithTitle: "Local", target: nil, action: nil)
    private let applicationNameField = NSTextField(string: "Runner")

    override func loadView() {
        view = NSView(frame: NSRect(x: 0, y: 0, width: 760, height: 440))
        view.wantsLayer = true
        view.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor

        configureControls()
        buildLayout()
        restoreConfiguration()
    }

    private func configureControls() {
        startStopButton.title = "Start"
        startStopButton.image = NSImage(systemSymbolName: "play.fill", accessibilityDescription: "Start")
        startStopButton.imagePosition = .imageLeading
        startStopButton.bezelStyle = .rounded
        startStopButton.setButtonType(.momentaryPushIn)
        startStopButton.toolTip = "Start mitmweb"

        regularModeCheckbox.target = self
        regularModeCheckbox.action = #selector(modeChanged(_:))
        localModeCheckbox.target = self
        localModeCheckbox.action = #selector(modeChanged(_:))

        applicationNameField.placeholderString = "Application name"
        applicationNameField.alignment = .left
        applicationNameField.delegate = self
        applicationNameField.target = self
        applicationNameField.action = #selector(applicationNameChanged(_:))
        applicationNameField.setContentHuggingPriority(.defaultLow, for: .horizontal)
        applicationNameField.widthAnchor.constraint(equalToConstant: 150).isActive = true
        applicationNameField.isEnabled = localModeCheckbox.state == .on
    }

    private func buildLayout() {
        let toolbar = NSStackView(views: [
            startStopButton,
            regularModeCheckbox,
            localModeCheckbox,
            applicationNameField
        ])
        toolbar.orientation = .horizontal
        toolbar.alignment = .centerY
        toolbar.distribution = .gravityAreas
        toolbar.spacing = 14
        toolbar.edgeInsets = NSEdgeInsets(top: 12, left: 14, bottom: 12, right: 14)
        toolbar.translatesAutoresizingMaskIntoConstraints = false

        let separator = NSBox()
        separator.boxType = .separator
        separator.translatesAutoresizingMaskIntoConstraints = false

        view.addSubview(toolbar)
        view.addSubview(separator)

        NSLayoutConstraint.activate([
            toolbar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            toolbar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            toolbar.topAnchor.constraint(equalTo: view.topAnchor),
            toolbar.heightAnchor.constraint(equalToConstant: 48),
            separator.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 12),
            separator.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -12),
            separator.topAnchor.constraint(equalTo: toolbar.bottomAnchor)
        ])
    }

    private func restoreConfiguration() {
        do {
            let settings = try configuration.load()
            regularModeCheckbox.state = settings.regularMode ? .on : .off
            localModeCheckbox.state = settings.localMode ? .on : .off
            applicationNameField.stringValue = settings.applicationName
            applicationNameField.isEnabled = settings.localMode
        } catch {
            show(error)
        }
    }

    @objc private func modeChanged(_ sender: NSButton) {
        applicationNameField.isEnabled = localModeCheckbox.state == .on
        saveConfiguration()
    }

    @objc private func applicationNameChanged(_ sender: NSTextField) {
        applicationNameSaveTask?.cancel()
        let task = DispatchWorkItem { [weak self] in
            self?.saveConfiguration()
        }
        applicationNameSaveTask = task
        DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: task)
    }

    private func saveConfiguration() {
        do {
            try configuration.save(AppSettings(
                regularMode: regularModeCheckbox.state == .on,
                localMode: localModeCheckbox.state == .on,
                applicationName: applicationNameField.stringValue
            ))
        } catch {
            show(error)
        }
    }

    private func show(_ error: Error) {
        let alert = NSAlert(error: error)
        alert.runModal()
    }
}

extension RootViewController: NSTextFieldDelegate {
    func controlTextDidEndEditing(_ notification: Notification) {
        applicationNameSaveTask?.cancel()
        applicationNameSaveTask = nil
        saveConfiguration()
    }
}
