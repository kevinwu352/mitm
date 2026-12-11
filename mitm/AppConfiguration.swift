//
//  AppConfiguration.swift
//  mitm
//

import Foundation

struct AppSettings {
    var regularMode = false
    var localMode = false
    var applicationName = "Runner"
    var logPanelExpanded = true
}

struct AppConfiguration {
    private let directoryURL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".mitm", isDirectory: true)

    private var configurationURL: URL {
        directoryURL.appendingPathComponent(".config.yaml")
    }

    func prepareFiles() throws {
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: directoryURL, withIntermediateDirectories: true)

        if !fileManager.fileExists(atPath: configurationURL.path) {
            try save(AppSettings())
        }

        let rulesURL = directoryURL.appendingPathComponent("rules.txt")
        if !fileManager.fileExists(atPath: rulesURL.path) {
            let userDirectoryName = fileManager.homeDirectoryForCurrentUser.lastPathComponent
            let contents = "|/a/b/c/d|/Users/\(userDirectoryName)/.mitm/.abcd.json"
            try Data(contents.utf8).write(to: rulesURL, options: .atomic)
        }

        let mappingURL = directoryURL.appendingPathComponent(".abcd.json")
        if !fileManager.fileExists(atPath: mappingURL.path) {
            try Data().write(to: mappingURL, options: .atomic)
        }
    }

    func load() throws -> AppSettings {
        guard FileManager.default.fileExists(atPath: configurationURL.path) else {
            return AppSettings()
        }

        let contents = try String(contentsOf: configurationURL, encoding: .utf8)
        var settings = AppSettings()

        for line in contents.split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: ":", maxSplits: 1).map(String.init)
            guard parts.count == 2 else { continue }
            let key = parts[0].trimmingCharacters(in: .whitespaces)
            let value = parts[1].trimmingCharacters(in: .whitespaces)

            switch key {
            case "regular_mode":
                settings.regularMode = value == "true"
            case "local_mode":
                settings.localMode = value == "true"
            case "application_name":
                settings.applicationName = unquote(value)
            case "log_panel_expanded":
                settings.logPanelExpanded = value == "true"
            default:
                continue
            }
        }

        return settings
    }

    func save(_ settings: AppSettings) throws {
        let escapedName = settings.applicationName
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "\\n")
        let contents = """
        regular_mode: \(settings.regularMode)
        local_mode: \(settings.localMode)
        application_name: "\(escapedName)"
        log_panel_expanded: \(settings.logPanelExpanded)
        """
        try Data(contents.utf8).write(to: configurationURL, options: .atomic)
    }

    private func unquote(_ value: String) -> String {
        guard value.count >= 2, value.first == "\"", value.last == "\"" else {
            return value
        }
        return String(value.dropFirst().dropLast())
            .replacingOccurrences(of: "\\n", with: "\n")
            .replacingOccurrences(of: "\\\"", with: "\"")
            .replacingOccurrences(of: "\\\\", with: "\\")
    }
}
