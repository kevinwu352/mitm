import Cocoa

private let mapLocalDialogContentSize = NSSize(width: 700, height: 400)

private func sizeMapLocalDialog(_ window: NSWindow, for parent: NSWindow) {
    guard let contentView = parent.contentView else { return }
    let availableFrame = NSRect(x: 0, y: 0,
                                width: max(0, contentView.bounds.width - 24),
                                height: max(0, contentView.bounds.height - 80))
    let availableContentSize = window.contentRect(forFrameRect: availableFrame).size
    window.setContentSize(NSSize(
        width: min(mapLocalDialogContentSize.width, availableContentSize.width),
        height: min(mapLocalDialogContentSize.height, availableContentSize.height)))
}

func configurePlainTextInput(_ textView: NSTextView) {
    textView.font = EditorFont.regular
    textView.isRichText = false
    textView.importsGraphics = false
    textView.smartInsertDeleteEnabled = false
    textView.isContinuousSpellCheckingEnabled = false
    textView.isGrammarCheckingEnabled = false
    textView.isAutomaticSpellingCorrectionEnabled = false
    textView.isAutomaticQuoteSubstitutionEnabled = false
    textView.isAutomaticDashSubstitutionEnabled = false
    textView.isAutomaticTextReplacementEnabled = false
    textView.isAutomaticLinkDetectionEnabled = false
    textView.isAutomaticDataDetectionEnabled = false
    textView.isAutomaticTextCompletionEnabled = false
    textView.enabledTextCheckingTypes = 0
    textView.inlinePredictionType = .no
    textView.mathExpressionCompletionType = .no
    textView.writingToolsBehavior = .none
}

struct MapLocalEntry: Codable, Equatable {
    let id: UInt64
    var requestPath: String
    var fileName: String
    var enabled: Bool
}

struct ParsedMapLocalResponse {
    var id: UInt64 = 0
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

final class MapLocalWindowController: NSWindowController, NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate {
    var onEntriesConfirmed: (([MapLocalEntry]) -> Void)?
    private let configuration: AppConfiguration
    private var entries: [MapLocalEntry]
    private var committedEntries: [MapLocalEntry]
    private var tableView = NSTableView()
    private var contextMenuRow: Int?
    private var errorLabel = NSTextField(labelWithString: "")
    private var editorWindowController: MapLocalEditorWindowController?
    private var inputWindowController: MapLocalInputWindowController?

