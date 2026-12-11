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
    private let logPanelView = NSView()
    private let logScrollView = NSScrollView()
    private let logTextView = NSTextView()
    private let logPanelToolbarItem = NSToolbarItem(itemIdentifier: NSToolbarItem.Identifier("mitm.log-panel"))
    private let clearLogsToolbarItem = NSToolbarItem(itemIdentifier: NSToolbarItem.Identifier("mitm.clear-logs"))
    private weak var windowToolbar: NSToolbar?
    private var didSetInitialLogHeight = false
    private var isLogPanelCollapsed = false
    private var expandedLogPanelHeight: CGFloat = 150
    private var logSessionID = UUID()
    private var pendingLogData = Data()
    private var clickOutsideMonitor: Any?
    private var terminationObserver: NSObjectProtocol?
    private var webToken: String?

    private var collapsedDividerPosition: CGFloat {
        max(0, contentSplitView.bounds.height - contentSplitView.dividerThickness)
    }

    private func setLogPanelHeight(_ height: CGFloat) {
        let availableHeight = max(0, contentSplitView.bounds.height - contentSplitView.dividerThickness)
        contentSplitView.setPosition(max(0, availableHeight - height), ofDividerAt: 0)
    }

    override func loadView() {
        view = NSView(frame: NSRect(x: 0, y: 0, width: 760, height: 440))
        configureControls()
        buildLayout()
        restoreConfiguration()
        webView.loadHTMLString("<html><body>Ready</body></html>", baseURL: nil)
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        configureWindowToolbar()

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
        guard contentSplitView.bounds.height > 0 else { return }

        if isLogPanelCollapsed {
            if !logPanelView.isHidden { logPanelView.isHidden = true }
            if webView.frame != contentSplitView.bounds {
                splitView(contentSplitView, resizeSubviewsWithOldSize: contentSplitView.bounds.size)
            }
            return
        }

        guard !didSetInitialLogHeight else { return }
        didSetInitialLogHeight = true
        expandedLogPanelHeight = max(0, contentSplitView.bounds.height - contentSplitView.dividerThickness) / 2
        setLogPanelHeight(expandedLogPanelHeight)
    }

    private func configureControls() {
        startStopButton.title = ""
        startStopButton.imagePosition = .imageOnly
        startStopButton.setButtonType(.momentaryPushIn)
        startStopButton.target = self
        startStopButton.action = #selector(toggleMitmwebState)
        startStopButton.setAccessibilityLabel("Start mitmweb")
        updateStartStopButton()

        regularModeCheckbox.target = self
        regularModeCheckbox.action = #selector(modeChanged(_:))
        localModeCheckbox.target = self
        localModeCheckbox.action = #selector(modeChanged(_:))

        applicationNameField.placeholderString = "Application name"
        applicationNameField.delegate = self
        applicationNameField.widthAnchor.constraint(equalToConstant: 160).isActive = true

        logTextView.isEditable = false
        logTextView.isSelectable = true
        logTextView.isRichText = false
        logTextView.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        logTextView.textColor = .textColor
        logTextView.backgroundColor = .windowBackgroundColor
        logTextView.drawsBackground = false
        logTextView.textContainerInset = NSSize(width: 8, height: 6)
        logTextView.minSize = .zero
        logTextView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        logTextView.isVerticallyResizable = true
        logTextView.isHorizontallyResizable = false
        logTextView.autoresizingMask = [.width]
        logTextView.textContainer?.widthTracksTextView = true
        logTextView.textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)

        logScrollView.hasVerticalScroller = true
        logScrollView.drawsBackground = false
        logScrollView.backgroundColor = .windowBackgroundColor
        logScrollView.hasHorizontalScroller = false
        logScrollView.autohidesScrollers = true
        logScrollView.documentView = logTextView
        logTextView.frame = logScrollView.contentView.bounds
        logScrollView.setAccessibilityLabel("mitmweb logs")
    }

    private func buildLayout() {
        contentSplitView.isVertical = false
        contentSplitView.dividerStyle = .thin
        contentSplitView.delegate = self
        contentSplitView.translatesAutoresizingMaskIntoConstraints = false
        contentSplitView.addArrangedSubview(webView)
        contentSplitView.addArrangedSubview(logPanelView)
        logScrollView.translatesAutoresizingMaskIntoConstraints = false
        logPanelView.addSubview(logScrollView)
        NSLayoutConstraint.activate([
            logScrollView.topAnchor.constraint(equalTo: logPanelView.topAnchor),
            logScrollView.leadingAnchor.constraint(equalTo: logPanelView.leadingAnchor),
            logScrollView.trailingAnchor.constraint(equalTo: logPanelView.trailingAnchor),
            logScrollView.bottomAnchor.constraint(equalTo: logPanelView.bottomAnchor)
        ])
        view.addSubview(contentSplitView)

        NSLayoutConstraint.activate([
            contentSplitView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            contentSplitView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            contentSplitView.topAnchor.constraint(equalTo: view.topAnchor),
            contentSplitView.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])

        clearLogs()
    }

    private func configureWindowToolbar() {
        guard let window = view.window else { return }
        window.titleVisibility = .hidden
        window.toolbarStyle = .unifiedCompact
        guard window.toolbar == nil else { return }

        let toolbar = NSToolbar(identifier: NSToolbar.Identifier("mitm.main-toolbar"))
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        toolbar.allowsUserCustomization = false
        window.toolbar = toolbar
        windowToolbar = toolbar
        updateLogPanelToolbarItems()
    }

    private func updateLogPanelToolbarItems() {
        let panelAction = isLogPanelCollapsed ? "Show Logs" : "Hide Logs"
        logPanelToolbarItem.label = panelAction
        logPanelToolbarItem.paletteLabel = panelAction
        logPanelToolbarItem.image = NSImage(
            systemSymbolName: "rectangle.bottomthird.inset.filled",
            accessibilityDescription: panelAction
        )
        logPanelToolbarItem.toolTip = panelAction
        logPanelToolbarItem.target = self
        logPanelToolbarItem.action = #selector(toggleLogPanel)

        clearLogsToolbarItem.label = "Clear Logs"
        clearLogsToolbarItem.paletteLabel = "Clear Logs"
        clearLogsToolbarItem.image = NSImage(systemSymbolName: "trash", accessibilityDescription: "Clear logs")
        clearLogsToolbarItem.toolTip = "Clear logs"
        clearLogsToolbarItem.target = self
        clearLogsToolbarItem.action = #selector(clearLogs)
        windowToolbar?.validateVisibleItems()
    }

    @objc private func clearLogs() {
        logTextView.string = ""
        windowToolbar?.validateVisibleItems()
    }

    @objc private func toggleLogPanel() {
        guard contentSplitView.bounds.height > 0 else { return }

        if !isLogPanelCollapsed {
            expandedLogPanelHeight = max(logPanelView.frame.height, 72)
        }
        isLogPanelCollapsed.toggle()
        logPanelView.isHidden = isLogPanelCollapsed
        splitView(contentSplitView, resizeSubviewsWithOldSize: contentSplitView.bounds.size)
        if !isLogPanelCollapsed {
            setLogPanelHeight(expandedLogPanelHeight)
        }
        updateLogPanelToolbarItems()
        saveConfiguration()
    }

    private func receiveLogData(_ data: Data) {
        pendingLogData.append(data)
        guard !pendingLogData.isEmpty else { return }

        let endIndex: Data.Index
        if let newlineIndex = pendingLogData.lastIndex(of: 10) {
            endIndex = pendingLogData.index(after: newlineIndex)
        } else if pendingLogData.count > 65_536 {
            endIndex = pendingLogData.endIndex
        } else {
            return
        }

        let text = String(decoding: pendingLogData[..<endIndex], as: UTF8.self)
        pendingLogData.removeSubrange(..<endIndex)
        guard !text.isEmpty, let storage = logTextView.textStorage else { return }

        let shouldScrollToEnd = logScrollView.documentVisibleRect.maxY >= logTextView.bounds.maxY - 20
        storage.append(NSAttributedString(string: text, attributes: [
            .font: NSFont.monospacedSystemFont(ofSize: 11, weight: .regular),
            .foregroundColor: NSColor.textColor
        ]))

        if storage.length > 1_000_000 {
            let excessLength = storage.length - 1_000_000
            let safeRange = (storage.string as NSString)
                .rangeOfComposedCharacterSequences(for: NSRange(location: 0, length: excessLength))
            storage.deleteCharacters(in: safeRange)
        }

        if shouldScrollToEnd { logTextView.scrollToEndOfDocument(nil) }
        windowToolbar?.validateVisibleItems()
    }

    private func restoreConfiguration() {
        do {
            let settings = try configuration.load()
            regularModeCheckbox.state = settings.regularMode ? .on : .off
            localModeCheckbox.state = settings.localMode ? .on : .off
            applicationNameField.stringValue = settings.applicationName
            applicationNameField.isEnabled = settings.localMode
            isLogPanelCollapsed = !settings.logPanelExpanded
            logPanelView.isHidden = isLogPanelCollapsed
            updateLogPanelToolbarItems()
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
            self?.saveConfiguration()
        }
        applicationNameSaveTask = task
        DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: task)
    }

    @objc private func toggleMitmwebState() {
        if isMitmwebRunning {
            stopMitmweb()
            webView.loadHTMLString("<html><body>mitmweb stopped.</body></html>", baseURL: nil)
            return
        }

        webView.loadHTMLString("<html><body>Starting mitmweb...</body></html>", baseURL: nil)
        startMitmweb()
    }

    private func startMitmweb() {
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
            guard !data.isEmpty else {
                handle.readabilityHandler = nil
                return
            }
            DispatchQueue.main.async {
                guard self?.logSessionID == sessionID else { return }
                self?.receiveLogData(data)
            }
        }

        process.executableURL = URL(fileURLWithPath: "/opt/homebrew/bin/mitmweb")
        process.arguments = [
            "--web-host", "127.0.0.1",
            "--web-port", "8081",
            "--no-web-open-browser",
            "--set", "web_password=\(token)"
        ]

        if localModeCheckbox.state == .on {
            let name = applicationNameField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if !name.isEmpty { process.arguments?.append(contentsOf: ["--set", "app_name=\(name)"]) }
        }
        if regularModeCheckbox.state == .on { process.arguments?.append(contentsOf: ["--mode", "regular"]) }

        process.terminationHandler = { [weak self] process in
            DispatchQueue.main.async {
                guard let self, self.mitmwebProcess === process else { return }
                let unexpectedExit = self.isMitmwebRunning
                self.mitmwebProcess = nil
                self.isMitmwebRunning = false
                self.webToken = nil
                self.updateStartStopButton()
                if unexpectedExit {
                    self.webView.loadHTMLString(
                        "<html><body>mitmweb exited with status \(process.terminationStatus). Check that port 8081 is available.</body></html>",
                        baseURL: nil
                    )
                }
            }
        }

        do {
            try process.run()
            mitmwebProcess = process
            webToken = token
            isMitmwebRunning = true
            updateStartStopButton()
            loadMitmwebWhenReady()
        } catch {
            outputPipe.fileHandleForReading.readabilityHandler = nil
            receiveLogData(Data("Failed to start mitmweb: \(error.localizedDescription)\n".utf8))
            show(error)
        }
    }

    private func loadMitmwebWhenReady(attempt: Int = 0) {
        guard isMitmwebRunning,
              let token = webToken,
              let url = URL(string: "http://127.0.0.1:8081/?token=\(token)") else { return }
        guard attempt < 40 else {
            webView.loadHTMLString("<html><body>mitmweb did not become ready on port 8081.</body></html>", baseURL: nil)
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
        let symbolName = isMitmwebRunning ? "stop.fill" : "play.fill"
        let actionName = isMitmwebRunning ? "Stop" : "Start"
        startStopButton.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: actionName)
        startStopButton.toolTip = "\(actionName) mitmweb"
        startStopButton.setAccessibilityLabel("\(actionName) mitmweb")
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
    func splitView(_ splitView: NSSplitView, shouldHideDividerAt dividerIndex: Int) -> Bool {
        true
    }

    func splitView(_ splitView: NSSplitView, resizeSubviewsWithOldSize oldSize: NSSize) {
        if isLogPanelCollapsed {
            webView.frame = splitView.bounds
            logPanelView.frame = NSRect(x: 0, y: splitView.bounds.maxY, width: splitView.bounds.width, height: 0)
        } else {
            splitView.adjustSubviews()
        }
    }

    func splitView(_ splitView: NSSplitView, constrainMinCoordinate proposedMinimumPosition: CGFloat, ofSubviewAt dividerIndex: Int) -> CGFloat {
        if isLogPanelCollapsed { return collapsedDividerPosition }
        return 72
    }

    func splitView(_ splitView: NSSplitView, constrainMaxCoordinate proposedMaximumPosition: CGFloat, ofSubviewAt dividerIndex: Int) -> CGFloat {
        if isLogPanelCollapsed { return collapsedDividerPosition }
        let availableHeight = max(0, splitView.bounds.height - splitView.dividerThickness)
        return max(72, availableHeight - 120)
    }
}

