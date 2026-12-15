import SwiftUI

@MainActor
struct Feedback: View {
    @EnvironmentObject private var model: Protection

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if model.busy { ProgressView("確認・反映中…").controlSize(.small) }
            if let issue = model.ioIssue { problem(issue) }
            if let issue = model.prefs.applyIssue { problem(issue) }
            if let issue = model.prefs.updateIssue, issue != model.prefs.applyIssue { problem(issue) }
            if let issue = model.warning, issue != model.prefs.applyIssue { problem(issue) }
            if let message = model.message {
                Text(message).foregroundStyle(.secondary).textSelection(.enabled)
            }
        }
        .font(.subheadline)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func problem(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.triangle")
            .foregroundStyle(.primary).textSelection(.enabled)
    }
}

@MainActor
struct FiltersView: View {
    @EnvironmentObject private var model: Protection
    @State private var confirmRestore = false

    var body: some View {
        Form {
            Section {
                ForEach(FilterKind.allCases) { kind in
                    VStack(alignment: .leading, spacing: 4) {
                        Toggle(kind.label, isOn: selection(kind)).disabled(!model.canEdit)
                        if let stamp = model.info?.sources[kind.rawValue] {
                            Text("版 \(stamp.version)  ·  \(kind.url.host ?? "")")
                                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        }
                        if let note = model.prefs.listIssues[kind.rawValue], model.options.enabled.contains(kind) {
                            Text(note).font(.footnote).textSelection(.enabled)
                        }
                    }
                }
            } header: { Text("追加リスト") } footer: {
                Text("安全に変換できる通信条件と広告枠だけを使います。すべてオフにすると、Twitch用を含む基本ルールだけが残ります。")
            }

            if model.hasGroup {
                Section {
                    Toggle("1日ごとに自動確認", isOn: Binding(get: { model.prefs.automatic }, set: { model.setAutomatic($0) }))
                        .disabled(!model.canEdit)
                    if let date = model.prefs.lastAttempt {
                        LabeledContent("前回の確認", value: date.formatted(date: .abbreviated, time: .shortened))
                    }
                    if let date = model.prefs.lastSuccess {
                        LabeledContent("全件成功", value: date.formatted(date: .abbreviated, time: .shortened))
                    }
                    if let issue = model.scheduleIssue { Text(issue).font(.footnote) }
                    Button("今すぐ更新を確認") { Task { await model.change(.download) } }
                        .disabled(!model.canEdit || model.options.enabled.isEmpty)
                } header: { Text("更新") } footer: {
                    Text("有効なリストの配布元に接続します。配布元にはIPアドレスが伝わります。自動確認のタイミングはiOSが決めます。前回から24時間以上たっていればアプリを開いた時にも確認します。")
                }
                Feedback()
                Section {
                    Button("同梱のリストに戻す", role: .destructive) { confirmRestore = true }
                        .disabled(!model.canEdit)
                } footer: {
                    Text("更新データを同梱版に戻し、自動確認を停止します。リストの選択、除外サイト、動画の設定は維持します。")
                }
            } else {
                Text("この構成では同梱リストを使います。更新・切り替えにはApp Groupsを使う通常版が必要です。")
                    .font(.subheadline)
            }
            Section("提供元とライセンス") {
                NavigationLink("フィルターの出典") { Document(name: "NOTICE", title: "出典") }
                NavigationLink("GNU GPL v3") { Document(name: "COPYING", title: "GNU GPL v3") }
            }
        }
        .navigationTitle("フィルターと更新")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("リストを同梱版に戻しますか？", isPresented: $confirmRestore, titleVisibility: .visible) {
            Button("同梱版に戻す", role: .destructive) { Task { await model.change(.restore) } }
        }
    }

    private func selection(_ kind: FilterKind) -> Binding<Bool> {
        Binding(get: { model.options.enabled.contains(kind) }, set: { enabled in
            var options = model.options
            let previous = options.enabled
            options.enabled = FilterKind.allCases.filter { $0 == kind ? enabled : previous.contains($0) }
            let next = options
            Task { await model.change(.edit(next)) }
        })
    }
}

