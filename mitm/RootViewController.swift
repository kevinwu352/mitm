//
//  RootViewController.swift
//  mitm
//

import Cocoa
import WebKit
import Darwin

final class RootViewController: NSViewController {
    private let configuration = AppConfiguration()
    var isMitmwebRunning = false
    private var mitmwebProcess: Process?
    private let startStopToolbarItem = NSToolbarItem(itemIdentifier: NSToolbarItem.Identifier("mitm.start-stop"))
    private let clearFlowsToolbarItem = NSToolbarItem(itemIdentifier: NSToolbarItem.Identifier("mitm.clear-flows"))
    private var isMitmwebPageReady = false
    private var clearFlowsRequestID: UUID?
    private let webView = WKWebView()
    private let contentSplitView = NSSplitView()
    private let logPanelView = NSView()
    private let logScrollView = NSScrollView()
    private let logTextView = NSTextView()
    private let logPanelToolbarItem = NSToolbarItem(itemIdentifier: NSToolbarItem.Identifier("mitm.log-panel"))
    private let clearLogsToolbarItem = NSToolbarItem(itemIdentifier: NSToolbarItem.Identifier("mitm.clear-logs"))
    private let mapLocalToolbarItem = NSToolbarItem(itemIdentifier: NSToolbarItem.Identifier("mitm.map-local"))
    private let localApplicationToolbarItem = NSToolbarItem(itemIdentifier: NSToolbarItem.Identifier("mitm.local-application"))
    private var localApplicationName = ""
    private let commandToolbarItem = NSToolbarItem(itemIdentifier: NSToolbarItem.Identifier("mitm.command"))
    private var commandWindowController: NSWindowController?
    private var nextWebToken = UUID().uuidString
    private var runningCommand: MitmwebCommand?
    private var mapLocalEntries: [MapLocalEntry] = []
    private var mapLocalWindowController: MapLocalWindowController?
    private weak var windowToolbar: NSToolbar?
    private var didSetInitialLogHeight = false
    private var isLogPanelCollapsed = false
    private var expandedLogPanelHeight: CGFloat = 150
    private var logSessionID = UUID()
    private var pendingLogData = Data()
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
        webView.uiDelegate = self
        webView.navigationDelegate = self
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
        startStopToolbarItem.target = self
        startStopToolbarItem.action = #selector(toggleMitmwebState)
        updateStartStopToolbarItem()

        clearFlowsToolbarItem.label = "Clear All Flows"
        clearFlowsToolbarItem.paletteLabel = clearFlowsToolbarItem.label
        clearFlowsToolbarItem.image = NSImage(systemSymbolName: "trash", accessibilityDescription: "Clear all flows")
        clearFlowsToolbarItem.toolTip = "Clear all flows"
        clearFlowsToolbarItem.target = self
        clearFlowsToolbarItem.action = #selector(clearAllFlows)

