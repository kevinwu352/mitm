//
//  RootViewController.swift
//  mitm
//

import Cocoa
import WebKit

final class RootViewController: NSViewController {
    private let configuration = AppConfiguration()
    private var applicationNameSaveTask: DispatchWorkItem?
    private var isMitmwebRunning = false
    private var mitmwebProcess: Process?
    private let startStopButton = NSButton()
    private let regularModeCheckbox = NSButton(checkboxWithTitle: "Regular", target: nil, action: nil)
    private let localModeCheckbox = NSButton(checkboxWithTitle: "Local", target: nil, action: nil)
    private let applicationNameField = NSTextField(string: "Runner")
    private let webView = WKWebView()
    private var clickOutsideMonitor: Any?
    private var terminationObserver: NSObjectProtocol?
    private var webToken: String?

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
        if terminationObserver == nil {
            terminationObserver = NotificationCenter.default.addObserver(
                forName: NSApplication.willTerminateNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                self?.stopMitmweb()
            }
        }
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
        webView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(webView)

        NSLayoutConstraint.activate([
            toolbar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            toolbar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            toolbar.topAnchor.constraint(equalTo: view.topAnchor),
            toolbar.heightAnchor.constraint(equalToConstant: 64),
            separator.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 12),
            separator.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -12),
            separator.topAnchor.constraint(equalTo: toolbar.bottomAnchor),
            webView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            webView.topAnchor.constraint(equalTo: separator.bottomAnchor, constant: 1),
            webView.bottomAnchor.constraint(equalTo: view.bottomAnchor)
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
        if let mitmwebProcess {
            guard isMitmwebRunning else { return }
            isMitmwebRunning = false
            webToken = nil
            if mitmwebProcess.isRunning { mitmwebProcess.terminate() }
            webView.loadHTMLString("<html><body>mitmweb stopped.</body></html>", baseURL: nil)
            updateStartStopButton()
            return
        }

        do {
            webView.loadHTMLString("<html><body style='font: 14px -apple-system; color: #777'>Starting mitmweb...</body></html>", baseURL: nil)
            let process = Process()
            let token = UUID().uuidString
            process.executableURL = URL(fileURLWithPath: "/opt/homebrew/bin/mitmweb")
            var arguments = ["--web-host", "127.0.0.1", "--web-port", "8081", "--no-web-open-browser", "--set", "web_password=\(token)"]
            if regularModeCheckbox.state == .on {
                arguments += ["--mode", "regular"]
            }
            if localModeCheckbox.state == .on {
                let name = applicationNameField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
                arguments += ["--mode", name.isEmpty ? "local" : "local:\(name)"]
            } else if regularModeCheckbox.state != .on {
                arguments += ["--mode", "regular"]
            }
            process.arguments = arguments
            process.terminationHandler = { [weak self] process in
                DispatchQueue.main.async {
                    guard let self, self.mitmwebProcess === process else { return }
                    let unexpectedExit = self.isMitmwebRunning
                    self.mitmwebProcess = nil
                    self.isMitmwebRunning = false
                    self.webToken = nil
                    self.updateStartStopButton()
                    if unexpectedExit {
                        self.webView.loadHTMLString("<html><body style='font: 14px -apple-system; color: #b42318'>mitmweb exited with status \(process.terminationStatus). Check that port 8081 is available.</body></html>", baseURL: nil)
                    }
                }
            }
            try process.run()
            mitmwebProcess = process
            webToken = token
            isMitmwebRunning = true
            updateStartStopButton()
            loadMitmwebWhenReady()
        } catch {
            show(error)
        }
    }

    private func loadMitmwebWhenReady(attempt: Int = 0) {
        guard isMitmwebRunning else { return }
        guard let token = webToken,
              let url = URL(string: "http://127.0.0.1:8081/?token=\(token)") else { return }
        guard attempt < 40 else {
            webView.loadHTMLString("<html><body style='font: 14px -apple-system; color: #b42318'>mitmweb did not become ready on port 8081.</body></html>", baseURL: nil)
            return
        }

        URLSession.shared.dataTask(with: url) { [weak self] _, response, _ in
            DispatchQueue.main.async {
                guard let self, self.isMitmwebRunning, self.webToken == token else { return }
                if (response as? HTTPURLResponse)?.statusCode == 200 {
                    self.webView.load(URLRequest(url: url))
                } else {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                        self.loadMitmwebWhenReady(attempt: attempt + 1)
                    }
                }
            }
        }.resume()
    }

    func stopMitmweb() {
        if let mitmwebProcess, mitmwebProcess.isRunning {
            mitmwebProcess.terminate()
        }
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
