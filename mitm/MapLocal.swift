import Cocoa

struct MapLocalEntry: Codable, Equatable {
    var requestPath: String
    var fileName: String
    var enabled: Bool
}

struct ParsedMapLocalResponse {
    var requestPath: String
    var responseBody: String
}

enum MapLocalParser {
    static func parse(_ text: String) -> ParsedMapLocalResponse? {
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n")
        let lines = normalized.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        guard let requestIndex = lines.firstIndex(where: { $0.range(of: "^[A-Z]+\\s+\\S+\\s+HTTP/", options: .regularExpression) != nil }) else { return nil }
        let requestParts = lines[requestIndex].split(separator: " ", maxSplits: 2).map(String.init)
        guard requestParts.count >= 2, let components = URLComponents(string: requestParts[1]) else { return nil }
        let responseIndex = lines.indices.dropFirst(requestIndex + 1).first { lines[$0].range(of: "^HTTP/\\d(?:\\.\\d)?\\s+", options: .regularExpression) != nil }
        guard let responseIndex else { return nil }
        var bodyStart = responseIndex + 1
        while bodyStart < lines.count, !lines[bodyStart].isEmpty { bodyStart += 1 }
        if bodyStart < lines.count { bodyStart += 1 }
        let body = bodyStart < lines.count ? lines[bodyStart...].joined(separator: "\n") : ""
        return ParsedMapLocalResponse(requestPath: components.path.isEmpty ? "/" : components.path, responseBody: body)
    }
}

final class MapLocalWindowController: NSWindowController, NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate {
    var onEntriesConfirmed: (([MapLocalEntry]) -> Void)?
    private let configuration: AppConfiguration
    private var entries: [MapLocalEntry]
    private var committedEntries: [MapLocalEntry]
    private var tableView = NSTableView()
    private var errorLabel = NSTextField(labelWithString: "")
    private var editorWindowController: MapLocalEditorWindowController?
    private var inputWindowController: MapLocalInputWindowController?
    private var originalFileNames: Set<String> = []
    private var deletedFileNames: Set<String> = []

