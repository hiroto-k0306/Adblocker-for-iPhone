import Foundation

enum Change: Sendable {
    case edit(FilterOptions)
    case download
    case restore
}

struct Preparation: Sendable {
    let candidate: Candidate?
    let problems: [String: String]
}

private struct FetchOutcome: Sendable {
    let kind: FilterKind
    let result: Result<Data, Error>
}

/// CPU-heavy conversion and file I/O stay outside the main actor. A failure from
/// one provider leaves the installed file for that provider in the new release.
actor UpdateEngine {
    let store: RuleStore
    init(_ store: RuleStore) { self.store = store }

    func recover() throws -> (info: ReleaseInfo, repaired: Bool) { try store.recover() }
    func publish(_ candidate: Candidate, replacing info: ReleaseInfo) throws -> ReleaseInfo {
        try store.publish(candidate, replacing: info)
    }
    func commit() throws { try store.commit() }
    func rollback() throws { try store.rollback() }

    private static func fetchOne(_ kind: FilterKind, using fetch: @Sendable (FilterKind) async throws -> Data) async -> FetchOutcome {
        let result: Result<Data, Error>
        do {
            result = .success(try await fetch(kind))
        } catch {
            result = .failure(error)
        }
        return FetchOutcome(kind: kind, result: result)
    }

    func prepare(_ change: Change, current: ReleaseInfo,
                 fetch: @escaping @Sendable (FilterKind) async throws -> Data = { try await ListDownload.fetch($0) })
    async throws -> Preparation {
        guard store.editable else { throw NagiError("この構成では同梱ルールのみ利用できます。") }
        var options = current.options
        var source = current
        var problems = [String:String]()
        if case .restore = change { source = try store.bundled() }
        if case .edit(let edited) = change {
            options = edited
            if edited == current.options { return Preparation(candidate: nil, problems: [:]) }
        }
        var inputs = try store.inputs(source)
        // Changing only a video switch does not require filtering, compiling or
        // reloading Safari. Keep the exact installed bytes and release metadata.
        if case .edit = change, current.options.enabled == options.enabled,
           current.options.sites == options.sites {
            var copy = current
            copy.slot = nil
            copy.options = options
            let data = try Data(contentsOf: store.verifiedURL(current), options: .mappedIfSafe)
            let same = BuildProduct(info: copy, data: data)
            return Preparation(candidate: Candidate(product: same, inputs: inputs), problems: [:])
        }
        var updated = [FilterKind: ParsedSource]()
        if case .download = change {
            guard !options.enabled.isEmpty else { throw NagiError("リストを1つ以上オンにしてください。") }
            await withTaskGroup(of: FetchOutcome.self) { group in
                for kind in options.enabled {
                    group.addTask { await Self.fetchOne(kind, using: fetch) }
                }
                for await outcome in group {
                    guard !Task.isCancelled else { continue }
                    let kind = outcome.kind
                    do {
                        let data = try outcome.result.get()
                        guard data != inputs[kind] else { continue }
                        updated[kind] = try ParsedSource.decode(data, as: kind, previous: current.sources[kind.rawValue])
                        inputs[kind] = data
                    } catch {
                        problems[kind.rawValue] = error.localizedDescription
                    }
                }
            }
            try Task.checkCancellation()
            if updated.isEmpty { return Preparation(candidate: nil, problems: problems) }
        }
        for kind in FilterKind.allCases where updated[kind] == nil {
            try Task.checkCancellation()
            guard let raw = inputs[kind] else { throw NagiError(kind.label + " の原本がありません。") }
            updated[kind] = try ParsedSource.decode(raw, as: kind)
        }
        try Task.checkCancellation()
        let core = try Data(contentsOf: store.resources.appendingPathComponent("core.json"))
        let product = try FilterCompiler.build(core: core, catalog: updated, options: options)
        return Preparation(candidate: Candidate(product: product, inputs: inputs), problems: problems)
    }
}
