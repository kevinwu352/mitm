//
//  RootViewController.swift
//  mitm
//

import Cocoa

final class RootViewController: NSViewController {
    private let configuration = AppConfiguration()
    private var applicationNameSaveTask: DispatchWorkItem?
    private var isMitmwebRunning = false
    private let startStopButton = NSButton()
    private let regularModeCheckbox = NSButton(checkboxWithTitle: "Regular", target: nil, action: nil)
    private let localModeCheckbox = NSButton(checkboxWithTitle: "Local", target: nil, action: nil)
    private let applicationNameField = NSTextField(string: "Runner")
    private var clickOutsideMonitor: Any?

    override func loadView() {
        view = NSView(frame: NSRect(x: 0, y: 0, width: 760, height: 440))
        view.wantsLayer = true
        view.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor

        configureControls()
        buildLayout()
        restoreConfiguration()
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        guard clickOutsideMonitor == nil else { return }
        clickOutsideMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
            guard let self,
                  let window = self.view.window,
                  event.window === window,
                  let fieldEditor = window.firstResponder as? NSTextView,
                  fieldEditor.delegate === self.applicationNameField,
                  let hitView = window.contentView?.hitTest(event.locationInWindow),
                  !hitView.isDescendant(of: self.applicationNameField) else {
                return event
            }

            window.makeFirstResponder(nil)
            return event
        }
    }

    override func viewWillDisappear() {
        super.viewWillDisappear()
        if let clickOutsideMonitor {
            NSEvent.removeMonitor(clickOutsideMonitor)
            self.clickOutsideMonitor = nil
        }
    }

    private func configureControls() {
        startStopButton.title = ""
        startStopButton.imagePosition = .imageOnly
        startStopButton.isBordered = false
        startStopButton.setButtonType(.momentaryPushIn)
        startStopButton.widthAnchor.constraint(equalToConstant: 44).isActive = true
        startStopButton.heightAnchor.constraint(equalToConstant: 44).isActive = true
        startStopButton.target = self
        startStopButton.action = #selector(toggleMitmwebState)
        updateStartStopButton()

        regularModeCheckbox.target = self
        regularModeCheckbox.action = #selector(modeChanged(_:))
        localModeCheckbox.target = self
        localModeCheckbox.action = #selector(modeChanged(_:))

        applicationNameField.placeholderString = "Application name"
        applicationNameField.alignment = .left
        applicationNameField.delegate = self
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
        toolbar.edgeInsets = NSEdgeInsets(top: 16, left: 14, bottom: 16, right: 14)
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
            toolbar.heightAnchor.constraint(equalToConstant: 64),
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

    private func scheduleApplicationNameSave() {
        applicationNameSaveTask?.cancel()
        let task = DispatchWorkItem { [weak self] in
            self?.applicationNameSaveTask = nil
            self?.saveConfiguration()
        }
        applicationNameSaveTask = task
        DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: task)
    }

    @objc private func toggleMitmwebState() {
        isMitmwebRunning.toggle()
        updateStartStopButton()
    }

    private func updateStartStopButton() {
        let symbolName = isMitmwebRunning ? "stop.circle.fill" : "play.circle.fill"
        let actionName = isMitmwebRunning ? "Stop" : "Start"
        startStopButton.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: actionName)?
            .withSymbolConfiguration(.init(pointSize: 24, weight: .semibold))
        startStopButton.contentTintColor = isMitmwebRunning ? .systemRed : .systemGreen
        startStopButton.setAccessibilityLabel("\(actionName) mitmweb")
        startStopButton.toolTip = "\(actionName) mitmweb"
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
    func controlTextDidChange(_ notification: Notification) {
        guard notification.object as? NSTextField === applicationNameField else { return }
        scheduleApplicationNameSave()
    }
}
