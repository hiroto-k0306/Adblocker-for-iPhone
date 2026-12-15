# Mac なしで Nagi Local をビルド・自動更新する手順（GitHub Actions ＋ SideStore）

このフォルダには、Mac を使わずに GitHub Actions（`macos-latest`）上で `Nagi Local` の未署名 `.ipa` と SideStore 用フィード（`source.json`）を自動ビルド・公開するための設定が含まれています。

---

## 1. GitHub リポジトリの作成（Public 推奨）

1. GitHub で新しいリポジトリを作成します。
   - **Public（公開）リポジトリを推奨します**。SideStore が認証なしで `source.json` と `.ipa` を自動取得できるようになります（個人情報や Apple ID はコードに含まれません）。
   - **Private（非公開）リポジトリにする場合**：SideStore に URL を登録しても認証エラーで自動取得できません。その場合は Releases ページから `.ipa` を手動で Safari 等からダウンロードし、SideStore で開いてインストールします。
2. 任意ですが、リポジトリの **Settings → Secrets and variables → Actions → Variables** に `NAGI_BASE_ID` を登録しておくと、自分専用のバンドル ID（例：`jp.example.nagi.myid`）でビルドされます。未設定時は既定の `jp.example.nagi.personal` が使われます。

---

## 2. ソースコードのアップロードと初回ビルド

1. このフォルダの内容（`.github/` を含む一式）をリポジトリの `main`（または `master`）ブランチにプッシュします。
   - ブラウザからアップロードする場合は、隠しフォルダ（`.github`）も漏れなく含まれるよう `git push` を使うのが確実です。
2. GitHub リポジトリ上部の **Actions** タブを開きます（初回はワークフロー有効化の確認が出ることがあります）。
3. **Build Nagi Local IPA** を選び、**Run workflow** から実行するか、プッシュによる自動実行が終わるのを待ちます（数分かかります）。
4. 完了すると **Releases** に `Nagi Local 0.2.<番号>` が公開され、以下が添付されます。
   - `Nagi-Local-0.2.<番号>.ipa`
   - `source.json`
   - `Nagi.png`
   - `OptionalDNS` 用の各種 `.mobileconfig`（リワード温存版を含む）

以降、毎週月曜 03:00（JST）に最新フィルター（EasyList / EasyPrivacy / AdGuard 日本語）を取り込んだ `.ipa` と `source.json` が自動でリリースされます。

---

## 3. Windows PC からの SideStore 初回導入とソース登録

1. Windows PC に **iTunes（Apple 公式ストア版ではない通常版）** と **iCloud（同上）**、および **AltServer / SideStore** の案内手順に従って iPhone に **SideStore** を導入します（初回のみ USB 接続が必要です）。
2. iPhone で **SideStore** を開き、ペアリング（初回ジッターファイル生成等）と Apple Account サインインを済ませます。
3. SideStore 内の **Sources（ソース）** 画面で「＋」を押し、以下の URL を追加します（Public リポジトリの場合）。

```text
https://github.com/hiroto-k0306/Adblocker-for-iPhone/releases/latest/download/source.json
```

4. 追加されたソースから **Nagi Local** を選び、インストールします（無料 Apple Account の場合、`Nagi Local` と 2 つの Safari 機能拡張で App ID を 3 つ消費します）。

---

## 4. 7 日ごとの再署名自動化とフィルター更新

### 7 日ごとの再署名（PC 不要）
- SideStore は iPhone 単体（Wi-Fi 接続時）で再署名できます。
- iPhone 標準の **ショートカット** アプリで「オートメーション」を作成し、例えば **数日に 1 回・充電中や特定時刻に SideStore の「Refresh All Apps」アクションを実行する** ように設定しておくと、7 日期限切れを防げます。

### 週 1 回の新しい `.ipa`（最新フィルター入り）の反映
- GitHub Actions が新しいリリースを公開すると、SideStore の **My Apps**（またはソース）に **Update** が表示されます。
- SideStore 上で更新ボタンを押すだけで、PC なしで新しいフィルター入り `Nagi Local` に差し替わります。

---

## 5. Safari 機能拡張と OptionalDNS の有効化

1. iPhone の **設定 → アプリ → Safari → 機能拡張**（iOS 17 は **設定 → Safari → 機能拡張**）を開きます。
2. **Nagi** をオンにします（全サイトで広告通信遮断・広告枠非表示が有効になります）。
3. YouTube の自動スキップを使う場合は **Nagi Video** もオンにし、`youtube.com` / `m.youtube.com` へのアクセスを許可してください。
4. 他アプリのバナー等も減らしつつ、ゲームのリワード動画広告（報酬機能）を残したい場合は、Releases または [OptionalDNS/README.md](OptionalDNS/README.md) から **リワード温存版** の `.mobileconfig` を 1 つだけ選んで導入してください。
