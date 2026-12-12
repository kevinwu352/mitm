import Foundation

enum CommandLineDifference {
    static func marking(_ command: String, comparedTo other: String, marker: String) -> String {
        var unmatched = Dictionary(lines(in: command, excluding: other).map { ($0, 1) }, uniquingKeysWith: +)
        return command.components(separatedBy: .newlines).enumerated().map { index, line in
            var normalized = line.trimmingCharacters(in: .whitespaces)
            if normalized.hasSuffix(" \\") { normalized.removeLast(2) }
            normalized = normalized.trimmingCharacters(in: .whitespaces)
            let indentation = index == 0 ? "" : "  "
            let continuation = line.trimmingCharacters(in: .whitespaces).hasSuffix(" \\") ? " \\" : ""
            if let count = unmatched[normalized], count > 0 {
                unmatched[normalized] = count - 1
                return marker + " " + indentation + normalized + continuation
            }
            return indentation + normalized + continuation
        }.joined(separator: "\n")
    }

    static func lines(in command: String, excluding other: String) -> [String] {
        func normalizedLines(_ value: String) -> [String] {
            value.components(separatedBy: .newlines).map { line in
                var result = line.trimmingCharacters(in: .whitespaces)
                if result.hasSuffix(" \\") {
                    result.removeLast(2)
                }
                return result.trimmingCharacters(in: .whitespaces)
            }.filter { !$0.isEmpty }
        }
        var remaining = Dictionary(normalizedLines(other).map { ($0, 1) }, uniquingKeysWith: +)
        return normalizedLines(command).filter { line in
            guard let count = remaining[line], count > 0 else { return true }
            remaining[line] = count - 1
            return false
        }
    }
}
