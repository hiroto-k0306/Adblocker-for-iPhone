import Foundation

struct BuildProduct: Sendable {
    var info: ReleaseInfo
    let data: Data
}

enum FilterCompiler {
    typealias Sources = [FilterKind: Data]
    typealias Catalog = [FilterKind: ParsedSource]

    static func parse(_ input: Sources) throws -> Catalog {
        var output = Catalog()
        for kind in FilterKind.allCases {
            guard let data = input[kind] else { throw NagiError(kind.label + " が見つかりません。") }
            output[kind] = try ParsedSource.decode(data, as: kind)
        }
        return output
    }

    static func build(core: Data, catalog: Catalog, options: FilterOptions) throws -> BuildProduct {
        typealias Object = [String: Any]
        guard let base = try JSONSerialization.jsonObject(with: core) as? [Object], !base.isEmpty else {
            throw NagiError("内蔵ルールを読み込めません。")
        }
        // Avoid importing a duplicate rule (or a child of a base domain).
        let basePrefix = #"^https?://([a-z0-9_-]+\.)*"#
        let baseSuffix = #"\.?[:/]"#
        var coreDomains = Set<String>(), coreSelectors = Set<String>()
        for item in base {
            if let trigger = item["trigger"] as? Object, trigger["if-domain"] == nil,
               let css = (item["action"] as? Object)?["selector"] as? String {
                coreSelectors.insert(css)
            }
            guard let condition = item["trigger"] as? Object, condition["if-domain"] == nil,
                  let pattern = condition["url-filter"] as? String,
                  pattern.hasPrefix(basePrefix), pattern.hasSuffix(baseSuffix) else { continue }
            let host = String(pattern.dropFirst(basePrefix.count).dropLast(baseSuffix.count)).replacingOccurrences(of: #"\."#, with: ".")
            if Site.valid(host) { coreDomains.insert(host) }
        }
        func domains(_ names: [String]) -> [String] {
            names.flatMap { ["*" + $0, "*" + $0 + "."] }
        }
        var active = Set<String>(), except = Set<String>(), unhideGlobal = Set<String>()
        var unhideSite = [String: Set<String>]()
        var noGeneric: Set<String> = ["youtube.com", "twitch.tv"]
        var noCosmetic: Set<String> = ["youtube.com", "twitch.tv"]
        var selectors = [String: Set<String>]()
        var stamps = [String: FilterStamp]()
        for kind in FilterKind.allCases {
            guard let parsed = catalog[kind] else { throw NagiError("フィルターが不足しています。") }
            stamps[kind.rawValue] = parsed.stamp
            guard options.enabled.contains(kind) else { continue }
            active.formUnion(parsed.hosts)
            except.formUnion(parsed.exceptions)
            unhideGlobal.formUnion(parsed.unhideGlobal)
            for (sel, hosts) in parsed.unhideSite {
                unhideSite[sel, default: []].formUnion(hosts)
            }
            noGeneric.formUnion(parsed.noGeneric)
            noCosmetic.formUnion(parsed.noCosmetic)
            for (site, rules) in parsed.cosmetic {
                selectors[site, default: []].formUnion(rules)
            }
        }
        func ancestors(_ host: String) -> [String] {
            var s = host[...], result = [String]()
            while let dot = s.firstIndex(of: ".") {
                result.append(String(s))
                s = s[s.index(after: dot)...]
            }
            return result
        }
        let protectedParents = Set(except.flatMap(ancestors))
        active = active.filter { host in
            !protectedParents.contains(host) && !ancestors(host).contains { except.contains($0) || coreDomains.contains($0) }
        }
        let hosts = active.filter { !ancestors($0).dropFirst().contains(where: active.contains) }.sorted()
        guard hosts.count <= 13700 else { throw NagiError("通信ルールの上限を超えました。") }

        var rows = [Object]()
        rows.reserveCapacity(2 * hosts.count + 12000)
        var cssCount = 0, network = 0, selectorCount = 0, exceptions = 0
        func append(_ action: String, _ trigger: Object, selector: String? = nil) {
            var command = ["type": action]
            if let selector { command["selector"] = selector }
            rows.append(["action": command, "trigger": trigger])
        }
        func exempt(_ sites: [String]) {
            guard !sites.isEmpty else { return }
            append("ignore-previous-rules", ["url-filter":".*", "if-domain":domains(sites)])
            exceptions += 1
        }
        func addCSS(_ trigger: Object, _ list: [String]) {
            for start in stride(from: 0, to: list.count, by: 24) {
                let group = Array(list[start..<min(start + 24, list.count)])
                append("css-display-none", trigger, selector: group.joined(separator: ","))
                cssCount += 1
                selectorCount += group.count
            }
        }

        // Phase 1: Generic CSS, followed by generichide exemption so site-specific
        // cosmetic rules emitted in Phase 2 are preserved.
        var genericPlain = [String]()
        var genericUnless = [[String]: [String]]()
        for sel in selectors["", default: []].subtracting(unhideGlobal).subtracting(coreSelectors).sorted() {
            if let skip = unhideSite[sel], !skip.isEmpty {
                let minimalSkip = skip.filter { !ancestors($0).dropFirst().contains(where: skip.contains) }.sorted()
                genericUnless[minimalSkip, default: []].append(sel)
            } else {
                genericPlain.append(sel)
            }
        }
        if !genericPlain.isEmpty { addCSS(["url-filter":".*"], genericPlain) }
        for skip in genericUnless.keys.sorted(by: { $0.lexicographicallyPrecedes($1) }) {
            addCSS(["url-filter":".*", "unless-domain":domains(skip)], genericUnless[skip, default: []].sorted())
        }
        if cssCount > 0, !noGeneric.isEmpty { exempt(noGeneric.sorted()) }

        // Phase 2: Site-specific CSS, followed by elemhide exemption and user exceptions.
        var siteCSSAdded = false
        for host in selectors.keys.filter({ !$0.isEmpty }).sorted() {
            if ancestors(host).contains(where: noCosmetic.contains) { continue }
            let hostAncestors = Set(ancestors(host))
            let list = selectors[host, default: []].subtracting(unhideGlobal).subtracting(coreSelectors)
                .filter { unhideSite[$0]?.isDisjoint(with: hostAncestors) ?? true }.sorted()
            guard !list.isEmpty else { continue }
            addCSS(["url-filter":".*", "if-domain":domains([host])], list)
            siteCSSAdded = true
        }
        if siteCSSAdded, !noCosmetic.isEmpty { exempt(noCosmetic.sorted()) }

        let resources = ["image","style-sheet","script","font","raw","svg-document","media","ping"]
        for host in hosts {
            let pattern = #"^https?://([a-z0-9_-]+\.)*"# + host.replacingOccurrences(of: ".", with: #"\."#) + #"\.?[:/]"#
            var trigger: Object = ["url-filter":pattern, "url-filter-is-case-sensitive":true,
                                   "load-type":["third-party"], "resource-type": resources]
            append("block", trigger)
            trigger["resource-type"] = ["document"]
            trigger["load-context"] = ["child-frame"]
            append("block", trigger)
            network += 2
        }
        for row in base {
            guard let action = (row["action"] as? Object)?["type"] as? String else {
                throw NagiError("内蔵ルールの形式が異なります。")
            }
            if action == "block" { network += 1 }
            else if action == "css-display-none" { selectorCount += 1; cssCount += 1 }
            else { throw NagiError("未対応の内蔵ルールです。") }
            rows.append(row)
        }
        exempt(options.sites)
        let data = try JSONSerialization.data(withJSONObject: rows, options: [.sortedKeys,.withoutEscapingSlashes])
        guard data.count < 12_000_000 else { throw NagiError("変換結果が大きすぎます。") }
        let info = ReleaseInfo(options: options, sources: stamps, rulesHash: Digest.sha256(data),
                               network: network, cosmetic: cssCount, selectors: selectorCount,
                               exceptions: exceptions)
        try info.check()
        guard rows.count == info.total else { throw NagiError("ルール件数が一致しません。") }
        return BuildProduct(info: info, data: data)
    }
}
