import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

private var checks = 0
private func check(_ ok: Bool, _ context: String = #function, line: Int = #line) throws {
    guard ok else { throw NagiError("FAIL \(context) at line \(line)") }
    checks += 1
}
private func rejects<T>(_ body: () throws -> T, line: Int = #line) throws {
    do { _ = try body() } catch { checks += 1; return }
    throw NagiError("Expected rejection at line \(line)")
}

@main struct EngineTests {
    static func main() async throws {
        let fm = FileManager.default
        let root = URL(fileURLWithPath: fm.currentDirectoryPath)
        let temp = fm.temporaryDirectory.appendingPathComponent("nagi-test-" + UUID().uuidString)
        let resources = temp.appendingPathComponent("resources")
        try fm.createDirectory(at: resources, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: temp) }
        let paths = ["Rules/core.json","Rules/bundled.json","Extension/blockerList.json"] + FilterKind.allCases.map { "Filters/" + $0.file }
        for path in paths {
            let src = root.appendingPathComponent(path)
            try fm.copyItem(at: src, to: resources.appendingPathComponent(src.lastPathComponent))
        }
        let shared = temp.appendingPathComponent("group")
        let store = RuleStore(resources: resources, shared: shared)
        let engine = UpdateEngine(store)
        let initial = try await engine.recover()
        let base = initial.info
        try check(!initial.repaired && base.slot == nil)
        try check(try store.blockerURL() == resources.appendingPathComponent("blockerList.json"))
        var video = base.options
        video.youtubeSkip = true
        let fast = try await engine.prepare(.edit(video), current:base).candidate!
        try check(fast.product.info.rulesHash == base.rulesHash && fast.product.info.options.youtubeSkip)
        try check(try fast.product.data == Data(contentsOf:store.blockerURL()))
        let raw = try store.inputs(base)
        let catalog = try FilterCompiler.parse(raw)
        for kind in FilterKind.allCases {
            try check(catalog[kind]?.stamp == base.sources[kind.rawValue])
            try rejects { try ParsedSource.decode(Data("404".utf8), as: kind) }
            try rejects { try ParsedSource.decode(raw[kind]!.prefix(2048), as: kind) }
            try rejects { try ParsedSource.decode(raw[kind]!, as: kind == .easylist ? .easyprivacy : .easylist) }
            try rejects { try ParsedSource.decode(raw[kind]!, as: kind, previous: FilterStamp(version:"99999999999999",digest:"",hosts:0,selectors:0)) }
            try rejects { try ParsedSource.decode(raw[kind]!, as: kind, previous: FilterStamp(version:catalog[kind]!.stamp.version,digest:"",hosts:0,selectors:0)) }
        }
        try rejects { try ParsedSource.decode(raw[.japanese]! + Data("! damage\r\n".utf8), as: .japanese) }
        try rejects { try ParsedSource.decode(Data(repeating: 32, count: 5_000_001), as: .easylist) }
        try rejects { try ParsedSource.decode(Data([0xff,0xff]), as: .easylist) }
        try check(ParsedSource.older("2.0.79.9", than: "2.0.79.10"))
        try check(!ParsedSource.older("2.0.80", than: "2.0.79.100"))
        for value in ["html","body","div[","html,body","*","*.ad","a[href]{}","iframe[src*=\"ad.example/\"]","[bad=\"]","x:has(p)",".x, .y",".foo\n.bar","[href^=\"javascript:alert()\"]"] {
            try check(!ParsedSource.selectorOK(value, scoped:true), value)
        }
        try check(ParsedSource.selectorOK(".ad-banner",scoped:false))
        try check(!ParsedSource.selectorOK(".user",scoped:false))
        var options = FilterOptions()
        for bad in ["https://host.net","foo.bar:81","localhost","co.jp","foo.com/blah","-ads.com","ads-.org","example.net-","a..jp","127.0.0.1","*.com","例.jp"," \n"] {
            try rejects { try options.addSite(bad) }
        }
        try options.addSite(" WWW.Example.ORG. ")
        try options.addSite("example.org")
        try rejects { try options.addSite("child.example.org") }
        try check(options.sites == ["example.org"])
        try check(Site.contains(options.sites,"a.example.org") && !Site.contains(options.sites, "evil-example.org"))
        options.twitchSkip = true
        try check(options.allowsVideo(on:"www.twitch.tv") && !options.allowsVideo(on:"www.twitch.tv.evil.org"))
        try check(!options.allowsVideo(on:"m.youtube.com"))
        try options.addSite("twitch.tv")
        try check(!options.allowsVideo(on:"www.twitch.tv"))
        options.youtubeSkip = true
        options.enabled = []
        let minimal = try await engine.prepare(.edit(options), current:base).candidate!
        try check(minimal.product.info.network == 486 && minimal.product.info.cosmetic == 63)
        let items = try JSONSerialization.jsonObject(with:minimal.product.data) as! [[String:Any]]
        let final = items.last!
        try check((final["action"] as? [String:String])?["type"] == "ignore-previous-rules")
        try check((final["trigger"] as? [String:Any])?["if-domain"] as? [String] == ["*example.org","*example.org.","*twitch.tv","*twitch.tv."])
        // A pending publication rolls back after process death. Native video must
        // stay off until the same settings have been committed.
        let staged = try await engine.publish(minimal, replacing:base)
        try check(try store.current() == staged)
        try check(!store.videoAllowed(host:"www.youtube.com"))
        try rejects { try store.publish(minimal, replacing:base) }
        let restarted = try await engine.recover()
        try check(restarted.repaired && restarted.info == base && !store.has(.pending))
        let stagedAgain = try await engine.publish(minimal, replacing:base)
        try await engine.rollback()
        try check(try store.current() == base && !fm.fileExists(atPath:store.directory(stagedAgain).path))
        let v1 = try await engine.publish(minimal, replacing:base)
        try await engine.commit()
        try check(try store.current() == v1 && store.videoAllowed(host:"m.youtube.com"))
        try check(!store.videoAllowed(host:"m.twitch.tv"))
        try rejects { try store.publish(minimal, replacing:base) }
        try check(try store.inputs(v1) == raw)
        var broken = minimal
        broken = Candidate(product: BuildProduct(info:broken.product.info, data:Data("[]".utf8)), inputs:raw)
        try rejects { try store.publish(broken, replacing:v1) }
        try check(try store.current() == v1 && !store.has(.pending))

