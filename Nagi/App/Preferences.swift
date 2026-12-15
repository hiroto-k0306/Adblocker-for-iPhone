import Foundation

struct Preferences: Codable {
    var automatic = false
    var lastAttempt: Date?
    var lastSuccess: Date?
    var failures = 0
    var listIssues = [String:String]()
    var applyIssue: String?
    var updateIssue: String?

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        automatic = try c.decodeIfPresent(Bool.self, forKey: .automatic) ?? false
        lastAttempt = try c.decodeIfPresent(Date.self, forKey: .lastAttempt)
        lastSuccess = try c.decodeIfPresent(Date.self, forKey: .lastSuccess)
        failures = try c.decodeIfPresent(Int.self, forKey: .failures) ?? 0
        listIssues = try c.decodeIfPresent([String:String].self, forKey: .listIssues) ?? [:]
        applyIssue = try c.decodeIfPresent(String.self, forKey: .applyIssue)
        updateIssue = try c.decodeIfPresent(String.self, forKey: .updateIssue)
    }

    var nextCheck: Date {
        guard let lastAttempt else { return .distantPast }
        let interval: TimeInterval = failures > 0
            ? min(86_400, 3_600 * pow(2.0, Double(min(failures - 1, 4))))
            : 86_400
        guard lastAttempt <= Date().addingTimeInterval(interval) else { return .distantPast }
        return lastAttempt.addingTimeInterval(interval)
    }

    private static func file() throws -> URL {
        let folder = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                 appropriateFor: nil, create: true)
        return folder.appendingPathComponent("nagi-preferences-v2.json")
    }
    static func load() -> Preferences {
        (try? Codec.read(Preferences.self, at: file())) ?? Preferences()
    }
    func save() throws {
        try Codec.data(self).write(to: Self.file(), options: .atomic)
    }
}