        logTextView.isEditable = false
        logTextView.isSelectable = true
        logTextView.isRichText = false
        logTextView.font = EditorFont.systemContent
        logTextView.minSize = .zero
        logTextView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        logTextView.isVerticallyResizable = true
        logTextView.isHorizontallyResizable = false
        logTextView.autoresizingMask = [.width]
        logTextView.textContainer?.widthTracksTextView = true
        logTextView.textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)

        logScrollView.hasVerticalScroller = true
        logScrollView.hasHorizontalScroller = false
        logScrollView.autohidesScrollers = true
        logScrollView.documentView = logTextView
        logTextView.frame = logScrollView.contentView.bounds
        logScrollView.setAccessibilityLabel("mitmweb logs")
    }

    private func buildLayout() {
        contentSplitView.isVertical = false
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
        guard window.toolbar == nil else { return }

        let toolbar = NSToolbar(identifier: NSToolbar.Identifier("mitm.main-toolbar"))
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        window.toolbar = toolbar
        window.titleVisibility = .hidden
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
        clearLogsToolbarItem.image = NSImage(systemSymbolName: "eraser", accessibilityDescription: "Clear logs")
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
            .font: EditorFont.systemContent,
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
            mapLocalEntries = settings.mapLocalEntries.filter(\.enabled)
            localApplicationName = settings.localApplicationName
            isLogPanelCollapsed = !settings.logPanelExpanded
            logPanelView.isHidden = isLogPanelCollapsed
            updateLogPanelToolbarItems()
        } catch {
            show(error)
        }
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

    @objc private func clearAllFlows() {
        guard isMitmwebRunning, isMitmwebPageReady, clearFlowsRequestID == nil,
              let token = webToken else { return }
        let requestID = UUID()
        clearFlowsRequestID = requestID
        windowToolbar?.validateVisibleItems()

        webView.callAsyncJavaScript("""
            if (location.origin !== "http://127.0.0.1:8081") {
                return "The mitmweb page is unavailable.";
            }
            const cookie = document.cookie.split(";").map(value => value.trim())
                .find(value => value.startsWith("_mitmproxy_xsrf="));
            if (!cookie) {
                return "The mitmweb session is unavailable. Reload mitmweb and try again.";
            }
            try {
                const response = await fetch("/clear", {
                    method: "POST",
                    credentials: "same-origin",
                    headers: { "X-XSRFToken": cookie.slice("_mitmproxy_xsrf=".length) },
                    redirect: "error"
                });
                return response.ok ? "" : `mitmweb returned HTTP ${response.status}.`;
            } catch {
                return "Could not connect to mitmweb. Try again when it is ready.";
            }
            """, arguments: [:], in: nil, in: .page) { [weak self] result in
            guard let self, self.clearFlowsRequestID == requestID else { return }
            self.clearFlowsRequestID = nil
            self.windowToolbar?.validateVisibleItems()
            guard self.isMitmwebRunning, self.webToken == token, self.isMitmwebPageReady else { return }
            let message: String
            switch result {
            case .success(let value):
                message = value as? String ?? "mitmweb returned an unexpected response."
            case .failure:
                message = "Could not run Clear All Flows in the mitmweb page."
            }
            guard !message.isEmpty else { return }
            let alert = NSAlert()
            alert.messageText = "Could Not Clear All Flows"
            alert.informativeText = message
            alert.addButton(withTitle: "OK")
            if let window = self.view.window {
                alert.beginSheetModal(for: window)
            } else {
                alert.runModal()
            }
        }
    }

    private func startMitmweb() {
        stopExistingMitmweb(onStopped: startMitmwebProcess)
    }

    private func startMitmwebProcess() {
        let process = Process()
        let token = nextWebToken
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
        process.arguments = mitmwebArguments(token: token)

        process.terminationHandler = { [weak self] process in
            DispatchQueue.main.async {
                guard let self, self.mitmwebProcess === process else { return }
                let unexpectedExit = self.isMitmwebRunning
                self.mitmwebProcess = nil
                self.isMitmwebRunning = false
                self.webToken = nil
                self.runningCommand = nil
                self.updateStartStopToolbarItem()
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
            nextWebToken = UUID().uuidString
            mitmwebProcess = process
            runningCommand = MitmwebCommand(executable: process.executableURL!.path, arguments: process.arguments ?? [])
            webToken = token
            isMitmwebRunning = true
            updateStartStopToolbarItem()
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

    private func stopExistingMitmweb(onStopped: @escaping () -> Void) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/lsof")
        process.arguments = ["-ti", "tcp:8081"]
        let outputPipe = Pipe()
        process.standardOutput = outputPipe
        process.standardError = Pipe()

        do {
            try process.run()
            let output = outputPipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            let processIDs = String(decoding: output, as: UTF8.self)
                .split(whereSeparator: \.isNewline)
                .compactMap { pid_t($0) }
                .filter { $0 != getpid() && isMitmwebProcess($0) }
            guard !processIDs.isEmpty else {
                onStopped()
                return
            }

            let signaledProcessIDs = processIDs.filter { kill($0, SIGTERM) == 0 }
            waitForExistingMitmwebExit(signaledProcessIDs, onStopped: onStopped)
        } catch {
            onStopped()
        }
    }

    private func isMitmwebProcess(_ processID: pid_t) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/ps")
        process.arguments = ["-p", String(processID), "-o", "command="]
        let outputPipe = Pipe()
        process.standardOutput = outputPipe
        process.standardError = Pipe()
        do {
            try process.run()
            let output = outputPipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return String(decoding: output, as: UTF8.self).localizedCaseInsensitiveContains("mitmweb")
        } catch {
            return false
        }
    }

    private func waitForExistingMitmwebExit(_ processIDs: [pid_t], onStopped: @escaping () -> Void) {
        let activeProcessIDs = processIDs.filter { kill($0, 0) == 0 }
        guard !activeProcessIDs.isEmpty else {
            onStopped()
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            self.waitForExistingMitmwebExit(activeProcessIDs, onStopped: onStopped)
        }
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
        updateStartStopToolbarItem()
    }

    private func updateStartStopToolbarItem() {
        let symbolName = isMitmwebRunning ? "stop.fill" : "play.fill"
        let actionName = isMitmwebRunning ? "Stop" : "Start"
        startStopToolbarItem.label = "\(actionName) mitmweb"
        startStopToolbarItem.paletteLabel = startStopToolbarItem.label
        startStopToolbarItem.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: startStopToolbarItem.label)
        startStopToolbarItem.toolTip = startStopToolbarItem.label
        if !isMitmwebRunning {
            isMitmwebPageReady = false
            clearFlowsRequestID = nil
        }
        windowToolbar?.validateVisibleItems()
    }

    private func saveConfiguration() {
        do {
            var settings = try configuration.load()
            settings.logPanelExpanded = !isLogPanelCollapsed
            try configuration.save(settings)
        } catch {
            show(error)
        }
    }

    private func mitmwebArguments(token: String) -> [String] {
        let generalArguments = [
            "--web-host", "127.0.0.1", "--web-port", "8081",
            "--no-web-open-browser", "--set", "web_password=\(token)"
        ]
        var modeArguments = ["--mode", "regular"]
        if !localApplicationName.isEmpty {
            modeArguments.append(contentsOf: ["--mode", "local:\(localApplicationName)"])
        }
        var mapLocalArguments: [String] = []
        for entry in mapLocalEntries {
            mapLocalArguments.append(contentsOf: ["--map-local", "|\(entry.requestPath)|\(configuration.mapLocalDirectoryURL.appendingPathComponent(entry.fileName).path)"])
        }
        return generalArguments + modeArguments + mapLocalArguments
    }

    @objc private func showMitmwebCommand() {
        let process = mitmwebProcess
        let executable = process?.executableURL?.path ?? "/opt/homebrew/bin/mitmweb"
        func shellQuote(_ value: String) -> String {
            if !value.isEmpty, value.range(of: "^[A-Za-z0-9_./:=@%+-]+$", options: .regularExpression) != nil {
                return value
            }
            return "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
        }
        func formatCommand(executable: String, arguments: [String]) -> String {
            var lines = [shellQuote(executable)]
            for argument in arguments {
                if argument.hasPrefix("--") {
                    lines.append("  " + shellQuote(argument))
                } else {
                    lines[lines.count - 1] += " " + shellQuote(argument)
                }
            }
            return lines.joined(separator: " \\\n")
        }
        let latest = formatCommand(executable: "/opt/homebrew/bin/mitmweb",
                                   arguments: mitmwebArguments(token: process?.isRunning == true ? webToken ?? nextWebToken : nextWebToken))
        let command: String
        if let process, process.isRunning {
            let current = formatCommand(executable: executable, arguments: process.arguments ?? [])
            let markedLatest = CommandLineDifference.marking(latest, comparedTo: current, marker: "+")
            let markedCurrent = CommandLineDifference.marking(current, comparedTo: latest, marker: "−")
            command = "Current Command\n\n\(markedCurrent)\n\nLatest Command\n\n\(markedLatest)"
        } else {
            command = latest
        }
        let textView = NSTextView()
        textView.isRichText = false
        textView.font = EditorFont.regular
        textView.isEditable = false
        textView.isSelectable = true
        textView.string = command
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.setAccessibilityLabel("mitmweb command")
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.documentView = textView
        if commandWindowController == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 820, height: 600),
                                  styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
            window.title = "Command"
            commandWindowController = NSWindowController(window: window)
        }
        guard let window = commandWindowController?.window else { return }
        let closeButton = NSButton(title: "Close", target: self, action: #selector(closeCommandWindow))
        closeButton.keyEquivalent = "\u{1b}"
        let buttons = NSStackView(views: [NSView(), closeButton])
        buttons.translatesAutoresizingMaskIntoConstraints = false
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        let content = NSView()
        content.addSubview(scrollView)
        content.addSubview(buttons)
        window.contentView = content
        NSLayoutConstraint.activate([
            scrollView.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 12),
            scrollView.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -12),
            scrollView.topAnchor.constraint(equalTo: content.topAnchor, constant: 12),
            scrollView.bottomAnchor.constraint(equalTo: buttons.topAnchor, constant: -12),
            buttons.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 12),
            buttons.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -12),
            buttons.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -12)
        ])
        if let mainWindow = view.window, window.sheetParent == nil {
            window.maxSize = mainWindow.frame.size
            var frame = window.frame
            frame.size.width = min(frame.width, mainWindow.frame.width)
            frame.size.height = min(frame.height, mainWindow.frame.height)
            window.setFrame(frame, display: false)
            mainWindow.beginSheet(window)
        }
    }

    @objc private func closeCommandWindow() {
        guard let window = commandWindowController?.window else { return }
        window.sheetParent?.endSheet(window)
        window.orderOut(nil)
    }

    @objc private func showLocalApplication() {
        guard let window = view.window, window.attachedSheet == nil else { return }
        Task { @MainActor in
            do {
                let savedName = try configuration.load().localApplicationName
                let alert = LocalApplicationAlert(name: savedName)
                guard let name = await alert.present(for: window) else { return }
                try configuration.saveLocalApplicationName(name)
                localApplicationName = name
                    } catch {
                await NSAlert(error: error).beginSheetModal(for: window)
            }
        }
    }

    private func showMapLocalWindow() {
        if mapLocalWindowController == nil {
            mapLocalWindowController = MapLocalWindowController(configuration: configuration)
        } else {
            mapLocalWindowController?.reloadEntries()
        }
        mapLocalWindowController?.onEntriesConfirmed = { [weak self] entries in
            self?.mapLocalEntries = entries.filter(\.enabled)
        }
        if let mainWindow = view.window, let mapLocalWindow = mapLocalWindowController?.window,
           mapLocalWindow.sheetParent == nil {
            mapLocalWindow.maxSize = mainWindow.frame.size
            var frame = mapLocalWindow.frame
            frame.size.width = min(frame.width, mainWindow.frame.width)
            frame.size.height = min(frame.height, mainWindow.frame.height)
            mapLocalWindow.setFrame(frame, display: false)
            mainWindow.beginSheet(mapLocalWindow)
        }
    }

    private func show(_ error: Error) {
        let alert = NSAlert(error: error)
        alert.runModal()
    }
}