        // Only a valid, newer EasyList is promoted. Disabled providers aren't
        // contacted. EasyPrivacy is simulated offline.
        var selected = options
        selected.enabled = [.easylist,.easyprivacy]
        let normal = try await engine.prepare(.edit(selected), current:v1).candidate!
        let v2 = try await engine.publish(normal, replacing:v1)
        try await engine.commit()
        let old = base.sources["easylist"]!.version
        let newer = String(Int64(old)! + 1)
        let sample = String(decoding:raw[.easylist]!,as:UTF8.self).replacingOccurrences(of:"! Version: "+old, with:"! Version: "+newer)
        let fresh = Data((sample + "\n||ads.nagi-pass.test^\n||ads.nagi-skipped.test^$image,domain=site.test\n||ads.except.test^\n@@||ads.except.test^$domain=other.test\n||ads.badfilter.test^\n||ads.badfilter.test^$badfilter\na.multi.test,b.multi.test##.multi-ad\n##.generic-unhide-ad\nscoped.unhide.test#@#.generic-unhide-ad\nother.unhide.test##.generic-unhide-ad\n@@||genonly.test^$generichide\ngenonly.test##.genonly-site-ad\n").utf8)
        let partial = try await engine.prepare(.download,current:v2) { kind in
            if kind == .easylist { return fresh }
            if kind == .japanese { fatalError("Disabled provider was fetched") }
            throw NagiError("offline")
        }
        try check(partial.problems == ["easyprivacy":"offline"])
        let updated = partial.candidate!
        try check(updated.product.info.sources["easylist"]?.version == newer)
        try check(updated.inputs[.easyprivacy] == raw[.easyprivacy])
        try check(updated.source.contains("nagi-pass") && !updated.source.contains("nagi-skipped"))
        try check(!updated.source.contains(#"ads\\.except\\.test"#) && !updated.source.contains(#"ads\\.badfilter\\.test"#))
        let updatedRows = try JSONSerialization.jsonObject(with: updated.product.data) as! [[String: Any]]
        let firstExempt = updatedRows.firstIndex { ($0["action"] as? [String: String])?["type"] == "ignore-previous-rules" }!
        let siteMultiA = updatedRows.firstIndex {
            ($0["action"] as? [String: String])?["selector"]?.contains(".multi-ad") == true &&
            (($0["trigger"] as? [String: Any])?["if-domain"] as? [String])?.contains("*a.multi.test") == true
        }
        let siteMultiB = updatedRows.firstIndex {
            ($0["action"] as? [String: String])?["selector"]?.contains(".multi-ad") == true &&
            (($0["trigger"] as? [String: Any])?["if-domain"] as? [String])?.contains("*b.multi.test") == true
        }
        let siteGenOnly = updatedRows.firstIndex {
            ($0["action"] as? [String: String])?["selector"]?.contains(".genonly-site-ad") == true &&
            (($0["trigger"] as? [String: Any])?["if-domain"] as? [String])?.contains("*genonly.test") == true
        }
        let genericUnhideRow = updatedRows.first {
            ($0["action"] as? [String: String])?["selector"]?.contains(".generic-unhide-ad") == true &&
            ($0["trigger"] as? [String: Any])?["if-domain"] == nil
        }
        let otherUnhideSiteRow = updatedRows.first {
            ($0["action"] as? [String: String])?["selector"]?.contains(".generic-unhide-ad") == true &&
            (($0["trigger"] as? [String: Any])?["if-domain"] as? [String])?.contains("*other.unhide.test") == true
        }
        try check(siteMultiA != nil && siteMultiB != nil)
        try check(siteGenOnly != nil && siteGenOnly! > firstExempt)
        try check((genericUnhideRow?["trigger"] as? [String: Any])?["unless-domain"] as? [String] == ["*scoped.unhide.test", "*scoped.unhide.test."])
        try check(otherUnhideSiteRow != nil)
        let v3 = try await engine.publish(updated, replacing:v2)
        try await engine.commit()
        try check(try !fm.fileExists(atPath:store.directory(v1).path) && fm.fileExists(atPath:store.directory(v2).path))
        let repeated = try await engine.prepare(.download,current:v3) { updated.inputs[$0]! }
        let v3Inputs = try store.inputs(v3)
        let eqInfo = v3.options.enabled.map { k in
            "\(k.rawValue):eq=\(updated.inputs[k] == v3Inputs[k]),u=\(updated.inputs[k]?.count ?? -1),s=\(v3Inputs[k]?.count ?? -1)"
        }.joined(separator: ";")
        try check(repeated.candidate == nil && repeated.problems.isEmpty,
                  "cand=\(repeated.candidate != nil) problems=\(repeated.problems) \(eqInfo)")
        let stale = try await engine.prepare(.download,current:v3) { raw[$0]! }
        try check(stale.candidate == nil && stale.problems.count == 1)
        try Data().write(to:store.directory(v3).appendingPathComponent("japanese.txt"))
        try rejects { try store.inputs(v3) }
        let reset = try await engine.prepare(.restore,current:v3).candidate!
        try check(reset.product.info.options == selected && reset.inputs == raw)
        try Data("damaged".utf8).write(to:store.directory(v3).appendingPathComponent("blockerList.json"))
        try check(try store.blockerURL() == store.verifiedURL(v2))
        let repair = try await engine.recover()
        try check(repair.repaired && repair.info == v2)
        try Data("bad".utf8).write(to:store.file(.active))
        try check(!store.videoAllowed(host:"m.youtube.com"))
        try Data("bad".utf8).write(to:store.file(.previous))
        let fallback = try await engine.recover()
        try check(fallback.repaired && fallback.info == base)
        let isolated = RuleStore(resources:resources,shared:nil)
        try check(try isolated.current() == base && !isolated.editable)
        try rejects { try isolated.publish(minimal, replacing:base) }
        let endpoint = FilterKind.easylist.url
        func response(_ url: URL, _ status:Int = 200, _ size:Int = 3000, _ mime:String = "text/plain") -> HTTPURLResponse {
            HTTPURLResponse(url:url,statusCode:status,httpVersion:"HTTP/1.1",headerFields:["Content-Type":mime,"Content-Length":String(size)])!
        }
        try check(try ListDownload.expectedSize(response(endpoint),for:.easylist) == 3000)
        for res in [response(endpoint,206),response(endpoint,302),response(endpoint,200,5_000_001),response(endpoint,200,0),response(endpoint,200,3000,"text/html"),response(FilterKind.japanese.url)] {
            try rejects { try ListDownload.expectedSize(res,for:.easylist) }
        }
        let config = ListDownload.config()
        try check(config.httpCookieStorage == nil && !config.httpShouldSetCookies && config.urlCache == nil && config.urlCredentialStorage == nil)
        print("PASS: \(checks) Swift checks (no remote access)")
    }
}