private struct Document: View {
    let name: String
    let title: String
    var body: some View {
        ScrollView {
            if let url = Bundle.main.url(forResource: name, withExtension: "txt"),
               let body = try? String(contentsOf: url, encoding: .utf8) {
                Text(verbatim: body).font(.footnote).textSelection(.enabled).padding()
            } else { Text("ファイルがありません。") }
        }.navigationTitle(title).navigationBarTitleDisplayMode(.inline)
    }
}

@MainActor
struct SitesView: View {
    @EnvironmentObject private var model: Protection
    @State private var name = ""
    @State private var issue: String?
    var body: some View {
        Form {
            Section {
                TextField("www.example.com", text: $name)
                    .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    .submitLabel(.done).onSubmit { add() }.disabled(!model.canEdit)
                if let issue { Text(issue).font(.subheadline) }
                Button("除外サイトに追加") { add() }.disabled(!model.canEdit || name.isEmpty)
            } header: { Text("ホスト名を入力") } footer: {
                Text("半角のホスト名のみ入力できます。サブドメインも対象です。このサイトでの通信遮断・広告枠の非表示と動画のスキップを停止します。別途設定したDNSには反映されません。")
            }
            Feedback()
            Section("除外中のサイト") {
                if model.options.sites.isEmpty { Text("登録はありません").foregroundStyle(.secondary) }
                ForEach(model.options.sites, id: \.self) { host in
                    HStack {
                        Text(host)
                        Spacer()
                        Button(role: .destructive) { remove(host) } label: {
                            Image(systemName: "trash").frame(width: 36, height: 36)
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel(host + " の除外を解除")
                        .disabled(!model.canEdit)
                    }
                }
            }
        }
        .navigationTitle("除外サイト")
        .navigationBarTitleDisplayMode(.inline)
    }
    private func add() {
        guard model.canEdit else { return }
        var options = model.options
        do { try options.addSite(name) }
        catch { issue = error.localizedDescription; return }
        issue = nil
        let next = options
        Task { if await model.change(.edit(next)) { name = "" } }
    }
    private func remove(_ host: String) {
        issue = nil
        var options = model.options
        options.sites.removeAll { $0 == host }
        let next = options
        Task { await model.change(.edit(next)) }
    }
}

@MainActor
struct VideoView: View {
    @EnvironmentObject private var model: Protection
    var body: some View {
        Form {
            Section {
                Text("Safariの「Nagi Video」は、動画広告にスキップボタンが出た時だけ操作します。画面の暗転、消音、再生位置の変更は行いません。")
                Text(Protection.settingsPath + " → Nagi Video")
                    .font(.subheadline.weight(.medium))
                Text("使いたいサイトだけアクセスを許可し、開いているページを更新してください。Safari側の許可状態はここには表示されません。")
                    .font(.subheadline).foregroundStyle(.secondary)
                #if compiler(>=6.3)
                if #available(iOS 26.2, *) {
                    Button("Safariの設定を開く") { Task { await model.showSafariSettings(video: true) } }
                }
                #endif
            } header: { Text("別の機能拡張をオンにします") }
            if model.hasGroup {
                Section {
                    Toggle("Twitch", isOn: flag(\.twitchSkip))
                    Toggle("YouTube", isOn: flag(\.youtubeSkip))
                } header: { Text("自動でスキップ") } footer: {
                    Text("アプリのスイッチとSafariの許可が両方必要です。除外サイトを優先します。")
                }.disabled(!model.canEdit)
            } else {
                Text(RuleStore.local
                     ? "Local版ではSafariのサイト別の許可だけで選びます。"
                     : "共有設定を開けないため、自動スキップは停止中です。")
            }
            Feedback()
            Section("対象範囲") {
                Text("SafariのTwitchとYouTubeに限ります。公式アプリ、スキップできない広告や本編に組み込まれた映像は対象外です。")
                Text("判定時は現在のホスト名だけを端末内の機能拡張と照合します。ページの内容や履歴は保存しません。")
            }
        }.navigationTitle("動画のスキップ").navigationBarTitleDisplayMode(.inline)
    }

    private func flag(_ key: WritableKeyPath<FilterOptions, Bool>) -> Binding<Bool> {
        Binding(get: { model.options[keyPath: key] }, set: { value in
            var options = model.options
            options[keyPath: key] = value
            let next = options
            Task { await model.change(.edit(next)) }
        })
    }
}