    init(configuration: AppConfiguration) {
        self.configuration = configuration
        self.entries = (try? configuration.load().mapLocalEntries) ?? []
        self.committedEntries = self.entries
        self.originalFileNames = Set(self.entries.map(\.fileName))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 700, height: 430), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.title = "Map Local"
        super.init(window: window)
        window.delegate = self
        buildInterface()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func buildInterface() {
        let content = NSView()
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.documentView = tableView
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        tableView.addTableColumn(column("Enabled", identifier: "enabled", width: 70))
        tableView.addTableColumn(column("Request Path", identifier: "path", width: 360))
        tableView.addTableColumn(column("File", identifier: "file", width: 190))
        tableView.addTableColumn(column("Delete", identifier: "delete", width: 70))
        tableView.headerView = NSTableHeaderView()
        tableView.delegate = self
        tableView.dataSource = self
        tableView.doubleAction = #selector(editSelected)
        tableView.target = self
        let addButton = NSButton(title: "Add", target: self, action: #selector(addEntry))
        let confirmButton = NSButton(title: "Confirm", target: self, action: #selector(confirm))
        let cancelButton = NSButton(title: "Cancel", target: self, action: #selector(cancel))
        confirmButton.keyEquivalent = "\r"
        cancelButton.keyEquivalent = "\u{1b}"
        errorLabel.isHidden = true
        let buttons = NSStackView(views: [addButton, NSView(), errorLabel, cancelButton, confirmButton])
        buttons.orientation = .horizontal
        buttons.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(scrollView)
        content.addSubview(buttons)
        NSLayoutConstraint.activate([
            scrollView.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 12), scrollView.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -12), scrollView.topAnchor.constraint(equalTo: content.topAnchor, constant: 12), scrollView.bottomAnchor.constraint(equalTo: buttons.topAnchor, constant: -12),
            buttons.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 12), buttons.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -12), buttons.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -12)
        ])
        window?.contentView = content
        reload()
    }

    func reloadEntries() {
        entries = (try? configuration.load().mapLocalEntries) ?? []
        committedEntries = entries
        originalFileNames = Set(entries.map(\.fileName))
        deletedFileNames.removeAll()
        reload()
    }

    private func column(_ title: String, identifier: String, width: CGFloat) -> NSTableColumn {
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(identifier))
        column.title = title
        column.width = width
        return column
    }

    private func reload() { tableView.reloadData() }

    func numberOfRows(in tableView: NSTableView) -> Int { entries.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let identifier = tableColumn?.identifier.rawValue ?? ""
        if identifier == "enabled" {
            let button = NSButton(checkboxWithTitle: "", target: self, action: #selector(toggleEntry(_:)))
            button.state = entries[row].enabled ? .on : .off
            button.tag = row
            return button
        }
        if identifier == "path" || identifier == "file" {
            let field = NSTextField(labelWithString: identifier == "path" ? entries[row].requestPath : entries[row].fileName)
            return field
        }
        if identifier == "delete" {
            let button = NSButton(title: "Delete", target: self, action: #selector(deleteEntry(_:)))
            button.tag = row
            return button
        }
        return nil
    }

    @objc private func toggleEntry(_ sender: NSButton) {
        guard entries.indices.contains(sender.tag) else { return }
        entries[sender.tag].enabled = sender.state == .on
    }

    @objc private func addEntry() {
        let controller = MapLocalInputWindowController { [weak self] parsed in
            guard let self else { return }
            let fileName = self.makeFileName(for: parsed.requestPath)
            let entry = MapLocalEntry(requestPath: parsed.requestPath, fileName: fileName, enabled: true)
            self.editEntry(entry, responseBody: parsed.responseBody, at: nil)
        }
        inputWindowController = controller
        controller.showAsSheet(for: window) { [weak self] in
            self?.inputWindowController = nil
        }
    }

    @objc private func editSelected() {
        let row = tableView.clickedRow >= 0 ? tableView.clickedRow : tableView.selectedRow
        guard entries.indices.contains(row) else { return }
        editEntry(at: row)
    }

    private func editEntry(at index: Int) {
        let original = entries[index]
        editEntry(original, responseBody: readResponse(fileName: original.fileName), at: index)
    }

    private func editEntry(_ original: MapLocalEntry, responseBody: String, at index: Int?) {
        let controller = MapLocalEditorWindowController(entry: original, responseBody: responseBody) { [weak self] updated, body in
            guard let self else { return false }
            do {
                let matchingEntry = self.committedEntries.first {
                    $0.requestPath == updated.requestPath
                }
                let existing = self.committedEntries.first {
                    $0.requestPath == updated.requestPath && (index == nil || $0.fileName != original.fileName)
                }
                if let matchingEntry {
                    let existingBody = try String(contentsOf: self.responseURL(matchingEntry.fileName), encoding: .utf8)
                    let isSameBody = existingBody == body
                    let alert = NSAlert()
                    alert.messageText = "Request path already exists"
                    alert.informativeText = isSameBody
                        ? "\(updated.requestPath) already has the same response body. Confirm saving?"
                        : "\(updated.requestPath) already exists. Update the existing record with this response body?"
                    alert.addButton(withTitle: isSameBody ? "Confirm" : "Update")
                    alert.addButton(withTitle: "Cancel")
                    guard let editorWindow = self.editorWindowController?.window,
                          await alert.beginSheetModal(for: editorWindow) == .alertFirstButtonReturn else { return false }
                }
                let fileName = self.makeFileName(for: updated.requestPath)
                let isOriginalFile = index != nil && fileName == original.fileName
                let isExistingFile = existing?.fileName == fileName
                if !isOriginalFile && !isExistingFile && (self.committedEntries.contains(where: { $0.fileName == fileName }) || FileManager.default.fileExists(atPath: self.responseURL(fileName).path)) {
                    let alert = NSAlert()
                    alert.messageText = "File name already exists"
                    alert.informativeText = "\(fileName) already exists. Change the request path before saving."
                    alert.addButton(withTitle: "OK")
                    if let editorWindow = self.editorWindowController?.window {
                        await alert.beginSheetModal(for: editorWindow)
                    }
                    return false
                }
                let savedEntry = MapLocalEntry(requestPath: updated.requestPath, fileName: fileName, enabled: updated.enabled)
                try self.writeResponse(body, to: fileName)
                var updatedEntries = self.entries
                var savedEntries = self.committedEntries
                if let existing {
                    var replacement = savedEntry
                    replacement.enabled = existing.enabled
                    savedEntries.removeAll { $0.fileName == existing.fileName || (index != nil && $0.fileName == original.fileName) }
                    savedEntries.append(replacement)
                    let pendingEnabled = updatedEntries.first { $0.fileName == existing.fileName }?.enabled
                    updatedEntries.removeAll { $0.fileName == existing.fileName || (index != nil && $0.fileName == original.fileName) }
                    replacement.enabled = pendingEnabled ?? existing.enabled
                    if !self.deletedFileNames.contains(existing.fileName) { updatedEntries.append(replacement) }
                } else if let index {
                    updatedEntries[index] = savedEntry
                    if let committedIndex = savedEntries.firstIndex(where: { $0.fileName == original.fileName }) {
                        var committedEntry = savedEntry
                        committedEntry.enabled = savedEntries[committedIndex].enabled
                        savedEntries[committedIndex] = committedEntry
                    }
                } else {
                    updatedEntries.append(savedEntry)
                    savedEntries.append(savedEntry)
                }
                try self.configuration.saveMapLocalEntries(savedEntries)
                if index != nil, fileName != original.fileName {
                    try? FileManager.default.removeItem(at: self.responseURL(original.fileName))
                }
                if let existing, existing.fileName != fileName {
                    try? FileManager.default.removeItem(at: self.responseURL(existing.fileName))
                    if self.deletedFileNames.remove(existing.fileName) != nil {
                        self.deletedFileNames.insert(fileName)
                    }
                }
                self.entries = updatedEntries
                self.committedEntries = savedEntries
                self.originalFileNames = Set(savedEntries.map(\.fileName))
                self.onEntriesConfirmed?(savedEntries)
                self.reload()
                return true
            } catch {
                let alert = NSAlert(error: error)
                if let editorWindow = self.editorWindowController?.window {
                    await alert.beginSheetModal(for: editorWindow)
                }
                return false
            }
        }
        editorWindowController = controller
        controller.showAsSheet(for: window)
    }

    @objc private func deleteEntry(_ sender: NSButton) {
        guard entries.indices.contains(sender.tag) else { return }
        let removed = entries.remove(at: sender.tag)
        deletedFileNames.insert(removed.fileName)
        reload()
    }

    private func makeFileName(for path: String) -> String {
        let base = path.split(separator: "/").joined(separator: "_")
        let safe = base.isEmpty ? "root" : base.replacingOccurrences(of: "[^A-Za-z0-9_-]", with: "_", options: .regularExpression)
        return "\(safe).json"
    }

    private func responseURL(_ fileName: String) -> URL { configuration.mapLocalDirectoryURL.appendingPathComponent(fileName) }
    private func writeResponse(_ body: String, to fileName: String) throws {
        try FileManager.default.createDirectory(at: configuration.mapLocalDirectoryURL, withIntermediateDirectories: true)
        try Data(body.utf8).write(to: responseURL(fileName), options: .atomic)
    }
    private func readResponse(fileName: String) -> String { (try? String(contentsOf: responseURL(fileName), encoding: .utf8)) ?? "" }

    @objc private func confirm() {
        do {
            try configuration.saveMapLocalEntries(entries)
            for fileName in deletedFileNames {
                try? FileManager.default.removeItem(at: responseURL(fileName))
            }
            committedEntries = entries
            originalFileNames = Set(entries.map(\.fileName))
            deletedFileNames.removeAll()
            onEntriesConfirmed?(entries)
            dismiss()
        } catch { errorLabel.stringValue = error.localizedDescription; errorLabel.isHidden = false }
    }

    @objc private func cancel() {
        deletedFileNames.removeAll()
        entries = committedEntries
        reload()
        dismiss()
    }
    private func dismiss() { window?.orderOut(nil) }
    func windowShouldClose(_ sender: NSWindow) -> Bool { cancel(); return false }
}

final class MapLocalInputWindowController: NSWindowController {
    private let completion: (ParsedMapLocalResponse) -> Void
    private var parsedResponse: ParsedMapLocalResponse?
    private let textView = NSTextView()
    private let messageLabel = NSTextField(labelWithString: "")

    init(completion: @escaping (ParsedMapLocalResponse) -> Void) {
        self.completion = completion
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 650, height: 430), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "New Map Local"
        super.init(window: window)
        buildInterface()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    private func buildInterface() {
        let scroll = NSScrollView(); scroll.hasVerticalScroller = true; scroll.documentView = textView; scroll.translatesAutoresizingMaskIntoConstraints = false
        textView.isRichText = false
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.setAccessibilityLabel("HTTP request and response")
        let confirm = NSButton(title: "Confirm", target: self, action: #selector(confirmInput)); let cancel = NSButton(title: "Cancel", target: self, action: #selector(cancelInput))
        confirm.keyEquivalent = "\r"
        cancel.keyEquivalent = "\u{1b}"
        let stack = NSStackView(views: [NSView(), messageLabel, cancel, confirm]); stack.translatesAutoresizingMaskIntoConstraints = false
        let content = NSView(); content.addSubview(scroll); content.addSubview(stack); window?.contentView = content
        NSLayoutConstraint.activate([scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 12), scroll.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -12), scroll.topAnchor.constraint(equalTo: content.topAnchor, constant: 12), scroll.bottomAnchor.constraint(equalTo: stack.topAnchor, constant: -12), stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 12), stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -12), stack.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -12)])
    }
    func showAsSheet(for parent: NSWindow?, onDismiss: @escaping () -> Void) {
        guard let parent, let window else { onDismiss(); return }
        parent.beginSheet(window) { [self] response in
            window.orderOut(nil)
            if response == .OK, let parsedResponse {
                completion(parsedResponse)
            }
            onDismiss()
        }
    }

    @objc private func confirmInput() {
        guard let parsed = MapLocalParser.parse(textView.string) else {
            messageLabel.stringValue = "Could not find request path."
            return
        }
        parsedResponse = parsed
        guard let window else { return }
        window.sheetParent?.endSheet(window, returnCode: .OK)
    }

    @objc private func cancelInput() {
        guard let window else { return }
        window.sheetParent?.endSheet(window, returnCode: .cancel)
    }
}