    init(configuration: AppConfiguration) {
        self.configuration = configuration
        self.entries = (try? configuration.load().mapLocalEntries) ?? []
        self.committedEntries = self.entries
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 600), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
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
        tableView.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        let enabledColumn = column("On", identifier: "enabled", width: 24)
        enabledColumn.resizingMask = [.userResizingMask]
        let pathColumn = column("Path", identifier: "path", width: 275)
        pathColumn.resizingMask = [.userResizingMask, .autoresizingMask]
        let fileColumn = column("File", identifier: "file", width: 275)
        fileColumn.resizingMask = [.userResizingMask, .autoresizingMask]
        tableView.addTableColumn(enabledColumn)
        tableView.addTableColumn(pathColumn)
        tableView.addTableColumn(fileColumn)
        tableView.headerView = NSTableHeaderView()
        tableView.gridStyleMask = [.solidHorizontalGridLineMask]
        tableView.intercellSpacing.height = 6
        tableView.rowHeight = max(tableView.rowHeight,
                                  NSButton(title: "Delete", target: nil, action: nil).intrinsicContentSize.height)
        tableView.delegate = self
        tableView.dataSource = self
        tableView.doubleAction = #selector(editSelected)
        tableView.target = self
        tableView.menu = makeRowMenu()
        let addButton = NSButton(title: "Add", target: self, action: #selector(addEntry))
        let closeButton = NSButton(title: "Close", target: self, action: #selector(closeManagement))
        closeButton.keyEquivalent = "\u{1b}"
        errorLabel.isHidden = true
        errorLabel.font = EditorFont.systemContent
        let clearButton = NSButton(title: "Clear", target: self, action: #selector(confirmClear))
        let buttons = NSStackView(views: [addButton, clearButton, NSView(), errorLabel, closeButton])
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
        reload()
    }

    private func column(_ title: String, identifier: String, width: CGFloat) -> NSTableColumn {
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(identifier))
        column.title = title
        column.width = width
        return column
    }

    private func reload() { tableView.reloadData() }

    private func makeRowMenu() -> NSMenu {
        let menu = NSMenu()
        menu.delegate = self
        menu.addItem(withTitle: "Duplicate", action: #selector(duplicateSelectedRow(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Delete", action: #selector(deleteSelectedRow(_:)), keyEquivalent: "")
        return menu
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard let event = NSApp.currentEvent, event.type == .rightMouseDown else { return }
        let point = tableView.convert(event.locationInWindow, from: nil)
        let row = tableView.row(at: point)
        guard entries.indices.contains(row) else { return }
        tableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        contextMenuRow = row
    }

    @objc private func duplicateSelectedRow(_ sender: Any?) {
        let row = contextMenuRow ?? tableView.selectedRow
        guard entries.indices.contains(row) else { return }
        contextMenuRow = nil
        let original = entries[row]
        var savedIDs = Set(committedEntries.map(\.id))
        var newID: UInt64 = 1
        while savedIDs.contains(newID) {
            let nextID = newID.addingReportingOverflow(1)
            guard !nextID.overflow else { return }
            newID = nextID.partialValue
        }
        var newPath = "\(original.requestPath) copy"
        while entries.contains(where: { $0.requestPath == newPath }) {
            newPath += " copy"
        }
        let sourceFileName = (original.fileName as NSString).deletingPathExtension
        let fileExtension = (original.fileName as NSString).pathExtension
        var suffix = "_copy"
        var newFileName = sourceFileName + suffix + (fileExtension.isEmpty ? "" : ".\(fileExtension)")
        while FileManager.default.fileExists(atPath: responseURL(newFileName).path) || entries.contains(where: { $0.fileName == newFileName }) {
            suffix += "_copy"
            newFileName = sourceFileName + suffix + (fileExtension.isEmpty ? "" : ".\(fileExtension)")
        }
        let duplicate = MapLocalEntry(id: newID, requestPath: newPath, fileName: newFileName, enabled: original.enabled)
        do {
            let sourceURL = responseURL(original.fileName)
            let destinationURL = responseURL(newFileName)
            if FileManager.default.fileExists(atPath: sourceURL.path) {
                try FileManager.default.copyItem(at: sourceURL, to: destinationURL)
            } else {
                try writeResponse("", to: newFileName)
            }
            var updatedEntries = entries
            updatedEntries.insert(duplicate, at: row + 1)
            try configuration.saveMapLocalEntries(updatedEntries)
            entries = updatedEntries
            committedEntries = updatedEntries
            onEntriesConfirmed?(updatedEntries)
            reload()
        } catch {
            try? FileManager.default.removeItem(at: responseURL(newFileName))
            errorLabel.stringValue = error.localizedDescription
            errorLabel.isHidden = false
        }
    }

    @objc private func deleteSelectedRow(_ sender: Any?) {
        let row = contextMenuRow ?? tableView.selectedRow
        guard entries.indices.contains(row) else { return }
        contextMenuRow = nil
        confirmDelete(at: row)
    }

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
            field.font = EditorFont.regular
            return field
        }
        return nil
    }

    @objc private func toggleEntry(_ sender: NSButton) {
        guard entries.indices.contains(sender.tag) else { return }
        var updatedEntries = entries
        updatedEntries[sender.tag].enabled = sender.state == .on
        do {
            try configuration.saveMapLocalEntries(updatedEntries)
            entries = updatedEntries
            committedEntries = updatedEntries
            onEntriesConfirmed?(updatedEntries)
            errorLabel.isHidden = true
        } catch {
            sender.state = entries[sender.tag].enabled ? .on : .off
            errorLabel.stringValue = error.localizedDescription
            errorLabel.isHidden = false
        }
    }

