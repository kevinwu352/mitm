//
//  AppConfiguration.swift
//  mitm
//

import Foundation

struct AppSettings {
    var applicationName = "Runner"
    var logPanelExpanded = true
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
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: directoryURL, withIntermediateDirectories: true)

        if !fileManager.fileExists(atPath: configurationURL.path) {
            try save(AppSettings())
        }
        try migrateMapLocalFiles()
    }

    private func migrateMapLocalFiles() throws {
        let fileManager = FileManager.default
        let previousDirectory = directoryURL.appendingPathComponent("map-local", isDirectory: true)
        let settings = try load()
        for entry in settings.mapLocalEntries {
            let source = previousDirectory.appendingPathComponent(entry.fileName)
            let destination = directoryURL.appendingPathComponent(entry.fileName)
            guard fileManager.fileExists(atPath: source.path) else { continue }
            if fileManager.fileExists(atPath: destination.path) {
                guard try Data(contentsOf: source) == Data(contentsOf: destination) else {
                    throw CocoaError(.fileWriteFileExists, userInfo: [NSFilePathErrorKey: destination.path])
                }
                try fileManager.removeItem(at: source)
            } else {
                try fileManager.moveItem(at: source, to: destination)
            }
        }
    }

    func load() throws -> AppSettings {
        guard FileManager.default.fileExists(atPath: configurationURL.path) else {
            return AppSettings()
        }

        let contents = try String(contentsOf: configurationURL, encoding: .utf8)
        var settings = AppSettings()

        for line in contents.split(whereSeparator: \.isNewline) {
            guard let separator = line.firstIndex(of: ":") else { continue }
            let key = String(line[..<separator]).trimmingCharacters(in: .whitespaces)
            let value = String(line[line.index(after: separator)...]).trimmingCharacters(in: .whitespaces)

            switch key {
            case "log_panel_expanded":
                settings.logPanelExpanded = value == "true"
            case "map_local_entries":
                if let data = Data(base64Encoded: value), let entries = try? JSONDecoder().decode([MapLocalEntry].self, from: data) {
                    settings.mapLocalEntries = entries
                }
            default:
                continue
            }
        }

        return settings
    }

    func save(_ settings: AppSettings) throws {
        let contents = """
        log_panel_expanded: \(settings.logPanelExpanded)
        map_local_entries: \(mapLocalEntriesValue(settings.mapLocalEntries))
        """
        try Data(contents.utf8).write(to: configurationURL, options: .atomic)
    }

    func saveMapLocalEntries(_ entries: [MapLocalEntry]) throws {
        var settings = try load()
        settings.mapLocalEntries = entries
        try save(settings)
    }

    private func mapLocalEntriesValue(_ entries: [MapLocalEntry]) -> String {
        guard let data = try? JSONEncoder().encode(entries) else { return "[]" }
        return data.base64EncodedString()
    }
}
