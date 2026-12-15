import Foundation

struct ParsedSource: Sendable {
    static let maxBytes = 5_000_000
    let kind: FilterKind
    var stamp: FilterStamp
    var hosts = Set<String>()
    var exceptions = Set<String>()
    var cosmetic = [String: Set<String>]()
    var unhideGlobal = Set<String>()
    var unhideSite = [String: Set<String>]()
    var noGeneric = Set<String>()
    var noCosmetic = Set<String>()

    private static let versionRE = try! NSRegularExpression(pattern: #"^[0-9]{1,14}(?:\.[0-9]{1,9}){0,4}$"#)
    private static let checksumRE = try! NSRegularExpression(pattern: #"\n+"#)
    // A single simple selector, no escapes, selector lists or declarations.
    // Attribute semicolons are allowed only inside quotes on site-specific rules.
    private static let selectorRE = try! NSRegularExpression(pattern:
        #"^(?:div|aside|ins|iframe|span|a|section|li|table|td|fieldset)?(?:[.#][a-zA-Z_][a-zA-Z0-9_-]*|\[[a-zA-Z_][a-zA-Z0-9_-]*(?:[~|^$*]?=(?:"[^"\\\[\]{}()<>@]{1,140}"|'[^'\\\[\]{}()<>@]{1,140}'|(?:--|-?[A-Za-z_])[A-Za-z0-9_-]*)(?: [iI])?)?\]){1,5}$"#)
    private static let genericRE = try! NSRegularExpression(pattern:
        #"(?:^|[.#_\-\[=])(?:ad(?:s|vert(?:ising|isement)?|slot|banner|block|unit|box|wrap|space|container|widget|wrapper|server|frame|vertorial)?(?:$|[0-9_\-\.\[])|ad[s]?bygoogle|taboola|outbrain|yads|div-gpt-ad|google_ads|adsense|sponsor-ad)"#, options: [.caseInsensitive])

    static func selectorOK(_ value: String, scoped: Bool) -> Bool {
        guard (2...220).contains(value.utf8.count), value.utf8.allSatisfy({ (32...126).contains($0) }),
              !value.contains(","), !value.lowercased().contains("iframe[src*=") else { return false }
        let range = NSRange(location: 0, length: value.utf8.count)
        guard selectorRE.firstMatch(in: value, range: range) != nil else { return false }
        if scoped { return true }
        let lower = value.lowercased()
        if lower.contains("style") || lower.contains("adblock") || lower.contains("src*=") ||
           lower.contains("href") || lower.contains("consent") || lower.contains("skip") ||
           lower.contains(";") || [".ad", ".ads", "#ad", "#ads"].contains(lower) { return false }
        return genericRE.firstMatch(in: value, range: range) != nil
    }

    static func older(_ a: String, than b: String) -> Bool {
        let lhs = a.split(separator: ".").map { Int64($0) ?? 0 }
        let rhs = b.split(separator: ".").map { Int64($0) ?? 0 }
        for i in 0..<max(lhs.count, rhs.count) {
            let x = i < lhs.count ? lhs[i] : 0
            let y = i < rhs.count ? rhs[i] : 0
            if x != y { return x < y }
        }
        return false
    }

    static func decode(_ data: Data, as kind: FilterKind, previous: FilterStamp? = nil) throws -> ParsedSource {
        func error(_ reason: String) -> NagiError { NagiError(kind.label + "　" + reason) }
        guard data.count <= maxBytes, let raw = String(data: data, encoding: .utf8),
              !raw.contains("\u{0}"), !raw.contains("\u{FFFD}") else { throw error("形式または容量が不正です。") }
        let text = raw.replacingOccurrences(of: "\r", with: "")
        let header = text.prefix(2048).split(separator: "\n")
        func field(_ key: String) -> String? {
            let marker = "! " + key + ":"
            return header.first { $0.hasPrefix(marker) }?.dropFirst(marker.count).trimmingCharacters(in: .whitespaces)
        }
        guard field("Title") == kind.title, let version = field("Version"),
              versionRE.firstMatch(in: version, range: NSRange(version.startIndex..., in: version)) != nil else {
            throw error("配布名かバージョンが一致しません。")
        }
        if let old = previous, older(version, than: old.version) { throw error("受信した版が古すぎます。") }
        if let expected = field("Checksum"), let check = header.first(where: { $0.hasPrefix("! Checksum:") }),
           let range = text.range(of: String(check) + "\n") {
            let unsigned = text.replacingCharacters(in: range, with: "")
            let normalized = checksumRE.stringByReplacingMatches(in: unsigned, range: NSRange(unsigned.startIndex..., in: unsigned), withTemplate: "\n")
            guard Digest.abp(Data(normalized.utf8)) == expected.trimmingCharacters(in: CharacterSet(charactersIn: "=")) else {
                throw error("チェックサムが一致しません。")
            }
        } else if kind == .japanese || !text.hasSuffix("\n") {
            throw error("ファイル末尾かチェックサムが不完全です。")
        }
        let hash = Digest.sha256(data)
        if let old = previous, version == old.version, hash != old.digest {
            throw error("同じ版の内容が異なります。")
        }
        var output = ParsedSource(kind: kind, stamp: FilterStamp(version: version, digest: hash, hosts: 0, selectors: 0))
        var count = 0, allowCount = 0, unhideCount = 0
        for part in text.split(separator: "\n") {
            count += 1
            guard count <= 190_000 else { throw error("行数が多すぎます。") }
            if part.first == "!" || part.first == "[" || part.utf8.count > 2048 { continue }
            let line = String(part)
            if line.hasPrefix("@@") {
                allowCount += 1
                output.except(String(line.dropFirst(2)))
            } else if let m = line.range(of: "#@#") {
                let site = String(line[..<m.lowerBound])
                let selector = String(line[m.upperBound...])
                if !selector.isEmpty {
                    unhideCount += 1
                    if site.isEmpty {
                        output.unhideGlobal.insert(selector)
                    } else {
                        let parts = site.split(separator: ",", omittingEmptySubsequences: false)
                            .map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
                        if parts.contains(where: { $0.hasPrefix("~") || !Site.valid($0) }) {
                            output.unhideGlobal.insert(selector)
                        } else {
                            output.unhideSite[selector, default: []].formUnion(parts)
                        }
                    }
                }
            } else if let m = line.range(of: "##") {
                let site = String(line[..<m.lowerBound])
                let selector = String(line[m.upperBound...])
                if site.isEmpty {
                    if selectorOK(selector, scoped: false) {
                        output.cosmetic["", default: []].insert(selector)
                    }
                } else {
                    let parts = site.split(separator: ",", omittingEmptySubsequences: false)
                        .map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
                    if parts.contains(where: { $0.hasPrefix("~") }) { continue }
                    let validHosts = parts.filter(Site.valid)
                    if !validHosts.isEmpty && selectorOK(selector, scoped: true) {
                        for host in validHosts {
                            output.cosmetic[host, default: []].insert(selector)
                        }
                    }
                }
            } else if line.hasPrefix("||") {
                output.admit(line)
            }
        }
        let selectors = output.cosmetic.values.reduce(0) { $0 + $1.count }
        let (minLines, minAllow, minUnhide, minHosts, minCSS): (Int, Int, Int, Int, Int)
        switch kind {
        case .easylist: (minLines,minAllow,minUnhide,minHosts,minCSS) = (58000, 380, 100, 900, 900)
        case .japanese: (minLines,minAllow,minUnhide,minHosts,minCSS) = (9000, 160, 45, 155, 800)
        case .easyprivacy: (minLines,minAllow,minUnhide,minHosts,minCSS) = (37000, 500, 0, 1800, 0)
        }
        guard count >= minLines, allowCount >= minAllow, unhideCount >= minUnhide,
              output.hosts.count >= minHosts, selectors >= minCSS, selectors <= 45000,
              output.hosts.count <= 11000, output.noGeneric.count < 900, output.noCosmetic.count < 900 else {
            throw error("ルール数・例外数が許容範囲外です。")
        }
        output.stamp = FilterStamp(version: version, digest: hash, hosts: output.hosts.count, selectors: selectors)
        return output
    }

    private mutating func except(_ text: String) {
        guard text.hasPrefix("||") else { return }
        let host = String(text.dropFirst(2).prefix { $0 != "^" && $0 != "/" && $0 != "$" }).lowercased()
        guard Site.valid(host) else { return }
        let isGen = text.contains("generichide")
        let isElem = text.contains("elemhide")
        if isGen { noGeneric.insert(host) }
        if isElem { noCosmetic.insert(host) }
        if !isGen && !isElem { exceptions.insert(host) }
    }

    private mutating func admit(_ line: String) {
        guard let delimiter = line.firstIndex(of: "^") else { return }
        let host = String(line[..<delimiter].dropFirst(2)).lowercased()
        let modifier = line[line.index(after: delimiter)...].lowercased()
        guard Site.valid(host) else { return }
        if modifier.hasPrefix("$"), modifier.dropFirst().split(separator: ",").contains("badfilter") {
            exceptions.insert(host)
            return
        }
        // Do not widen URL paths, domain restrictions, redirects, or type modifiers.
        guard modifier.isEmpty || modifier == "$third-party" else { return }
        // Bound the native WebKit compilation footprint. Give priority to Japanese
        // destinations, declared third parties and explicit ad/measurement labels.
        let label = String(host.prefix { $0 != "." })
        guard kind == .japanese || modifier == "$third-party" || host.hasSuffix(".jp") ||
              Self.labels.contains(label) else { return }
        hosts.insert(host)
    }

    private static let labels: Set<String> = [
        "ads", "ad", "adserver", "adservice", "adserv", "adx", "adtrack", "adtech", "adsystem",
        "pixel", "beacon", "analytics", "track", "tracker", "tracking", "telemetry", "adnetwork"
    ]
}
