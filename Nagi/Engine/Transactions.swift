import Foundation

struct Candidate: Sendable {
    let product: BuildProduct
    let inputs: FilterCompiler.Sources
    var source: String { String(decoding: product.data, as: UTF8.self) }
}

extension RuleStore {
    func inputs(_ info: ReleaseInfo) throws -> FilterCompiler.Sources {
        let dir = try directory(info)
        var result = FilterCompiler.Sources()
        for kind in FilterKind.allCases {
            let raw = try Data(contentsOf: dir.appendingPathComponent(kind.file), options: .mappedIfSafe)
            guard Digest.sha256(raw) == info.sources[kind.rawValue]?.digest else {
                throw NagiError(kind.label + " の保存データが破損しています。同梱版に戻してください。")
            }
            result[kind] = raw
        }
        return result
    }

    private func clear(_ marker: Marker) throws {
        if has(marker) { try FileManager.default.removeItem(at: file(marker)) }
    }

    /// Called by the single writer on startup or after an interrupted operation.
    func recover() throws -> (info: ReleaseInfo, repaired: Bool) {
        guard let shared else { return (try current(), false) }
        try FileManager.default.createDirectory(at: shared, withIntermediateDirectories: true)
        var attrs = URLResourceValues()
        attrs.isExcludedFromBackup = true
        var folder = shared
        try? folder.setResourceValues(attrs)
        let interrupted = has(.pending)
        let active = valid(.active)
        let invalid = active == nil && (has(.active) || has(.previous))
        let chosen: ReleaseInfo
        if interrupted {
            chosen = try valid(.pending) ?? valid(.previous) ?? bundled()
        } else {
            chosen = try active ?? valid(.previous) ?? bundled()
        }
        _ = try verifiedURL(chosen)
        if interrupted || invalid { try write(.active, chosen) }
        try clear(.pending)
        cleanup()
        return (chosen, interrupted || invalid)
    }

    /// Finish writing all inputs before a content blocker can see the new release.
    func publish(_ candidate: Candidate, replacing old: ReleaseInfo) throws -> ReleaseInfo {
        guard editable, !has(.pending), try current() == old else {
            throw NagiError("ほかの設定処理が進行中です。いったんアプリを開き直してください。")
        }
        var info = candidate.product.info
        try info.check()
        info.slot = UUID()
        let dir = try directory(info)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        do {
            for kind in FilterKind.allCases {
                guard let data = candidate.inputs[kind], Digest.sha256(data) == info.sources[kind.rawValue]?.digest else {
                    throw NagiError(kind.label + " の照合に失敗しました。")
                }
                try data.write(to: dir.appendingPathComponent(kind.file), options: .atomic)
            }
            try candidate.product.data.write(to: dir.appendingPathComponent("blockerList.json"), options: .atomic)
            _ = try verifiedURL(info)
            try write(.pending, old)
            try write(.active, info)
            return info
        } catch {
            try? FileManager.default.removeItem(at: dir)
            try? clear(.pending)
            throw error
        }
    }

    /// Reload must have succeeded or the blocker must be disabled.
    func commit() throws {
        guard let old = valid(.pending), valid(.active) != nil else {
            throw NagiError("保存状態が変わったため更新を中止しました。")
        }
        try write(.previous, old)
        try clear(.pending)
        cleanup()
    }

    func rollback() throws {
        guard let old = valid(.pending) else { throw NagiError("復元のためアプリを開き直してください。") }
        try write(.active, old)
        try clear(.pending)
        cleanup()
    }

    private func cleanup() {
        guard let shared, !has(.pending),
              let files = try? FileManager.default.contentsOfDirectory(at: shared, includingPropertiesForKeys: nil)
        else { return }
        let keep = Set([Marker.active,.previous].compactMap { (try? read($0))?.slot })
        for file in files {
            if let id = UUID(uuidString: file.lastPathComponent), !keep.contains(id) {
                try? FileManager.default.removeItem(at: file)
            }
        }
    }
}
