import SwiftUI

@MainActor
struct Dashboard: View {
    @Environment(\.scenePhase) private var scenePhase
    @EnvironmentObject private var protection: Protection
    @State private var started = false
    private let tint = Color(red: 0.03, green: 0.46, blue: 0.47)

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    HStack(alignment: .firstTextBaseline) {
                        Text("凪").font(.largeTitle.bold())
                        Text("NAGI").font(.headline).tracking(4)
                        Spacer()
                        Button {
                            Task { await protection.refresh() }
                        } label: {
                            Image(systemName: "arrow.clockwise")
                                .font(.headline)
                                .frame(width: 44, height: 44)
                                .background(.background, in: Circle())
                        }
                        .accessibilityLabel("Safariの状態を確認")
                        .disabled(protection.busy)
                    }
                    banner
                    if protection.state != .on { instructions }
                    Feedback()
                    if !protection.hasGroup {
                        Text(RuleStore.local
                            ? "Nagi Local　同梱ルールで動作します。動画の操作はSafariのサイトごとの許可で選べます。"
                            : "共有フォルダを開けません。同梱ルールを使用します。3つのターゲットのApp Groupsと署名を確認してください。")
                            .font(.subheadline).card()
                    }
                    settings
                    details
                    help
                    Text("判定は端末上で行います。リストの更新時だけ配布元に接続します。閲覧履歴や除外サイトを送信しません。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                .padding(20)
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationBarTitleDisplayMode(.inline)
        }
        .tint(tint)
        .task {
            started = true
            await protection.refresh()
        }
        .onChange(of: scenePhase) { oldPhase, phase in
            if started, oldPhase != .active, phase == .active { Task { await protection.refresh() } }
        }
    }

    private var banner: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("Safari", systemImage: "safari")
                    .font(.headline)
                Spacer()
                if protection.busy {
                    ProgressView().tint(.white)
                } else if let check = protection.lastCheck {
                    Text("確認 \(check.formatted(date: .omitted, time: .shortened))")
                        .font(.caption.monospacedDigit())
                }
            }
            Spacer(minLength: 18)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: protection.state == .on ? "checkmark.shield.fill" : "shield")
                    .accessibilityHidden(true)
                Text(protection.state.title)
            }
            .font(.title2.bold())
            Text(protection.state.detail)
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
            if protection.state == .on {
                Button {
                    Task { await protection.refresh(reload: true) }
                } label: {
                    Label("ルールを再読み込み", systemImage: "arrow.triangle.2.circlepath")
                        .frame(maxWidth: .infinity, minHeight: 32)
                }
                .buttonStyle(.borderedProminent)
                .tint(.white)
                .foregroundStyle(Color(red: 0, green: 0.23, blue: 0.28))
                .disabled(protection.busy)
            }
        }
        .foregroundStyle(.white)
        .padding(22)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            ZStack {
                LinearGradient(colors: [Color(red: 0.025, green: 0.13, blue: 0.21),
                                        protection.state == .on ? tint : Color(red: 0.19, green: 0.30, blue: 0.41)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                SeaLines().stroke(.white.opacity(0.13), lineWidth: 1)
                    .accessibilityHidden(true)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
    }

    private var instructions: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Safariで使うには").font(.headline)
            Text(Protection.settingsPath + " → Nagi").font(.subheadline.weight(.medium))
            Text("「Nagi」をオンにして、このアプリに戻ると状態を再確認します。")
                .font(.subheadline).foregroundStyle(.secondary)
            #if compiler(>=6.3)
            if #available(iOS 26.2, *) {
                Button {
                    Task { await protection.showSafariSettings() }
                } label: {
                    Label("Safariの機能拡張を開く", systemImage: "gearshape")
                        .frame(maxWidth: .infinity, minHeight: 32)
                }.buttonStyle(.borderedProminent)
            }
            #endif
        }.card()
    }

    private var settings: some View {
        VStack(spacing: 8) {
            NavigationLink { FiltersView() } label: {
                row("フィルターと更新", icon: "slider.horizontal.3", value: "\(protection.options.enabled.count) / 3")
            }
            Divider()
            if protection.hasGroup {
                NavigationLink { SitesView() } label: {
                    row("除外サイト", icon: "globe", value: "\(protection.options.sites.count) 件")
                }
                Divider()
            }
            NavigationLink { VideoView() } label: {
                row("動画のスキップ", icon: "forward.end", value: "任意")
            }
        }.card()
    }

    private func row(_ title: String, icon: String, value: String) -> some View {
        HStack(spacing: 8) {
            Label(title, systemImage: icon)
            Spacer()
            Text(value).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
            Image(systemName: "chevron.right").font(.caption)
        }.frame(minHeight: 44)
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("現在のルール").font(.headline)
            if let info = protection.info {
                LabeledContent("通信の遮断", value: "\(info.network) 件")
                LabeledContent("広告枠の非表示", value: "\(info.cosmetic) 件")
                Text("端末に保存したルールの件数です。ブロック実績は記録しません。")
                    .font(.footnote).foregroundStyle(.secondary)
                Divider()
                NavigationLink { TestPage() } label: {
                    row("動作テスト", icon: "doc.text.magnifyingglass", value: "端末内")
                }.disabled(protection.busy)
            } else if protection.busy {
                ProgressView()
            } else {
                Text("ルールを読み込めません。再度、状態を確認してください。")
            }
        }.card()
    }

    private var help: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("使い方").font(.headline)
            DisclosureGroup("ページが崩れるとき") {
                Text("除外サイトにホスト名を追加するか、Safariのページメニューでコンテンツブロッカーをオフにし、再読み込みしてください。動画の操作は別の機能拡張「Nagi Video」で停止できます。")
                    .helpText()
            }
            Divider()
            DisclosureGroup("ほかのアプリにも効きますか？") {
                Text("Nagiの機能拡張はSafari用です。別途DNSを変更すれば一部のアプリの広告通信が減る場合があります。アプリがDNSやVPNを変更することはありません。除外サイトはDNSには反映されません。")
                    .helpText()
            }
        }.card()
    }
}

private extension View {
    func card() -> some View {
        self.padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(uiColor: .secondarySystemGroupedBackground),
                        in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    func helpText() -> some View {
        self.font(.subheadline).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, 6)
    }
}

private struct SeaLines: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        let w = rect.width, h = rect.height
        for i in 0..<13 {
            let offset = CGFloat(i) * 6
            p.move(to: CGPoint(x: 0, y: h * 0.43 + offset))
            p.addCurve(to: CGPoint(x: w, y: h * 0.21 + offset),
                       control1: CGPoint(x: w * 0.36, y: h * 0.84 + offset),
                       control2: CGPoint(x: w * 0.74, y: offset))
        }
        return p
    }
}
