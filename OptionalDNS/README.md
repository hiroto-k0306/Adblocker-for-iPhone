# iOS 27以降のDNSと、ほかのアプリの広告対策

**Safariを中心に使うなら、Nagiと必要に応じてNagi Videoだけで始めるのがおすすめです。** 以下は、ゲーム等で独立した広告用ドメインへの通信を減らしたいときの追加案です。アプリやZIPを開くだけでDNSが変わることはありません。

## 何が非推奨になったか

AppleはiOS 27から、従来の構成プロファイルの [DNSSettings](https://developer.apple.com/documentation/devicemanagement/dnssettings) ペイロード `com.apple.dnsSettings.managed` を非推奨としています。これは旧形式に対する指定です。DNS over HTTPSなどの暗号化DNSには引き続き公式APIと新しい設定形式があります。非推奨になった時点で従来版が直ちに使えなくなるとは限りません。

後継の [NetworkDNSSettings](https://developer.apple.com/documentation/devicemanagement/networkdnssettings) はiOS 27からの宣言型構成です。Appleの [Declarations](https://developer.apple.com/documentation/devicemanagement/declarations) を使うと、個人のiPhoneにもMDM登録なしで手動導入できます。ローカル導入はWi-Fi・モバイル通信を含む全ネットワークが対象です。管理端末での配布は管理方式によって対象が異なります。会社や学校の端末は管理者にご相談ください。

| 手段 | 適した使い方 | 運用上の注意 |
|---|---|---|
| SafariコンテンツブロッカーとWeb機能拡張 | Safariでの通信遮断、広告枠の非表示、対応広告のスキップ | DNSを変更せずに使用できます。公式アプリ内の動画は対象外です |
| 限定DNS（通常版・24ドメイン） | 個人のiPhoneでアプリ内の広告ドメインも含めて遮断したい場合 | 24ドメインの照会を外部DNSに転送。ゲームのリワード動画広告も止まる場合があります |
| 限定DNS（リワード温存版・10ドメイン） | ゲーム等の「広告を見て報酬を得る」機能を維持したい場合 | ゲーム用動画SDKとAdMob系（計14ドメイン）を対象外にしています。その分のバナー広告等は通ります |
| [NEDNSSettingsManager](https://developer.apple.com/documentation/networkextension/nednssettingsmanager) | 将来アプリからDNS設定の作成・削除を管理する | DNS Settingsの権限と利用者の有効化が必要。`NEDNSOverHTTPSSettings` と [matchDomains](https://developer.apple.com/documentation/networkextension/nednssettings/matchdomains) で範囲を限定できます。0.2では未実装です |
| [NEURLFilterManager](https://developer.apple.com/documentation/networkextension/neurlfiltermanager) | DNSを変更せず、対応アプリのURLをパス単位で判定する将来案 | iOS 26以降。WebKitとURLSession経由のリクエストが対象。Bloomフィルター、プライバシーを保護した照会用のPIRサーバー、専用の機能拡張などが必要です。個人用0.2では採用していません |

## 同梱ファイルを使う場合

どちらも個人用・未署名・実機未検証です。デバイス登録、証明書、プロキシ、VPN、パスワード、広告SDKは含みません。**導入するのは最大1つだけです（通常版とリワード温存版も同時に2つ入れないでください）。** 既存のDNSサービスやVPNがある場合は、先に影響を確認し、そのまま併用しないでください。

| OS | 用途 | ファイル | 表示名 |
|---|---|---|---|
| iOS 27以降 | 通常版（24ドメイン） | `iOS27/Nagi-LimitedDNS-iOS27.mobileconfig` | 凪 \| 限定DNS（iOS 27以降・試験版） |
| iOS 27以降 | リワード温存版（10ドメイン） | `iOS27/Nagi-LimitedDNS-RewardSafe-iOS27.mobileconfig` | 凪 \| 限定DNS（リワード温存版・iOS 27以降） |
| iOS 14〜26の対応端末 | 通常版（24ドメイン） | `Nagi-LimitedDNS.mobileconfig` | 凪 \| 広告ドメイン限定DNS |
| iOS 14〜26の対応端末 | リワード温存版（10ドメイン） | `Nagi-LimitedDNS-RewardSafe.mobileconfig` | 凪 \| 広告ドメイン限定DNS（リワード温存版） |

新形式は、起動条件を定める `com.apple.activation.simple` と、暗号化DNSを指定する `com.apple.configuration.network.dns-settings` を `com.apple.declarations` にまとめました。[Activation.json](iOS27/Activation.json) と [DNSSettings.json](iOS27/DNSSettings.json)（リワード温存版は [Activation-RewardSafe.json](iOS27/Activation-RewardSafe.json) と [DNSSettings-RewardSafe.json](iOS27/DNSSettings-RewardSafe.json)）は中身をそのまま読める確認用ファイルです。インストール用のファイルは `.mobileconfig` だけです。

### 転送範囲と影響

- いずれも `https://dns.adguard-dns.com/dns-query` を使用します。[AdGuardの公開DNS](https://adguard-dns.io/ja/public-dns.html) への転送範囲は `SupplementalMatchDomains` に列挙したドメインとその配下に限定します。
  - **通常版（24ドメイン）**: `doubleclick.net`、`unityads.unity3d.com`、`applovin.com`、`admob.com`、`edge.ads.twitch.tv`、`yads.yahoo.co.jp` 等（終了済みの `ads.mopub.com` は削除し、`edge.ads.twitch.tv` を追加しています）。[24件の一覧](iOS27/DNSSettings.json) はアプリからの更新で変更されません。
  - **リワード温存版（10ドメイン）**: ゲームのリワード動画SDK（Unity Ads、AppLovin、Vungle、Chartboost、AdColony、Supersonic、maio、InMobi）およびバナーとリワードを同一ドメインで配信するGoogle AdMob系（`admob.com`、`doubleclick.net`、`pagead2.googlesyndication.com`、`adservice.google.com`）を除外し、主に国内ディスプレイ・トラッキング系と `edge.ads.twitch.tv`（[10件の一覧](iOS27/DNSSettings-RewardSafe.json)）のみを対象にします。
- 列挙したドメインは転送先を決める条件です。実際の判定はAdGuard側のフィルターと例外規則に従います。iOS 27用は `AllowFailover` を `false` に設定しているため、対象の照会に失敗した時には通常のDNSに自動で切り替わらず、対象サービスがつながらなくなる可能性があります。
- 提供元には対象ドメインと接続元IPアドレスが伝わり得ます。DNSは通常ページのパスや本文を含みません。[提供元のプライバシー方針](https://adguard-dns.io/ja/privacy.html) も確認してください。
- 通常版ではゲームの報酬広告、動画、ログイン等に影響する場合があります（報酬を残したい場合はリワード温存版を選ぶか、利用時のみプロファイルを外してください）。Safariの除外リストはDNSには効きません。利用アプリが独自の名前解決、VPN、IPアドレスへの直接接続を使う場合は効果が限られます。Twitch等の配信映像に本編と混ぜて埋め込まれる動画広告をDNSで識別・遮断することはできません。

### 手動で試す手順と戻し方

1. iPhoneの「設定 → 一般 → VPNとデバイス管理」で現在の設定を控えます。既存のプロファイルは削除しません。
2. 上の表で該当するファイルの内容を確認します。目的や内容に納得できる場合だけ、iPhoneで対象ファイルを開きます。表示や保存だけでは適用されません。第三者の署名サイトに送る必要はありません。
3. 「設定 → プロファイルがダウンロードされました」を開きます。表示名と内容が予定と違う場合、管理登録を要求された場合、OSが拒否した場合は中止してください。内容に同意する場合だけ手動でインストールします。
4. 「設定 → 一般 → VPNとデバイス管理」で状態を確認し、Wi-Fiとモバイル通信の各環境で普段のアプリ、ログイン、動画、報酬等を確認します。対象外のドメインに接続する一般的なDNSチェックサイトだけでは検証できません。
5. **解除は同じ画面で今回の「凪」のプロファイルだけを選び「プロファイルを削除」** します。元の設定を確認し、必要に応じて対象アプリを開き直します。Nagiアプリの削除だけでは、手動導入したDNSプロファイルは残ります。

Appleの [プロファイルの導入手順](https://support.apple.com/ja-jp/102400) ・ [削除の手順](https://support.apple.com/ja-jp/guide/iphone/iph6c493b19/ios) ・ [DNSの設定API](https://developer.apple.com/documentation/networkextension/dns-settings) ・ [ドメイン照合の仕様](https://developer.apple.com/documentation/devicemanagement/networkdnssettingsdnssettingsobject)

### 開発者向けの照合

このフォルダで以下を実行します。Python 3.9以降の標準機能だけを使い、端末設定の変更やネットワークアクセスは行いません。

~~~sh
python3 -B verify_profile.py
python3 -B verify_ios27.py
shasum -a 256 -c SHA256SUMS
(cd iOS27 && shasum -a 256 -c SHA256SUMS)
~~~

新旧の配布先・転送範囲、宣言の対応、意図しない追加設定の有無を検査します。ハッシュは誤変更の検出用です。配布者の本人確認には電子署名が必要です。`--build` は開発者が原本を再生成するオプションで、配布ファイルとチェックサムを上書きします。受け取ったファイルの検査時には付けません。
