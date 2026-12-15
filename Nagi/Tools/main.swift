import Foundation

func run() throws {
    let check = CommandLine.arguments.contains("--check")
    let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    let inputs = try Dictionary(uniqueKeysWithValues: FilterKind.allCases.map {
        ($0, try Data(contentsOf: root.appendingPathComponent("Filters/" + $0.file)))
    })
    let lines = try String(contentsOf: root.appendingPathComponent("Rules/allow-sites.txt"), encoding: .utf8)
    var options = FilterOptions()
    for line in lines.components(separatedBy: .newlines) {
        let host = line.trimmingCharacters(in: .whitespaces)
        if !host.isEmpty && !host.hasPrefix("# ") { try options.addSite(host) }
    }
    let product = try FilterCompiler.build(core: Data(contentsOf: root.appendingPathComponent("Rules/core.json")),
                                           catalog: FilterCompiler.parse(inputs), options: options)
    var info = product.info
    if check { info.rulesHash = Digest.sha256(try Data(contentsOf: root.appendingPathComponent("Extension/blockerList.json"))) }
    let entries = [("Extension/blockerList.json", product.data), ("Rules/bundled.json",try Codec.data(info))]
    for (path, data) in entries {
        let url = root.appendingPathComponent(path)
        if check {
            let file = try Data(contentsOf: url)
            let same = try (JSONSerialization.jsonObject(with: file) as? NSObject)?.isEqual(JSONSerialization.jsonObject(with: data))
            guard same == true else { throw NagiError("Generated rules differ from " + path) }
        } else {
            try data.write(to: url, options: .atomic)
        }
    }
    print("Compiled",info.network,"network rules,",info.cosmetic,"cosmetic rules,",info.selectors,"selectors,",info.total,"total,",product.data.count,"bytes")
}
do { try run() } catch { FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8)); exit(1) }
