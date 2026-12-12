import Foundation

struct MitmwebCommand: Equatable {
    let executable: String
    private let optionCounts: [[String]: Int]

    init(executable: String, arguments: [String]) {
        self.executable = executable
        var counts: [[String]: Int] = [:]
        var index = 0
        while index < arguments.count {
            let option = arguments[index]
            var group = [option]
            if option != "--no-web-open-browser", index + 1 < arguments.count {
                index += 1
                group.append(arguments[index])
            }
            counts[group, default: 0] += 1
            index += 1
        }
        optionCounts = counts
    }
}
