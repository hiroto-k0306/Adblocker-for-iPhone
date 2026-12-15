import Foundation

/// Extensions only read immutable releases. The host changes the pointer atomically.
/// This checksum detects damaged local files. It isn't a signature.
private struct Pointer: Codable {
    let payload: Data
    let digest: String
    init(_ info: ReleaseInfo) throws {
        payload = try Codec.data(info)
        digest = Digest.sha256(payload)
    }
    func open() throws -> ReleaseInfo {
        guard Digest.sha256(payload) == digest else { throw NagiError("設定の整合性を確認できません。") }
        let info = try JSONDecoder().decode(ReleaseInfo.self, from: payload)
        try info.check()
        return info
    }
}

enum Marker: String { case active, previous, pending }

struct RuleStore: Sendable {
    let resources: URL
    let shared: URL?
    var editable: Bool { shared != nil }
    static var local: Bool {
        #if NAGI_LOCAL
        return true
        #else
        return false
        #endif
    }

    static func live() -> RuleStore {
        let bundle = Bundle.main
        var folder: URL?
        #if os(iOS) && !NAGI_LOCAL
        if let id = bundle.object(forInfoDictionaryKey: "NagiGroupID") as? String, id.hasPrefix("group."),
           let group = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: id) {
            folder = group.appendingPathComponent("Nagi-v2", isDirectory: true)
        }
        #endif
        return RuleStore(resources: bundle.resourceURL ?? bundle.bundleURL, shared: folder)
    }

    func directory(_ info: ReleaseInfo) throws -> URL {
        guard let id = info.slot else { return resources }
        guard let shared else { throw NagiError("共有フォルダを開けません。") }
        return shared.appendingPathComponent(id.uuidString, isDirectory: true)
    }

    func bundled() throws -> ReleaseInfo {
        let info = try Codec.read(ReleaseInfo.self, at: resources.appendingPathComponent("bundled.json"))
        guard info.slot == nil else { throw NagiError("内蔵版の識別子が不正です。") }
        try info.check()
        return info
    }

    func file(_ marker: Marker) throws -> URL {
        guard let shared else { throw NagiError("App Groups を確認してください。") }
        return shared.appendingPathComponent(marker.rawValue + ".json")
    }

    func has(_ marker: Marker) -> Bool {
        guard let url = try? file(marker) else { return false }
        return FileManager.default.fileExists(atPath: url.path)
    }

    func read(_ marker: Marker) throws -> ReleaseInfo {
        let info = try Codec.read(Pointer.self, at: file(marker)).open()
        // A pointer to the built-in release always follows an app upgrade.
        return try info.slot == nil ? bundled() : info
    }

    func write(_ marker: Marker, _ info: ReleaseInfo) throws {
        try info.check()
        try Codec.data(Pointer(info)).write(to: file(marker), options: .atomic)
    }

    func verifiedURL(_ info: ReleaseInfo) throws -> URL {
        let url = try directory(info).appendingPathComponent("blockerList.json")
        let bytes = try Data(contentsOf: url, options: .mappedIfSafe)
        guard !bytes.isEmpty, bytes.count < 12_000_000, Digest.sha256(bytes) == info.rulesHash else {
            throw NagiError("保存済みのルールに破損があります。")
        }
        return url
    }

    func valid(_ marker: Marker) -> ReleaseInfo? {
        guard let info = try? read(marker), (try? verifiedURL(info)) != nil else { return nil }
        return info
    }

    func current() throws -> ReleaseInfo {
        if let info = valid(.active) ?? valid(.previous) { return info }
        let info = try bundled()
        _ = try verifiedURL(info)
        return info
    }

    func blockerURL() throws -> URL {
        for marker in [Marker.active, .previous] {
            if let info = try? read(marker), let url = try? verifiedURL(info) { return url }
        }
        return try verifiedURL(bundled())
    }

    func videoAllowed(host: String) -> Bool {
        if Self.local {
            // Local has no shared switch. Safari per-site permission is the opt-in.
            guard var options = try? bundled().options else { return false }
            options.twitchSkip = true
            options.youtubeSkip = true
            return options.allowsVideo(on: host)
        }
        // No automatic video interaction when settings are absent or being replaced.
        guard editable, !has(.pending), let info = try? read(.active) else { return false }
        return info.options.allowsVideo(on: host)
    }
}