    @objc private func addEntry() {
        let controller = MapLocalInputWindowController { [weak self] parsed in
            guard let self else { return }
            let fileName = self.makeFileName(for: parsed.requestPath)
            let entry = MapLocalEntry(id: parsed.id, requestPath: parsed.requestPath, fileName: fileName, enabled: true)
            self.editEntry(entry, responseBody: parsed.responseBody, at: nil)
        }
        controller.generateID(from: committedEntries)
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
                let savedRecords = try self.configuration.load().mapLocalEntries
                let current = savedRecords.first { $0.id == updated.id }
                let other = savedRecords.first { $0.requestPath == updated.requestPath && $0.id != updated.id }
                if other != nil {
                    let alert = NSAlert()
                    alert.messageText = "Request path already exists"
                    alert.informativeText = current == nil
                        ? "Update the saved record at \(updated.requestPath) with this response body?"
                        : "Merge these saved records at \(updated.requestPath) using this response body?"
                    alert.addButton(withTitle: current == nil ? "Update" : "Merge")
                    alert.addButton(withTitle: "Cancel")
                    guard let editorWindow = self.editorWindowController?.window,
                          await alert.beginSheetModal(for: editorWindow) == .alertFirstButtonReturn else { return false }
                }
                let fileName = self.makeFileName(for: updated.requestPath)
                let replacedIDs = Set([current?.id, other?.id].compactMap { $0 })
                let replacedRecords = savedRecords.filter { replacedIDs.contains($0.id) }
                let ownsFile = replacedRecords.contains { $0.fileName == fileName }
                if savedRecords.contains(where: { $0.fileName == fileName && !replacedIDs.contains($0.id) }) ||
                    (!ownsFile && FileManager.default.fileExists(atPath: self.responseURL(fileName).path)) {
                    let alert = NSAlert()
                    alert.messageText = "File name already exists"
                    alert.informativeText = "\(fileName) already exists. Change the request path before saving."
                    alert.addButton(withTitle: "OK")
                    if let editorWindow = self.editorWindowController?.window {
                        await alert.beginSheetModal(for: editorWindow)
                    }
                    return false
                }
                let target = other ?? current
                let savedEntry = MapLocalEntry(id: target?.id ?? updated.id, requestPath: updated.requestPath,
                                              fileName: fileName, enabled: target?.enabled ?? updated.enabled)
                try self.writeResponse(body, to: fileName)
                var savedEntries: [MapLocalEntry] = []
                for record in savedRecords {
                    if record.id == target?.id {
                        savedEntries.append(savedEntry)
                    } else if !replacedIDs.contains(record.id) {
                        savedEntries.append(record)
                    }
                }
                if target == nil { savedEntries.append(savedEntry) }
                try self.configuration.saveMapLocalEntries(savedEntries)
                for replaced in replacedRecords where replaced.fileName != fileName {
                    try? FileManager.default.removeItem(at: self.responseURL(replaced.fileName))
                }
                self.entries = savedEntries
                self.committedEntries = savedEntries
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

    private func confirmDelete(at row: Int) {
        guard entries.indices.contains(row), let window else { return }
        let removed = entries[row]
        let alert = NSAlert()
        alert.messageText = "Delete Map Local entry?"
        alert.informativeText = "Delete \(removed.requestPath) and its response file?"
        alert.addButton(withTitle: "Delete")
        alert.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
        Task { @MainActor in
            guard await alert.beginSheetModal(for: window) == .alertFirstButtonReturn else { return }
            let updatedEntries = self.entries.filter { $0.id != removed.id }
            do {
                try self.configuration.saveMapLocalEntries(updatedEntries)
                self.entries = updatedEntries
                self.committedEntries = updatedEntries
                self.onEntriesConfirmed?(updatedEntries)
                self.reload()
                let fileURL = self.responseURL(removed.fileName)
                if !updatedEntries.contains(where: { $0.fileName == removed.fileName }),
                   FileManager.default.fileExists(atPath: fileURL.path) {
                    try FileManager.default.removeItem(at: fileURL)
                }
                self.errorLabel.isHidden = true
            } catch {
                self.errorLabel.stringValue = error.localizedDescription
                self.errorLabel.isHidden = false
            }
        }
    }

    @objc private func confirmClear() {
        guard let window else { return }
        let alert = NSAlert()
        alert.messageText = "Clear all Map Local entries?"
        alert.informativeText = "This removes all entries and their response files."
        alert.addButton(withTitle: "Clear")
        alert.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
        Task { @MainActor in
            guard await alert.beginSheetModal(for: window) == .alertFirstButtonReturn else { return }
            do {
                let fileNames = Set(self.entries.map(\.fileName))
                try self.configuration.saveMapLocalEntries([])
                self.entries = []
                self.committedEntries = []
                self.onEntriesConfirmed?([])
                self.reload()
                for fileName in fileNames {
                    try? FileManager.default.removeItem(at: self.responseURL(fileName))
                }
                self.errorLabel.isHidden = true
            } catch {
                self.errorLabel.stringValue = error.localizedDescription
                self.errorLabel.isHidden = false
            }
        }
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

    @objc private func closeManagement() { dismiss() }

    private func dismiss() {
        guard let window else { return }
        window.sheetParent?.endSheet(window)
        window.orderOut(nil)
    }
    func windowShouldClose(_ sender: NSWindow) -> Bool { closeManagement(); return false }

    func window(_ window: NSWindow, willPositionSheet sheet: NSWindow, using rect: NSRect) -> NSRect {
        guard let contentView = window.contentView else { return rect }
        return NSRect(x: rect.origin.x, y: contentView.frame.maxY, width: rect.width, height: 0)
    }
}

final class MapLocalInputWindowController: NSWindowController {
    private var recordID: UInt64?

    func generateID(from savedEntries: [MapLocalEntry]) {
        guard recordID == nil else { return }
        let savedIDs = Set(savedEntries.map(\.id))
        var candidate: UInt64 = 1
        while savedIDs.contains(candidate) {
            let nextID = candidate.addingReportingOverflow(1)
            guard !nextID.overflow else { return }
            candidate = nextID.partialValue
        }
        recordID = candidate
    }
    private let completion: (ParsedMapLocalResponse) -> Void
    private var parsedResponse: ParsedMapLocalResponse?
    private let textView = NSTextView()
    private let messageLabel = NSTextField(labelWithString: "")

    init(completion: @escaping (ParsedMapLocalResponse) -> Void) {
        self.completion = completion
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: mapLocalDialogContentSize), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "New Map Local"
        super.init(window: window)
        buildInterface()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    private func buildInterface() {
        let scroll = NSScrollView(); scroll.hasVerticalScroller = true; scroll.documentView = textView; scroll.translatesAutoresizingMaskIntoConstraints = false
        configurePlainTextInput(textView)
        messageLabel.font = EditorFont.systemContent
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
        sizeMapLocalDialog(window, for: parent)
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
        guard let recordID else {
            messageLabel.stringValue = "The maximum record ID has been reached."
            return
        }
        var response = parsed
        response.id = recordID
        parsedResponse = response
        guard let window else { return }
        window.sheetParent?.endSheet(window, returnCode: .OK)
    }

    @objc private func cancelInput() {
        guard let window else { return }
        window.sheetParent?.endSheet(window, returnCode: .cancel)
    }
}

final class MapLocalEditorWindowController: NSWindowController, NSWindowDelegate {
    private var entry: MapLocalEntry
    private let responseBody: String
    private let completion: (MapLocalEntry, String) async -> Bool
    private var isSaving = false
    private let pathField = NSTextField()
    private let bodyView = NSTextView()
    private let fieldEditor = NSTextView()
    init(entry: MapLocalEntry, responseBody: String, completion: @escaping (MapLocalEntry, String) async -> Bool) {
        self.entry = entry; self.responseBody = responseBody; self.completion = completion
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: mapLocalDialogContentSize), styleMask: [.titled, .closable], backing: .buffered, defer: false); window.title = "Edit Map Local"
        super.init(window: window); buildInterface()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    private func buildInterface() {
        window?.delegate = self
        configurePlainTextInput(bodyView)
        configurePlainTextInput(fieldEditor)
        fieldEditor.isFieldEditor = true
        pathField.isAutomaticTextCompletionEnabled = false
        pathField.allowsWritingTools = false
        pathField.font = EditorFont.regular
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
    func windowWillReturnFieldEditor(_ sender: NSWindow, to client: Any?) -> Any? {
        fieldEditor
    }

    func showAsSheet(for parent: NSWindow?) {
        guard let parent, let window else { return }
        sizeMapLocalDialog(window, for: parent)
        parent.beginSheet(window, completionHandler: nil)
    }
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
