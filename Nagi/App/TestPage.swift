import SwiftUI
import WebKit

/// This checks a real WebKit rule list in a private, bundled fixture, not Safari's live status.
@MainActor
struct TestPage: View {
    @EnvironmentObject private var protection: Protection
    @State private var compiled: WKContentRuleList?
    @State private var error: String?
    @State private var filterOn = true

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("端末内だけの見本ページで、広告枠が隠れるかを比較します。Safariの設定には影響しません。")
                .font(.subheadline).foregroundStyle(.secondary)
            if let compiled {
                Picker("見本ページのフィルター", selection: $filterOn) {
                    Text("オフ").tag(false)
                    Text("オン").tag(true)
                }.pickerStyle(.segmented)
                Fixture(list: filterOn ? compiled : nil)
                    .id(filterOn)
                    .clipShape(RoundedRectangle(cornerRadius: 18))
                Text("オンでオレンジ色の見本広告だけが消えれば正常です。実際の通信遮断やSafariの有効状態を判定するテストではありません。")
                    .font(.footnote).foregroundStyle(.secondary)
            } else if let error {
                Text("WebKitでルールを処理できませんでした。").font(.headline)
                Text(error).textSelection(.enabled)
                Spacer()
            } else {
                ProgressView("WebKitでルールを確認中")
                Spacer()
            }
        }
        .padding(20)
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle("動作テスト")
        .navigationBarTitleDisplayMode(.inline)
        .onDisappear {
            Task { try? await WKContentRuleListStore.default()?.removeContentRuleList(forIdentifier: "NagiPreview") }
        }
        .task {
            guard compiled == nil else { return }
            do {
                guard let store = WKContentRuleListStore.default() else {
                    error = "この環境でWebKitのルール保管領域を開けません。"
                    return
                }
                let source = try await protection.previewSource()
                compiled = try await store.compileContentRuleList(forIdentifier: "NagiPreview",
                                                                  encodedContentRuleList: source)
                if compiled == nil { error = "ルールが空です。" }
            } catch let problem {
                error = problem.localizedDescription
            }
        }
    }
}

private struct Fixture: UIViewRepresentable {
    let list: WKContentRuleList?

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        if let list { config.userContentController.add(list) }
        let view = WKWebView(frame: .zero, configuration: config)
        if let url = Bundle.main.url(forResource: "fixture", withExtension: "html") {
            view.loadFileURL(url, allowingReadAccessTo: url)
        } else {
            view.loadHTMLString("<h1>見本ページがありません</h1>", baseURL: nil)
        }
        return view
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}
}
