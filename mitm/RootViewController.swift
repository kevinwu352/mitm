//
//  RootViewController.swift
//  mitm
//

import Cocoa
import WebKit

final class RootViewController: NSViewController {
    private let configuration = AppConfiguration()
    private var applicationNameSaveTask: DispatchWorkItem?
    var isMitmwebRunning = false
    private var mitmwebProcess: Process?
    private let startStopButton = NSButton()
    private let regularModeCheckbox = NSButton(checkboxWithTitle: "Regular", target: nil, action: nil)
    private let localModeCheckbox = NSButton(checkboxWithTitle: "Local", target: nil, action: nil)
    private let applicationNameField = NSTextField(string: "Runner")
    private let webView = WKWebView()
    private let contentSplitView = NSSplitView()
    private let logScrollView = NSScrollView()
    private let logTextView = NSTextView()
    private let toggleLogsButton = NSButton()
    private let logHeader = NSStackView()
    private var didSetInitialLogHeight = false
    private var isLogPanelCollapsed = false
    private var expandedLogPanelHeight: CGFloat = 150

    private var collapsedDividerPosition: CGFloat {
        max(0, contentSplitView.bounds.height - logHeader.fittingSize.height - contentSplitView.dividerThickness)
    }
    private var logSessionID = UUID()
    private var pendingLogData = Data()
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

    override func viewDidLayout() {
        super.viewDidLayout()
        if isLogPanelCollapsed {
            logScrollView.isHidden = true
            if abs(webView.frame.height - collapsedDividerPosition) > 0.5 {
                contentSplitView.setPosition(collapsedDividerPosition, ofDividerAt: 0)
            }
            return
        }
        guard !didSetInitialLogHeight, contentSplitView.bounds.height > 0 else { return }
        didSetInitialLogHeight = true
        logScrollView.isHidden = false
        contentSplitView.setPosition(max(120, contentSplitView.bounds.height - 150), ofDividerAt: 0)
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
        contentSplitView.isVertical = false
        contentSplitView.dividerStyle = .thin
        contentSplitView.delegate = self
        contentSplitView.translatesAutoresizingMaskIntoConstraints = false
        contentSplitView.addArrangedSubview(webView)
        contentSplitView.addArrangedSubview(makeLogPanel())
        view.addSubview(contentSplitView)

        NSLayoutConstraint.activate([
            toolbar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            toolbar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            toolbar.topAnchor.constraint(equalTo: view.topAnchor),
            toolbar.heightAnchor.constraint(equalToConstant: 64),
            separator.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 12),
            separator.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -12),
            separator.topAnchor.constraint(equalTo: toolbar.bottomAnchor),
            contentSplitView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            contentSplitView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            contentSplitView.topAnchor.constraint(equalTo: separator.bottomAnchor, constant: 1),
            contentSplitView.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
    }

