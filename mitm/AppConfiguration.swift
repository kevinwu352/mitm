import Foundation

struct AppSettings {
    var localApplicationName = ""
    var logPanelExpanded = false
    var mapLocalEntries: [MapLocalEntry] = []
}

struct AppConfiguration {
    private let directoryURL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".mitm", isDirectory: true)

    private var configurationURL: URL {
        directoryURL.appendingPathComponent(".config.yaml")
    }

    var mapLocalDirectoryURL: URL { directoryURL }

    func prepareFiles() throws {
        try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        if !FileManager.default.fileExists(atPath: configurationURL.path) {
            try save(AppSettings())
        }
    }

    func load() throws -> AppSettings {
        guard FileManager.default.fileExists(atPath: configurationURL.path) else { return AppSettings() }
        let contents = try String(contentsOf: configurationURL, encoding: .utf8)
        var settings = AppSettings()
        var isReadingEntries = false
        var fields: [String: String] = [:]

        func appendEntry() {
            guard let idValue = fields["id"], let id = UInt64(idValue), id > 0,
                  !settings.mapLocalEntries.contains(where: { $0.id == id }),
                  let path = fields["request_path"], path.hasPrefix("/"),
                  let fileName = fields["file_name"], !fileName.isEmpty,
                  fileName == (fileName as NSString).lastPathComponent,
                  fileName != ".", fileName != "..",
                  let enabled = fields["enabled"], ["true", "false"].contains(enabled) else { return }
            settings.mapLocalEntries.append(MapLocalEntry(id: id, requestPath: path, fileName: fileName, enabled: enabled == "true"))
        }

        for rawLine in contents.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") { continue }
            if !rawLine.hasPrefix(" ") && !rawLine.hasPrefix("\t") {
                if isReadingEntries { appendEntry(); fields.removeAll() }
                isReadingEntries = line == "map_local_entries:"
                if line == "log_panel_expanded: true" { settings.logPanelExpanded = true }
                if line == "log_panel_expanded: false" { settings.logPanelExpanded = false }
                if line.hasPrefix("local_application_name:") {
                    let value = String(line.dropFirst("local_application_name:".count)).trimmingCharacters(in: .whitespaces)
                    settings.localApplicationName = scalar(value) ?? ""
                }
                continue
            }
            guard isReadingEntries else { continue }
            var fieldLine = line
            if fieldLine.hasPrefix("- ") {
                appendEntry()
                fields.removeAll()
                fieldLine = String(fieldLine.dropFirst(2))
            }
            guard let separator = fieldLine.firstIndex(of: ":") else { continue }
            let key = String(fieldLine[..<separator]).trimmingCharacters(in: .whitespaces)
            let value = String(fieldLine[fieldLine.index(after: separator)...]).trimmingCharacters(in: .whitespaces)
            if let decoded = scalar(value) { fields[key] = decoded }
        }
        if isReadingEntries { appendEntry() }
        return settings
    }

    func save(_ settings: AppSettings) throws {
        try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        var lines = ["log_panel_expanded: \(settings.logPanelExpanded)"]
        lines.append("local_application_name: \(quote(settings.localApplicationName))")
        if settings.mapLocalEntries.isEmpty {
            lines.append("map_local_entries: []")
        } else {
            lines.append("map_local_entries:")
            for entry in settings.mapLocalEntries {
                lines.append("  - id: \(entry.id)")
                lines.append("    request_path: \(quote(entry.requestPath))")
                lines.append("    file_name: \(quote(entry.fileName))")
                lines.append("    enabled: \(entry.enabled)")
            }
        }
        try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: configurationURL, options: .atomic)
    }

    func saveMapLocalEntries(_ entries: [MapLocalEntry]) throws {
        var settings = try load()
        settings.mapLocalEntries = entries
        try save(settings)
    }

    func saveLocalApplicationName(_ name: String) throws {
        var settings = try load()
        settings.localApplicationName = name
        try save(settings)
    }

    private func quote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "''") + "'"
    }

    private func scalar(_ value: String) -> String? {
        if value.hasPrefix("'") {
            guard value.count >= 2, value.hasSuffix("'") else { return nil }
            return String(value.dropFirst().dropLast()).replacingOccurrences(of: "''", with: "'")
        }
        if value.hasPrefix("\"") {
            return try? JSONDecoder().decode(String.self, from: Data(value.utf8))
        }
        guard !value.isEmpty, !["[", "{", "|", ">", "&", "*", "!"].contains(where: value.hasPrefix) else { return nil }
        return value.components(separatedBy: " #")[0].trimmingCharacters(in: .whitespaces)
    }
}
