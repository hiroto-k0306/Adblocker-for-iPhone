import BackgroundTasks
import Foundation
import SafariServices
import SwiftUI
import WebKit

@MainActor
final class Protection: ObservableObject {
    static let shared = Protection()
    static let refreshID = (Bundle.main.bundleIdentifier ?? "Nagi") + ".refresh"
    static let settingsPath: String = {
        if #available(iOS 18.0, *) { return "設定 → アプリ → Safari → 機能拡張" }
        return "設定 → Safari → 機能拡張"
    }()
    private var identifier: String { (Bundle.main.bundleIdentifier ?? "") + ".Blocker" }

    enum State {
        case checking, on, off, unavailable
        var title: String {
            switch self {
            case .checking: "状態を確認中"
            case .on: "ブロッカーはオン"
            case .off: "ブロッカーはオフ"
            case .unavailable: "状態を取得できません"
            }
        }
        var detail: String {
            switch self {
            case .checking: "Safariの設定を読み取っています。"
            case .on: "Safariで広告の読み込みを抑え、広告枠を隠します。"
            case .off: "Safariの機能拡張で「Nagi」をオンにしてください。"
            case .unavailable: "Safariの機能拡張とアプリの署名を確認してください。"
            }
        }
    }

    @Published private(set) var state: State = .checking
    @Published private(set) var busy = false
    @Published private(set) var lastCheck: Date?
    @Published private(set) var message: String?
    @Published private(set) var warning: String?
    @Published private(set) var scheduleIssue: String?
    @Published private(set) var ioIssue: String?
    @Published private(set) var prefs = Preferences.load()
    @Published private(set) var info: ReleaseInfo?
    var options: FilterOptions { info?.options ?? FilterOptions() }
    var editable: Bool { store.editable && info != nil }
    var canEdit: Bool { editable && !busy }
    var hasGroup: Bool { store.editable }
    private let store: RuleStore
    private let engine: UpdateEngine
    private var verifyAgain = false

    init(store sharedStore: RuleStore = .live()) {
        store = sharedStore
        engine = UpdateEngine(sharedStore)
    }

    private func finish() {
        busy = false
        if verifyAgain {
            verifyAgain = false
            Task { await self.refresh() }
        }
    }

    private func save() {
        do { try prefs.save(); ioIssue = nil }
        catch {
            prefs = Preferences.load()
            ioIssue = "設定の保存に失敗しました。空き容量を確認してください。"
        }
    }

    func setAutomatic(_ enabled: Bool) {
        guard canEdit else { return }
        prefs.automatic = enabled
        save()
        schedule()
        if prefs.automatic, prefs.nextCheck <= Date() { Task { await self.refresh() } }
    }

    private func schedule() {
        #if !NAGI_LOCAL
        let scheduler = BGTaskScheduler.shared
        scheduler.cancel(taskRequestWithIdentifier: Self.refreshID)
        scheduleIssue = nil
        guard hasGroup, prefs.automatic, !options.enabled.isEmpty else { return }
        let request = BGAppRefreshTaskRequest(identifier: Self.refreshID)
        request.earliestBeginDate = max(prefs.nextCheck, Date().addingTimeInterval(120))
        do { try scheduler.submit(request) }
        catch { scheduleIssue = "バックグラウンド更新を登録できません。アプリを開いた時に再確認します。" }
        #endif
    }

    @discardableResult
    private func checkSafari() async throws -> Bool {
        do {
            let status = try await SFContentBlockerManager.stateOfContentBlocker(withIdentifier: identifier)
            state = status.isEnabled ? .on : .off
            lastCheck = Date()
            return status.isEnabled
        } catch {
            state = .unavailable
            lastCheck = nil
            throw NagiError("Safariの状態を確認できません。\(error.localizedDescription)")
        }
    }

    private func reload() async throws {
        try await SFContentBlockerManager.reloadContentBlocker(withIdentifier: identifier)
    }

    func refresh(reload requested: Bool = false, background: Bool = false) async {
        if busy {
            if !background { verifyAgain = true }
            return
        }
        busy = true
        defer { schedule(); finish() }
        if requested { message = nil }
        do {
            let current = try await engine.recover()
            info = current.info
            if current.repaired {
                prefs.applyIssue = "前回の処理が中断されたか、ルールに破損がありました。保存済みの正常な版に戻しました。"
                save()
            }
            if try await checkSafari() {
                if requested || current.repaired {
                    do {
                        try await reload()
                        prefs.applyIssue = nil
                        save()
                        message = current.repaired ? "正常な版に戻し、Safariに再読み込みしました。" : "再読み込みしました。Safariでページを更新してください。"
                        try await checkSafari()
                    } catch {
                        prefs.applyIssue = "再読み込みに失敗しました。アプリを開き直して再試行してください。\n" + error.localizedDescription
                        save()
                    }
                }
            } else if requested {
                message = "Nagiをオンにしてから再読み込みしてください。"
            }
            if !requested, editable, prefs.automatic, !options.enabled.isEmpty, prefs.nextCheck <= Date(), !Task.isCancelled {
                _ = await perform(.download)
            }
        } catch { warning = error.localizedDescription }
    }