final class MapLocalEditorWindowController: NSWindowController {
    private var entry: MapLocalEntry
    private let responseBody: String
    private let completion: (MapLocalEntry, String) async -> Bool
    private var isSaving = false
    private let pathField = NSTextField()
    private let bodyView = NSTextView()
    init(entry: MapLocalEntry, responseBody: String, completion: @escaping (MapLocalEntry, String) async -> Bool) {
        self.entry = entry; self.responseBody = responseBody; self.completion = completion
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 620, height: 400), styleMask: [.titled, .closable], backing: .buffered, defer: false); window.title = "Edit Map Local"
        super.init(window: window); buildInterface()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    private func buildInterface() {
        bodyView.isRichText = false
        bodyView.isVerticallyResizable = true
        bodyView.isHorizontallyResizable = false
        bodyView.autoresizingMask = [.width]
        bodyView.textContainer?.widthTracksTextView = true
        bodyView.setAccessibilityLabel("Response body")
        pathField.setAccessibilityLabel("Request path")
        pathField.stringValue = entry.requestPath; pathField.translatesAutoresizingMaskIntoConstraints = false
        let scroll = NSScrollView(); scroll.hasVerticalScroller = true; scroll.documentView = bodyView; scroll.translatesAutoresizingMaskIntoConstraints = false; bodyView.string = responseBody
        let confirm = NSButton(title: "Confirm", target: self, action: #selector(confirmEdit)); let cancel = NSButton(title: "Cancel", target: self, action: #selector(cancelEdit)); confirm.keyEquivalent = "\r"; cancel.keyEquivalent = "\u{1b}"; let buttons = NSStackView(views: [NSView(), cancel, confirm]); buttons.translatesAutoresizingMaskIntoConstraints = false
        let content = NSView(); content.addSubview(pathField); content.addSubview(scroll); content.addSubview(buttons); window?.contentView = content
        NSLayoutConstraint.activate([pathField.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 12), pathField.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -12), pathField.topAnchor.constraint(equalTo: content.topAnchor, constant: 12), scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 12), scroll.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -12), scroll.topAnchor.constraint(equalTo: pathField.bottomAnchor, constant: 12), scroll.bottomAnchor.constraint(equalTo: buttons.topAnchor, constant: -12), buttons.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 12), buttons.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -12), buttons.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -12)])
    }
    func showAsSheet(for parent: NSWindow?) { parent?.beginSheet(window!, completionHandler: nil) }
    @objc private func confirmEdit() {
        entry.requestPath = pathField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !entry.requestPath.isEmpty, !isSaving else { return }
        let updatedEntry = entry
        let responseBody = bodyView.string
        isSaving = true
        Task { @MainActor in
            let saved = await completion(updatedEntry, responseBody)
            isSaving = false
            guard saved, let window else { return }
            window.sheetParent?.endSheet(window)
            window.close()
        }
    }
    @objc private func cancelEdit() {
        guard !isSaving, let window else { return }
        window.sheetParent?.endSheet(window)
        window.close()
    }
}
