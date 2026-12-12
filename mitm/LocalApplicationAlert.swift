import Cocoa

final class LocalApplicationAlert: NSObject, NSWindowDelegate {
    private let alert = NSAlert()
    private let nameField = NSTextField()
    private let fieldEditor = NSTextView()

    init(name: String) {
        super.init()
        alert.messageText = "Local Application"
        alert.informativeText = "Enter an application name for local mode. Leave empty to use regular mode only."
        alert.addButton(withTitle: "Confirm")
        alert.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
        nameField.stringValue = name
        nameField.font = EditorFont.regular
        nameField.isAutomaticTextCompletionEnabled = false
        nameField.allowsWritingTools = false
        nameField.setAccessibilityLabel("Application name")
        nameField.setFrameSize(NSSize(width: 320, height: nameField.intrinsicContentSize.height))
        configurePlainTextInput(fieldEditor)
        fieldEditor.isFieldEditor = true
        alert.accessoryView = nameField
        alert.window.delegate = self
        alert.window.initialFirstResponder = nameField
    }

    func windowWillReturnFieldEditor(_ sender: NSWindow, to client: Any?) -> Any? {
        fieldEditor
    }

    func present(for parent: NSWindow) async -> String? {
        guard await alert.beginSheetModal(for: parent) == .alertFirstButtonReturn else { return nil }
        return nameField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