    /// Changes do not become permanent until WebKit validation and, if active,
    /// a Safari reload both succeed. Video is suspended during publication.
    private func apply(_ candidate: Candidate, replacing previous: ReleaseInfo) async throws {
        let changedRules = candidate.product.info.rulesHash != previous.rulesHash
        if changedRules {
            guard let validation = WKContentRuleListStore.default() else { throw NagiError("WebKitを使用できません。") }
            do {
                let result = try await validation.compileContentRuleList(forIdentifier: "NagiValidation",
                                                                         encodedContentRuleList: candidate.source)
                try? await validation.removeContentRuleList(forIdentifier: "NagiValidation")
                guard result != nil else { throw NagiError("WebKitがルールを受理しませんでした。") }
            } catch {
                try? await validation.removeContentRuleList(forIdentifier: "NagiValidation")
                throw error
            }
        }
        try Task.checkCancellation()
        let needsReload = changedRules ? try await checkSafari() : false
        let next = try await engine.publish(candidate, replacing: previous)
        do {
            try Task.checkCancellation()
            if needsReload { try await reload() }
            try Task.checkCancellation()
            try await engine.commit()
            info = next
            if needsReload { prefs.applyIssue = nil }
        } catch {
            let cause = error.localizedDescription
            do {
                try await engine.rollback()
                if needsReload { try await reload() }
                info = previous
                prefs.applyIssue = "変更を取り消し、前の設定に戻しました。\n" + cause
            } catch {
                prefs.applyIssue = "復元後の状態を確認できません。アプリを開き直し、ルールを再読み込みしてください。\n" + error.localizedDescription
                info = nil
            }
            save()
            throw NagiError(prefs.applyIssue ?? cause)
        }
    }

    @discardableResult
    func change(_ change: Change) async -> Bool {
        guard canEdit else { return false }
        busy = true
        defer { schedule(); finish() }
        return await perform(change)
    }

    private func perform(_ change: Change) async -> Bool {
        guard let current = info else { return false }
        message = nil
        warning = nil
        if case .download = change {
            prefs.lastAttempt = Date()
            prefs.updateIssue = nil
            save()
        }
        do {
            let result = try await engine.prepare(change, current: current)
            if case .download = change { prefs.listIssues = result.problems }
            if let candidate = result.candidate { try await apply(candidate, replacing: current) }
            switch change {
            case .restore:
                prefs.lastSuccess = nil
                prefs.lastAttempt = nil
                prefs.failures = 0
                prefs.automatic = false
                prefs.updateIssue = nil
                prefs.listIssues.removeAll()
                message = "同梱版に戻し、自動更新をオフにしました。サイトと動画の設定は保持しています。"
            case .download:
                if result.problems.isEmpty {
                    prefs.failures = 0
                    prefs.lastSuccess = Date()
                    message = result.candidate == nil ? "有効なリストは最新です。" : "リストを更新しました。"
                } else {
                    prefs.failures += 1
                    prefs.updateIssue = result.candidate == nil
                        ? "取得できなかったリストは前の版を使います。"
                        : "一部だけ更新しました。取得できなかったリストは前の版を使います。"
                }
            case .edit:
                message = "設定を保存しました。"
            }
            if result.candidate != nil {
                let detail = state == .off ? "ブロッカーをオンにすると反映されます。" : "Safariで開いているページを更新してください。"
                message = [message, detail].compactMap { $0 }.joined(separator: " ")
            }
            save()
            return true
        } catch {
            if case .download = change {
                prefs.failures += 1
                prefs.updateIssue = "更新を完了できませんでした。\n" + error.localizedDescription
                save()
            } else { warning = error.localizedDescription }
            return false
        }
    }

    func previewSource() async throws -> String {
        let files = store
        return try await Task.detached(priority: .userInitiated) {
            let data = try Data(contentsOf: files.blockerURL(), options: .mappedIfSafe)
            guard let json = String(data: data, encoding: .utf8) else { throw CocoaError(.fileReadCorruptFile) }
            return json
        }.value
    }

    #if compiler(>=6.3)
    @available(iOS 26.2, *)
    func showSafariSettings(video: Bool = false) async {
        let id = video ? (Bundle.main.bundleIdentifier ?? "") + ".Video" : identifier
        do { try await SFSafariSettings.openExtensionsSettings(forIdentifiers: [id]) }
        catch { warning = "設定を直接開けません。手動で「\(Self.settingsPath)」を開いてください。" }
    }
    #endif
}