extension RootViewController: WKNavigationDelegate {
    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        isMitmwebPageReady = false
        clearFlowsRequestID = nil
        windowToolbar?.validateVisibleItems()
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        let url = webView.url
        isMitmwebPageReady = isMitmwebRunning && url?.scheme == "http"
            && url?.host == "127.0.0.1" && url?.port == 8081 && url?.path == "/"
        windowToolbar?.validateVisibleItems()
    }
}

extension RootViewController: WKUIDelegate {
    func webView(
        _ webView: WKWebView,
        runJavaScriptAlertPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping () -> Void
    ) {
        let alert = NSAlert()
        alert.messageText = message
        alert.addButton(withTitle: "OK")
        presentJavaScriptDialog(alert, for: webView) { _ in
            completionHandler()
        }
    }

    func webView(
        _ webView: WKWebView,
        runJavaScriptConfirmPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping (Bool) -> Void
    ) {
        if message == "Delete all flows?" {
            completionHandler(true)
            return
        }

        let alert = NSAlert()
        alert.messageText = message
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
        presentJavaScriptDialog(alert, for: webView) { response in
            completionHandler(response == .alertFirstButtonReturn)
        }
    }

    func webView(
        _ webView: WKWebView,
        runJavaScriptTextInputPanelWithPrompt prompt: String,
        defaultText: String?,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping (String?) -> Void
    ) {
        let alert = NSAlert()
        alert.messageText = prompt
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"

        let inputField = NSTextField()
        inputField.stringValue = defaultText ?? ""
        inputField.font = EditorFont.regular
        inputField.setAccessibilityLabel(prompt)
        inputField.setFrameSize(NSSize(width: 320, height: inputField.intrinsicContentSize.height))
        alert.accessoryView = inputField
        alert.window.initialFirstResponder = inputField

        presentJavaScriptDialog(alert, for: webView) { response in
            completionHandler(response == .alertFirstButtonReturn ? inputField.stringValue : nil)
        }
    }