    private func makeLogPanel() -> NSView {
        let title = NSTextField(labelWithString: "mitmweb Logs")
        title.font = .systemFont(ofSize: 11, weight: .semibold)
        title.textColor = .secondaryLabelColor
        let trashImage = NSImage(systemSymbolName: "trash", accessibilityDescription: "Clear logs")?
            .withSymbolConfiguration(.init(paletteColors: [.systemGray]))
        trashImage?.isTemplate = false
        let clearButton = NSButton(title: "", target: self, action: #selector(clearLogs))
        clearButton.image = trashImage
        clearButton.imagePosition = .imageOnly
        clearButton.bezelStyle = .toolbar
        clearButton.toolTip = "Clear logs"
        clearButton.setAccessibilityLabel("Clear logs")
        toggleLogsButton.target = self
        toggleLogsButton.action = #selector(toggleLogPanel)
        updateLogPanelButton()
        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let header = logHeader
        [title, spacer, clearButton, toggleLogsButton].forEach { header.addArrangedSubview($0) }
        header.spacing = 8
        header.edgeInsets = NSEdgeInsets(top: 5, left: 10, bottom: 5, right: 10)

        logTextView.isEditable = false
        logTextView.isSelectable = true
        logTextView.isRichText = false
        logTextView.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        logTextView.textColor = .textColor
        logTextView.backgroundColor = .textBackgroundColor
        logTextView.textContainerInset = NSSize(width: 8, height: 6)
        logTextView.isVerticallyResizable = true
        logTextView.isHorizontallyResizable = false
        logTextView.autoresizingMask = [.width]
        logTextView.textContainer?.widthTracksTextView = true
        logTextView.textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
        logScrollView.hasVerticalScroller = true
        logScrollView.autohidesScrollers = true
        logScrollView.documentView = logTextView
        logScrollView.setAccessibilityLabel("mitmweb logs")

        let panel = NSView()
        header.translatesAutoresizingMaskIntoConstraints = false
        logScrollView.translatesAutoresizingMaskIntoConstraints = false
        panel.addSubview(header)
        panel.addSubview(logScrollView)
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: panel.topAnchor),
            header.leadingAnchor.constraint(equalTo: panel.leadingAnchor),
            header.trailingAnchor.constraint(equalTo: panel.trailingAnchor),
            logScrollView.topAnchor.constraint(equalTo: header.bottomAnchor),
            logScrollView.leadingAnchor.constraint(equalTo: panel.leadingAnchor),
            logScrollView.trailingAnchor.constraint(equalTo: panel.trailingAnchor),
            logScrollView.bottomAnchor.constraint(equalTo: panel.bottomAnchor)
        ])
        return panel
    }

    @objc private func clearLogs() {
        logTextView.string = ""
    }

    @objc private func toggleLogPanel() {
        if !isLogPanelCollapsed {
            expandedLogPanelHeight = contentSplitView.arrangedSubviews[1].frame.height
        }
        isLogPanelCollapsed.toggle()
        logScrollView.isHidden = isLogPanelCollapsed
        contentSplitView.setPosition(
            isLogPanelCollapsed ? collapsedDividerPosition : max(120, contentSplitView.bounds.height - expandedLogPanelHeight - contentSplitView.dividerThickness),
            ofDividerAt: 0
        )
        updateLogPanelButton()
        saveConfiguration()
    }

    private func updateLogPanelButton() {
        let symbolColor: NSColor = isLogPanelCollapsed ? .systemGray : .controlAccentColor
        let image = NSImage(systemSymbolName: "rectangle.bottomthird.inset.filled", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(paletteColors: [symbolColor]))
        image?.isTemplate = false
        toggleLogsButton.title = ""
        toggleLogsButton.image = image
        toggleLogsButton.imagePosition = .imageOnly
        toggleLogsButton.bezelStyle = .toolbar
        toggleLogsButton.toolTip = isLogPanelCollapsed ? "Show mitmweb logs" : "Hide mitmweb logs"
        toggleLogsButton.setAccessibilityLabel(toggleLogsButton.toolTip)
    }

    private func receiveLogData(_ data: Data) {
        pendingLogData.append(data)
        let endIndex: Data.Index
        if data.isEmpty {
            endIndex = pendingLogData.endIndex
        } else if let newlineIndex = pendingLogData.lastIndex(of: 10) {
            endIndex = pendingLogData.index(after: newlineIndex)
        } else if pendingLogData.count >= 65_536 {
            endIndex = pendingLogData.endIndex
        } else {
            return
        }
        let text = String(decoding: pendingLogData[..<endIndex], as: UTF8.self)
        pendingLogData.removeSubrange(..<endIndex)
        guard !text.isEmpty, let storage = logTextView.textStorage else { return }
        let wasAtBottom = logScrollView.documentVisibleRect.maxY >= logTextView.bounds.maxY - 20
        storage.append(NSAttributedString(string: text, attributes: [
            .font: NSFont.monospacedSystemFont(ofSize: 11, weight: .regular),
            .foregroundColor: NSColor.textColor
        ]))
        let overflow = storage.length - 1_000_000
        if overflow > 0 {
            let range = (storage.string as NSString).rangeOfComposedCharacterSequences(for: NSRange(location: 0, length: overflow))
            storage.deleteCharacters(in: range)
        }
        if wasAtBottom {
            logTextView.scrollToEndOfDocument(nil)
        }
    }

    private func restoreConfiguration() {
        do {
            let settings = try configuration.load()
            regularModeCheckbox.state = settings.regularMode ? .on : .off
            localModeCheckbox.state = settings.localMode ? .on : .off
            applicationNameField.stringValue = settings.applicationName
            applicationNameField.isEnabled = settings.localMode
            isLogPanelCollapsed = !settings.logPanelExpanded
            logScrollView.isHidden = isLogPanelCollapsed
            updateLogPanelButton()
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
            let outputPipe = Pipe()
            let sessionID = UUID()
            logSessionID = sessionID
            pendingLogData.removeAll()
            process.standardOutput = outputPipe
            process.standardError = outputPipe
            var environment = ProcessInfo.processInfo.environment
            environment["PYTHONUNBUFFERED"] = "1"
            environment["NO_COLOR"] = "1"
            environment["TERM"] = "dumb"
            process.environment = environment
            outputPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
                let data = handle.availableData
                if data.isEmpty {
                    handle.readabilityHandler = nil
                }
                DispatchQueue.main.async {
                    guard let self, self.logSessionID == sessionID else { return }
                    self.receiveLogData(data)
                }
            }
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
            do {
                try process.run()
            } catch {
                outputPipe.fileHandleForReading.readabilityHandler = nil
                receiveLogData(Data("Failed to start mitmweb: \(error.localizedDescription)\n".utf8))
                throw error
            }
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

    func stopMitmweb(onStopped: (() -> Void)? = nil) {
        guard let mitmwebProcess, mitmwebProcess.isRunning else {
            onStopped?()
            return
        }

        if let onStopped {
            let previousTerminationHandler = mitmwebProcess.terminationHandler
            mitmwebProcess.terminationHandler = { process in
                previousTerminationHandler?(process)
                DispatchQueue.main.async(execute: onStopped)
            }
        }

        isMitmwebRunning = false
        mitmwebProcess.terminate()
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
            applicationName: applicationNameField.stringValue,
            logPanelExpanded: !isLogPanelCollapsed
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

extension RootViewController: NSSplitViewDelegate {
    func splitView(_ splitView: NSSplitView, constrainMinCoordinate proposedMinimumPosition: CGFloat, ofSubviewAt dividerIndex: Int) -> CGFloat {
        isLogPanelCollapsed ? collapsedDividerPosition : min(120, splitView.bounds.height / 2)
    }

    func splitView(_ splitView: NSSplitView, constrainMaxCoordinate proposedMaximumPosition: CGFloat, ofSubviewAt dividerIndex: Int) -> CGFloat {
        isLogPanelCollapsed ? collapsedDividerPosition : max(splitView.bounds.height / 2, splitView.bounds.height - 72)
    }
}

extension RootViewController: NSTextFieldDelegate {
    func controlTextDidChange(_ notification: Notification) {
        guard notification.object as? NSTextField === applicationNameField else { return }
        scheduleApplicationNameSave()
    }
}
