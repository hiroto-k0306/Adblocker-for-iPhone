import Foundation
#if canImport(CryptoKit)
import CryptoKit
#elseif os(Linux)
// Linux CLI tests use OpenSSL. iOS and macOS always use CryptoKit.
@_silgen_name("SHA256") private func linuxSHA(_ p: UnsafeRawPointer?, _ n: Int, _ out: UnsafeMutablePointer<UInt8>) -> UnsafeMutablePointer<UInt8>?
@_silgen_name("MD5") private func linuxMD5(_ p: UnsafeRawPointer?, _ n: Int, _ out: UnsafeMutablePointer<UInt8>) -> UnsafeMutablePointer<UInt8>?
#endif

enum Digest {
    static func sha256(_ data: Data) -> String {
        #if canImport(CryptoKit)
        let bytes = SHA256.hash(data: data)
        #else
        var bytes = [UInt8](repeating: 0, count: 32)
        data.withUnsafeBytes { p in _ = linuxSHA(p.baseAddress, p.count, &bytes) }
        #endif
        return bytes.map { String(format: "%02x", $0) }.joined()
    }

    // The ABP checksum is an integrity hint, never used to authenticate a provider.
    static func abp(_ data: Data) -> String {
        #if canImport(CryptoKit)
        let bytes = Insecure.MD5.hash(data: data)
        #else
        var bytes = [UInt8](repeating: 0, count: 16)
        data.withUnsafeBytes { p in _ = linuxMD5(p.baseAddress, p.count, &bytes) }
        #endif
        return Data(bytes).base64EncodedString().replacingOccurrences(of: "=", with: "")
    }
}

enum FilterKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case easylist, japanese, easyprivacy
    var id: String { rawValue }
    var file: String { rawValue + ".txt" }
    var title: String {
        switch self {
        case .easylist: "EasyList"
        case .japanese: "AdGuard Japanese filter"
        case .easyprivacy: "EasyPrivacy"
        }
    }
    var label: String { self == .japanese ? "AdGuard 日本語" : title }
    var url: URL {
        self == .japanese
          ? URL(string: "https://filters.adtidy.org/extension/chromium/filters/7.txt")!
          : URL(string: "https://easylist.to/easylist/" + file)!
    }
}

struct NagiError: LocalizedError {
    let reason: String
    init(_ reason: String) { self.reason = reason }
    var errorDescription: String? { reason }
}

enum Site {
    static func valid(_ host: String) -> Bool {
        guard (4...253).contains(host.utf8.count) else { return false }
        let parts = host.utf8.split(separator: 46, omittingEmptySubsequences: false)
        guard parts.count > 1, let last = parts.last, last.count >= 2,
              let first = last.first, first >= 97 && first <= 122 else { return false }
        return parts.allSatisfy { part in
            (1...63).contains(part.count) && part.first != 45 && part.last != 45 &&
              part.allSatisfy { ($0 >= 97 && $0 <= 122) || ($0 >= 48 && $0 <= 57) || $0 == 45 }
        }
    }

    static func input(_ raw: String) throws -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if s.hasSuffix(".") { s.removeLast() }
        let reserved = ["co.jp","or.jp","ac.jp","ne.jp","go.jp","gr.jp","ed.jp","lg.jp","co.uk",
                        "org.uk","ac.uk","com.au","net.au","co.nz","co.kr","com.cn","github.io","pages.dev"]
        guard valid(s), !reserved.contains(s) else {
            throw NagiError("サイトのホスト名だけを半角で入力してください。例　www.example.com")
        }
        return s
    }

    static func contains(_ parents: [String], _ host: String) -> Bool {
        parents.contains { host == $0 || host.hasSuffix("." + $0) }
    }
}

struct FilterOptions: Codable, Equatable, Sendable {
    var enabled: [FilterKind] = FilterKind.allCases
    var sites: [String] = []
    var twitchSkip = false
    var youtubeSkip = false

    mutating func addSite(_ input: String) throws {
        let host = try Site.input(input)
        if Site.contains(sites, host) { throw NagiError("すでに除外対象です。上位ドメインもご確認ください。") }
        sites.removeAll { $0.hasSuffix("." + host) }
        guard sites.count < 200 else { throw NagiError("除外サイトは200件まで登録できます。") }
        sites.append(host)
        sites.sort()
    }

    func allowsVideo(on host: String) -> Bool {
        guard !Site.contains(sites, host) else { return false }
        switch host {
        case "www.twitch.tv", "m.twitch.tv", "twitch.tv": return twitchSkip
        case "www.youtube.com", "m.youtube.com", "youtube.com": return youtubeSkip
        default: return false
        }
    }
}

struct FilterStamp: Codable, Equatable, Sendable {
    let version: String
    let digest: String
    let hosts: Int
    let selectors: Int
}

struct ReleaseInfo: Codable, Equatable, Sendable {
    static let schema = 2
    var format = schema
    var slot: UUID?
    var options: FilterOptions
    var sources: [String: FilterStamp]
    var rulesHash: String
    var network: Int
    var cosmetic: Int
    var selectors: Int
    var exceptions: Int
    var total: Int { network + cosmetic + exceptions }

    func check() throws {
        func digest(_ value: String) -> Bool {
            value.utf8.count == 64 && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
        }
        guard format == Self.schema, options.sites.count <= 200,
              Set(options.sites).count == options.sites.count, (0...3).contains(exceptions),
              (1...150000).contains(selectors), digest(rulesHash),
              sources.count == FilterKind.allCases.count,
              sources.values.allSatisfy({ digest($0.digest) && $0.version.utf8.count <= 54 && $0.hosts > 0 }),
              (1...30000).contains(network), (1...25000).contains(cosmetic),
              FilterKind.allCases.allSatisfy({ sources[$0.rawValue] != nil }),
              options.sites.allSatisfy({ (try? Site.input($0)) == $0 }),
              Set(options.enabled).count == options.enabled.count else {
            throw NagiError("フィルターの保存データを確認できません。")
        }
    }
}

enum Codec {
    static func data<T: Encodable>(_ value: T) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(value)
    }
    static func read<T: Decodable>(_ type: T.Type, at url: URL) throws -> T {
        try JSONDecoder().decode(type, from: Data(contentsOf: url))
    }
}