    private func presentJavaScriptDialog(
        _ alert: NSAlert,
        for webView: WKWebView,
        completionHandler: @escaping (NSApplication.ModalResponse) -> Void
    ) {
        if let window = webView.window {
            alert.beginSheetModal(for: window, completionHandler: completionHandler)
        } else {
            completionHandler(alert.runModal())
        }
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
        if item.itemIdentifier == clearFlowsToolbarItem.itemIdentifier {
            return isMitmwebRunning && isMitmwebPageReady && clearFlowsRequestID == nil
        }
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
            .init("mitm.clear-flows"),
            .init("mitm.local-application"),
            .init("mitm.map-local"),
            .init("mitm.command"),
            .init("mitm.clear-logs"),
            .init("mitm.log-panel")
        ]
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [
            .init("mitm.start-stop"),
            .space,
            .init("mitm.local-application"),
            .init("mitm.map-local"),
            .init("mitm.command"),
            .space,
            .init("mitm.clear-flows"),
            .flexibleSpace,
            .init("mitm.clear-logs"),
            .init("mitm.log-panel")
        ]
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier, willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        switch itemIdentifier.rawValue {
        case "mitm.start-stop":
            return startStopToolbarItem
        case "mitm.clear-flows":
            return clearFlowsToolbarItem
        case "mitm.map-local":
            mapLocalToolbarItem.label = "Map Local"
            mapLocalToolbarItem.image = NSImage(systemSymbolName: "list.bullet", accessibilityDescription: "Map Local")
            mapLocalToolbarItem.target = self
            mapLocalToolbarItem.action = #selector(openMapLocal)
            return mapLocalToolbarItem
        case "mitm.local-application":
            localApplicationToolbarItem.label = "Local Application"
            localApplicationToolbarItem.image = NSImage(systemSymbolName: "characters.lowercase", accessibilityDescription: "Set local application")
            localApplicationToolbarItem.target = self
            localApplicationToolbarItem.action = #selector(showLocalApplication)
            return localApplicationToolbarItem
        case "mitm.log-panel":
            return logPanelToolbarItem
        case "mitm.command":
            commandToolbarItem.label = "mitmweb Command"
            commandToolbarItem.image = NSImage(systemSymbolName: "terminal", accessibilityDescription: "Show mitmweb command")
            commandToolbarItem.target = self
            commandToolbarItem.action = #selector(showMitmwebCommand)
            return commandToolbarItem
        case "mitm.clear-logs":
            return clearLogsToolbarItem
        default:
            return nil
        }
    }
}

extension RootViewController {
    @objc private func openMapLocal() { showMapLocalWindow() }
}