extension RootViewController: NSToolbarItemValidation {
    func validateToolbarItem(_ item: NSToolbarItem) -> Bool {
        if item.itemIdentifier == clearLogsToolbarItem.itemIdentifier {
            return !isLogPanelCollapsed && !logTextView.string.isEmpty
        }
        return true
    }
}

extension RootViewController: NSToolbarDelegate {
    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [
            .flexibleSpace,
            .space,
            .init("mitm.start-stop"),
            .init("mitm.regular-mode"),
            .init("mitm.local-mode"),
            .init("mitm.application-name"),
            .init("mitm.clear-logs"),
            .init("mitm.log-panel")
        ]
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [
            .init("mitm.start-stop"),
            .flexibleSpace,
            .init("mitm.regular-mode"),
            .init("mitm.local-mode"),
            .init("mitm.application-name"),
            .flexibleSpace,
            .init("mitm.clear-logs"),
            .init("mitm.log-panel")
        ]
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier, willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        switch itemIdentifier.rawValue {
        case "mitm.start-stop", "mitm.regular-mode", "mitm.local-mode", "mitm.application-name":
            let item = NSToolbarItem(itemIdentifier: itemIdentifier)
            switch itemIdentifier.rawValue {
            case "mitm.start-stop":
                item.isNavigational = true
                item.label = "Start or Stop mitmweb"
                item.view = startStopButton
            case "mitm.regular-mode":
                item.label = "Regular Mode"
                item.view = regularModeCheckbox
            case "mitm.local-mode":
                item.label = "Local Mode"
                item.view = localModeCheckbox
            default:
                item.label = "Application Name"
                item.view = applicationNameField
            }
            item.paletteLabel = item.label
            return item
        case "mitm.log-panel":
            return logPanelToolbarItem
        case "mitm.clear-logs":
            return clearLogsToolbarItem
        default:
            return nil
        }
    }
}

extension RootViewController: NSTextFieldDelegate {
    func controlTextDidChange(_ notification: Notification) {
        guard notification.object as? NSTextField === applicationNameField else { return }
        scheduleApplicationNameSave()
    }
}
