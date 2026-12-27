# Rubyアプリ組込みとプロセス終了後の復旧

[English](RUBY_INTEGRATION.md) · [Quick Start](https://github.com/cuichangquan/ap2-mandate-verifier/blob/main/docs/QUICK_START.ja.md) · [受理契約](PAYMENT_ACCEPTANCE.md)

アプリの正本データ、条件付きCheckout、Payment、永続的な受理、元取引に結合したReceiptを
つなぐ入口です。実行ファイルは[`examples/ruby_integration.rb`](../examples/ruby_integration.rb)、
アプリ入力の構築は[`integration/inputs.rb`](../examples/integration/inputs.rb)です。
合成の登場者とSQLiteの模擬processorだけを使い、Rails・A2A・外部アカウント・実決済は不要です。
**組込みを理解するための実装例であり、本番の認証・認可backendではありません。**

## 1. Docker（1.6.0 baseline）または公開済み1.7.0 Gemで動かす

公開済み1.8.0のRuby 4.1で同梱CLIを使う際は任意driver `sqlite3 = 2.12.0`を厳密に指定します。Ruby 3.4／4.0は従来の2.10.2のままです。以下のDocker手順と実測結果は元の版を保持し、1.8.0の検証とは区別します。台帳schema・移行は変更しません。

最新安定版は[1.8.0](https://rubygems.org/gems/ap2_mandate_verifier/versions/1.8.0)です。新規導入では下記のGem installと版指定の両方を`1.8.0`に置き換え、Ruby 4.1ではSQLite installの`2.10.2`を`2.12.0`に置き換えてください。具体的なコマンドと実測出力は1.7.0 baselineとして保持します。1.8.0の[公開・検証証拠](https://github.com/cuichangquan/ap2-mandate-verifier/releases/tag/v1.8.0)を参照してください。

Docker導入済みが前提です。ホストへのRuby・SQLiteインストールは不要です。
新しいcheckoutから実行します：

```sh
git clone https://github.com/cuichangquan/ap2-mandate-verifier.git
cd ap2-mandate-verifier
docker build -f examples/integration/Dockerfile -t ap2-ruby-integration .
docker volume create ap2-ruby-integration-state
docker run --rm --network none -v ap2-ruby-integration-state:/state ap2-ruby-integration init /state/happy
docker run --rm --network none -v ap2-ruby-integration-state:/state ap2-ruby-integration run /state/happy success
docker run --rm --network none -v ap2-ruby-integration-state:/state ap2-ruby-integration inspect /state/happy
```

build時はRuby・依存を取得し、例の実行時はネットワークを無効にします。
imageはRuby 4.0.9、公開`ap2_mandate_verifier = 1.6.0`、任意driverの
`sqlite3 = 2.10.2`を使います。新しい実装例のsourceはこのcheckoutから取得し、
**公開済み1.6.0 Gem archiveには含まれていません**。実際のSDKの版と読込先も確認します：

```sh
docker run --rm --network none --entrypoint ruby ap2-ruby-integration -rap2_mandate_verifier -e 's = Gem.loaded_specs.fetch("ap2_mandate_verifier"); puts "gem=#{s.version}; path=#{s.full_gem_path}"'
```

SDKはインストール先のGemディレクトリを指す必要があり、リポジトリの`lib`ではありません。
公開Gemでの実行を確認する際は`-Ilib`や`RUBYLIB`を追加しないでください。
既存の`conditional_checkout.rb`、`payment.rb`、`payment_acceptance.rb`はGemだけで
取得できる例です。[Quick Start](https://github.com/cuichangquan/ap2-mandate-verifier/blob/main/docs/QUICK_START.ja.md)に同梱場所の確認手順があります。
新CLIと補助ファイルは**公開済み1.7.0**に同梱しています。
公開1.6.0のインストールだけでは新CLIを取得できません。上記Docker手順は意図的に
公開1.6.0＋リポジトリの実装例を維持しており、Gemだけの1.7.0実行とは別です。
[CLI導入時の1.6.1公開記録](POST_RELEASE_161.md)を参照してください。

既存の分離したRuby環境（MRI 3.4.12または4.0.9）へ、以下の公開版とSQLite driverを
版固定で導入します。SQLiteはSDKでは任意ですが、この永続化サンプルでは必要です。
同梱CLIの実行にリポジトリは不要です：

```sh
gem install ap2_mandate_verifier --version 1.7.0 --no-document
gem install sqlite3 --version 2.10.2 --no-document
AP2_GEM_DIR="$(ruby -e 'puts Gem::Specification.find_by_name("ap2_mandate_verifier", "1.7.0").full_gem_path')"
test -f "$AP2_GEM_DIR/examples/ruby_integration.rb"
ruby "$AP2_GEM_DIR/examples/ruby_integration.rb" init /tmp/ap2-integration-new
ruby "$AP2_GEM_DIR/examples/ruby_integration.rb" run /tmp/ap2-integration-new success
```

`test`は同梱確認であり、別sourceへfallbackするものではありません。新しい保存先を使い、
`init`を通すために既存状態を削除しないでください。リポジトリのsourceを重ねないでください。
以下は引き続きDocker／baseline経路を示します。Gemだけの1.7.0では同じsubcommandを
`ruby "$AP2_GEM_DIR/examples/ruby_integration.rb"`で呼び、永続的なローカル状態パスを指定します。

時計はすべて仮想です。初期epochは**1,800,000,000**で、実時計を使いません。
Mandate／challengeの期限は+60秒、遅延Receiptは独立した検証窓内の+120秒を使います。
翌年に実行しても通常例が突然期限切れになりません。本番では独立した現在の信頼時計へ差し替えます。

正常系では、最初の受理だけがTicketを返し、freshな`start`が模擬実行を1回許可します。
真正なSuccess Receiptを照合すると`receipt_success`になり、永続化した模擬実行数は**1**です。
これは実際の精算の証明ではありません。`inspect`は署名素材ではなく安全な要約を表示します。

各コマンドの仮想時刻は独立しています。`run`／`retry`は初期時刻、`recover`は+120秒を使い、
永続的な時計を進める構成ではありません。復旧後に示すretryも、有効期間内の再送をモデル化しています。
期限切れMandateの再受理を示すものではありません。実際に期限切れならlookup／reconcileを使い、
本番検証には現在の信頼できる時刻を渡してください。新CLIの検証対象はLinux Dockerです。
SDK自体の広いplatform検証は、このサンプルのnative Windows動作を保証しません。

## 2. 実際に終了し、別プロセスから復旧する

独立した合成シナリオごとに別ディレクトリを使います。`init`は既存ディレクトリを拒否します。
通常コマンドは既存の`app.json`、`acceptance.sqlite3`、`processor.sqlite3`が必要です。
ファイル消失を初期化で補いません。

```sh
docker run --rm --network none -v ap2-ruby-integration-state:/state ap2-ruby-integration init /state/crash
docker run --rm --network none -v ap2-ruby-integration-state:/state ap2-ruby-integration run /state/crash crash-after-charge
# 終了コード75が期待値。元のRubyプロセスはここで終了する。
docker run --rm --network none -v ap2-ruby-integration-state:/state ap2-ruby-integration recover /state/crash
docker run --rm --network none -v ap2-ruby-integration-state:/state ap2-ruby-integration inspect /state/crash
docker run --rm --network none -v ap2-ruby-integration-state:/state ap2-ruby-integration retry /state/crash
docker run --rm --network none -v ap2-ruby-integration-state:/state ap2-ruby-integration retry /state/crash resigned
docker run --rm --network none -v ap2-ruby-integration-state:/state ap2-ruby-integration inspect /state/crash
```

意図的な非zero終了の後にも復旧コマンドを実行します。`&&`で連結しないでください。
`docker run`ごとに別のRubyプロセスが起動し、named volumeは`--rm`でも残ります。
復旧前はSDKが`pending`で、模擬processorに実行1件と署名済み結果が残っています。
復旧は元のprocessor keyで照会し、元取引に結合したReceiptを検証して
`receipt_success`へ進みます。追加実行はありません。通常再送・再署名とも元のレコードを返し、
**新しいTicketは出ず**、模擬実行数は**1**のままです。
再署名は新しい業務occurrenceではなく、最初の署名原文を置き換えません。

既存の[`payment_acceptance.rb`](../examples/payment_acceptance.rb)は、
**同じRubyプロセス内**でStoreを開き直し、模擬結果をメモリに保持します。
小さなAPI例として有用ですが、プロセス終了・processor結果の永続化を示すものではありません。
復旧を組み込む際はこのCLIを先に読み、その後に既存例でAPIを比較してください。

## 3. アプリから渡す入力と保存対象

受信Mandateの自己申告から承認条件・正規注文・信頼鍵を作らないでください。
合成bootstrapが両者を用意するのは、例を単独実行可能にするためです。

| 入力 | 保持する主体／独立した取得元 | 保存・再確認するもの |
| --- | --- | --- |
| 承認・購入条件 | 認証済み購入者の同意／保護された承認backend | 候補、数量、金額、通貨、支払手段、正確なgrant。現在のactive／失効状態 |
| 正規注文 | 販売者の注文DB | tenant、buyer/account、注文ID・版、merchant、audience、正確なCheckout・期待総額。開始前の現在注文 |
| 現在の信頼鍵 | 保護されたissuer／Agent／merchant registry | identity、用途、鍵selector、公開鍵、active、期限、policy版。JWT headerから信頼を作らず現在registryを取得 |
| challenge | Hostのchallenge／nonceサービス | `InputBuilder.prepare`の保存記録、binding、nonce、audience、期限。fresh入力で`restore`し、本番では現在状態の原子的消費 |
| 期待するPayment | 承認済み注文と支払選択 | 金額、通貨、payee、instrument、Checkoutとの結合。受信Paymentとは独立して構築 |
| 安定した業務scope | 認証済みアプリworkflow | tenant・merchant・operation・approval・occurrence・orderの各ID。再送・再起動でも維持 |
| 最初の署名原文 | 最初に予約された試行 | 正確なCheckout／Open／Closed bytesとReceipt参照。復旧用に再生成しない |
| processorの識別・結果 | 受理レコードとprocessor | 最初のprocessor key、永続化した照会・結果。timeoutで別keyにしない |
| Receipt照合条件 | 保護された登録処理／processorとの契約 | 固定したissuer・公開鍵・payment ID、元Closed参照、独立した検証時間窓 |

`InputBuilder.prepare`でchallengeを保存します。検証・開始時には保護されたfixtureの正本を
読み直し、trustを選び、`restore`と`inputs`を呼び、完全なraw検証入力をSDKに渡します。
記録の復元や保存済みResult／Evidenceの読戻しは**現在の検証ではありません**。
coordinatorは再検証し、実アプリは現在の権限を正本で再確認し、nonce・注文状態を原子的に消費します。

専用ディレクトリ（0700）と`app.json`（0600）には合成秘密鍵、信頼入力、保存challenge、
最初の署名原文を保持します。2つのSQLiteファイルは受理台帳と模擬processor結果です。
一式を保護・保持し、commit・表示・ログ共有しないでください。
例は秘密鍵、再利用可能な署名原文、nonce、Ticketの値を表示しません。
本番ではsecret保管、アクセス制御、保持期限、暗号化、backup方針が別途必要です。

CLIは完了したコマンドごとにJSON要約を出力します。正常系の例（runtime情報は省略）：

```json
{"event":"finished","sdk_state":"receipt_success","ticket":false,"mock_dispatches":1,"receipt_authentic":true,"reported_outcome":"Success"}
```

`ticket`は有無のbooleanだけで、実行能力の値ではありません。
`sdk_version`、`sdk_load`、`ruby`、`fixture_clock`は実行環境を示します。Docker／公開版経路では
`1.6.0`、`installed_gem`、`4.0.9`、`1800000000`が期待値です。公開済み1.7.0の同梱例では
`sdk_version: 1.7.0`と実際に使用したRubyの版が出力されます。
クラッシュ出力には`simulated_process_exit: 75`が付きます。照会結果がなければ
`event: operator_reconciliation_required`、`result: unknown`となり、SDK状態は
`pending`のままの場合があります。この区別を再実行の許可にしないでください。

`Payment.present`は保存したPayment原文を提示用に復元するだけで、真正性の検証ではありません。
後続の完全な検証と、アプリ側の現在の実行判断が必要です。

## 4. 状態遷移と復旧判断

```text
保護された承認 + raw入力検証
  -> reserved（最初の呼出元にopaque Ticket）
       -> fresh start + fenced CAS -> processing（lookupはpending）
       |                               -> receipt_success
       |                               -> receipt_error
       |                               -> unknown -> 検証済み照合 -> receipt_success/error
       -> 現在入力が無効: 実行しない

再送・再署名・プロセス再起動 -> 元レコードをlookup。新Ticketなし
保存先の消失・破損 -> 停止。代替台帳を初期化しない
```

`reserved`・`processing`は内部phaseです。未完了レコードの後続lookup／再送は
`pending`を返します。freshな`start`を試せるのは元のopaque Ticketだけです。
クラッシュでその能力を失っても再発行されません。

各行について、上記Dockerコマンドのprefixを使い`init /state/NAME`、
`run /state/NAME SCENARIO`、その後`recover /state/NAME`と`inspect`を実行します。
1ディレクトリは保護された合成occurrenceの1件です。再送のための新しい権限を作る手段ではありません。

| SCENARIO | 期待する永続状態／模擬実行数 | 安全な次の判断 |
| --- | --- | --- |
| `success` | `receipt_success`／1 | 元の確定結果を読み、再送で再実行しない |
| `error` | `receipt_error`／1 | 真正なError通知。未課金の証明ではなく自動再決済しない |
| `pause-before-start` | 同一プロセスのreopenでTicketを保持し完了／1 | freshな現在入力で開始。クラッシュ復旧とは別 |
| `expired-before-start` | 開始なし／0。予約は未完了 | challenge／Mandate期限切れで停止。Ticket再発行・自動解放なし |
| `crash-before-start` | 終了75。`pending`／0 | 別プロセスは照会可能だがTicketを復元できない。運用照合へ |
| `crash-after-start` | 終了75。`pending`／0 | Receiptなし。模擬実行数0でもpendingを維持 |
| `crash-after-charge` | 終了75。`pending`／1、署名済みReceiptあり | `recover`で`receipt_success`／1へ。追加実行なし |
| `unknown` | `unknown`／1、Receiptなし | 復旧後もunknown。元keyで照会し、未解決なら運用判断 |
| `delayed` | `unknown`／1、後刻のReceiptあり | +120で`recover`。元のReceipt窓で検証して`receipt_success`／1へ |

観測した呼出数0、Receipt不在、時間経過、`pending`、`unknown`、真正なError Receiptを、
再決済や予約枠解放の許可にしません。模擬processorは効果と結果を1つのlocal transactionに
記録しますが、**実processorの分散exactly-onceを証明しません**。

## 5. 実アプリへ差し替える責務

1. 合成承認・鍵を、認証済み同意、保護された発行処理、現在のtrust registryに置き換えます。
   JSON注文を正本の注文サービスへ置き換え、受信フラグからgrantを登録しないでください。
2. 現在のgrant・注文・nonce・occurrence確認を、同じ正本transaction内の予約／開始CASへ
   統合します。fixtureのsnapshotや「別DBで確認後にCAS」では本番認可の原子性を証明できません。
3. 模擬processorを、冪等性・照会契約を確認したPSP adapterに置き換えます。
   元key・最初の署名原文を維持し、再利用可能な素材をログに出さず結果を保存します。
   固定時計を本番の信頼できる現在時計へ置き換えます。
4. 自動化するのは結果取得可能な場合の読取・照会と、認証した元取引への照合です。
   Receiptの署名、issuer、payment ID、元参照、検証時間窓を確認します。
   正しい署名でも別参照は拒否し、再署名した別原文へ古いReceiptを付け替えません。
5. Ticket消失、結果未取得、DB消失・破損、rollback、trust rotation、証拠の矛盾は運用担当へ
   引き継ぎます。dispatchを止め、PSPで元取引を照合し、明示的な業務復旧方針に従います。
   台帳削除や新IDの作成で復旧したことにしないでください。

**Mandateの検証成功、アプリの現在の実行許可、processorの実行有無、Receiptの真正性、
Receiptが報告する結果**を分けて判断します。Success通知だけでは精算を証明しません。
API・保存契約と永続化の限界は[Payment受理・復旧仕様](PAYMENT_ACCEPTANCE.md)を参照してください。

## 6. 他SDKのReceiptが照合できないとき

1.xの固定profileは、最終Closed SD-JWTの原文（末尾の `~` と開示情報を含む）を
ハッシュ化します。固定AP2 v0.2.0仕様は `sd_hash` と同じ方法を記載していますが、
公式Python SDKのprocessorサンプルは `MandateClient.get_closed_mandate_jwt(chain)`
が返す最終JWT部分だけをハッシュ化しています。
[Issue #405](https://github.com/google-agentic-commerce/AP2/issues/405) /
[PR #406](https://github.com/google-agentic-commerce/AP2/pull/406) はこの差を議論しています。
A2Aサンプルは署名JWTではなくモデルをDataPartで返し、署名付きMCPサンプルも
同じ参照値の計算を使います。本検証はissuer・ID・時刻を固定した合成署名claimsで
比較し、サンプル全体の直接利用を検証するものではありません。Errorはhelper比較の追加例で、
Successのみを返すサンプルそのものの出力ではありません。提案を採用済み仕様として扱わず、
Checkoutについても既存テストの拒否境界を維持します。

| 同じ合成issuer・鍵・時刻・payment ID・結果で比較 | Rubyで期待する結果 |
| --- | --- |
| 最終Closed SD-JWT全原文のSHA-256/base64url | 検証成功。報告されたSuccess／Errorを返す |
| 参照値だけ最終JWT部分のハッシュに変更 | 拒否。Success／Errorとして扱わない |
| 別の署名済みCheckout／Payment・payment IDの真正なReceipt | 自身の取引では検証成功、元取引では拒否 |

`receipt_reference_mismatch` は参照方式を特定する理由ではありません。
issuer・payment IDの不一致でも同じ理由になります。保護された最初の署名原文、
信頼するissuerと鍵、期待するpayment ID、検証時間窓を確認し、発行者に参照値の
計算方法を確認してください。Pythonの生成Receiptモデルは既定のシリアライズで
未使用のnull項目を含むこともあり、形状エラーと参照エラーを混同しないでください。

最初の原文の正規化・再署名や別方式の自動再試行による受理はしません。
Receiptで受け取ったIDではなく**保存済みの元processor key**で認証済みPSP照会を行い、
照会不能なら未確定のまま保持します。業務ログには署名原文・鍵・ID・ハッシュ・PSP応答を
そのまま出力しないでください。[診断](DIAGNOSTICS.ja.md)も参照してください。

### 手元で比較する

更新後のソースcheckoutで、固定依存（テスト用sqlite3 2.10.2を含む）と
対応Ruby 3.4.12／3.4.13または4.0.9／4.0.10を使用します。

```sh
out=$(mktemp -d)
PAYMENT_EXPORT="$out/ruby.json" ruby -Ilib test/payment_test.rb
ruby -Ilib test/ruby_integration_test.rb
```

Rubyテストは、署名付きのJWT部分ハッシュを**ローカルで再現**するもので、
Pythonサンプル実行ではありません。SDKのhelper自体も比較する場合は、公式AP2
v0.2.0 `b4587ac1d055888a73b4b21750973cffba961793` を `/official` にmountし、
その依存とjsonschemaを導入した隔離Python 3.11以降環境を使います。両コンテナに
一時合成出力を渡し、実行時通信は不要です。

```sh
# Python環境（リポジトリをmountし、公式SDKは/official）
PYTHONPATH=/official/code/sdk/python python test/payment_interop.py "$out/ruby.json" "$out/python.json"
# Ruby環境
ruby -Ilib test/payment_interop_driver.rb "$out/python.json"
```

Pythonは実SDKのhelperで参照値を計算し、新しい合成ES256鍵で署名し、
署名の妥当性も独立確認します。RubyはDirect・条件付き・別取引をCheckoutに
結び付けて検証し、4つのmode/outcomeで参照・null項目（単独およびサンプル参照との組合せ）・別取引の拒否を検査します。
外部processorサンプル全体の実行や実決済ではありません。終了後は一時fixtureを
削除してください。1.xの参照方式と実行時コードは変更していません。

通常Paymentは許可された支払い手段をtypeを含むオブジェクト全体で比較し、未知項目を
拒否します。同じIDでtypeが異なる署名済み入力と余分な項目をテストで確認します。
提案中の支払い手段拡張は先行受理しません。

## 7. 正しいSuccess通知でも実精算額は別に確認する

Payment Receiptスキーマには実際の精算額・通貨のフィールドがありません。
このソース例は、300 USD **最小通貨単位**（3 USD）の承認、真正なSuccess Receipt 1件、
独立した模擬PSP照会応答を使います。更新後checkoutから、公開Gem 1.7.0を
インストールしたクリーンなRuby 3.4／4.0環境で実行できます。

```sh
gem install ap2_mandate_verifier -v 1.7.0
ruby examples/integration/payment_receipt_settlement.rb
# インストール済みGemでなくソース本体を検証する場合
ruby -Ilib examples/integration/payment_receipt_settlement.rb
```

新規例は更新後ソースが必要です（既存公開Gemの同梱物には含まれません）。
Gem本体は公開1.7.0のまま使えます。既存の公開ガイドCIは1.6.0固定のままであり、
1.7.0は別途検証します。出力の `sdk_load`／`sdk_version` で
経路を確認できます。各行の `verified=true`、`payment_succeeded=true` は**同一の
真正なSuccess Receiptが報告する結果**であり、アプリ側の `app_settlement` は別です。

| 独立した模擬照会結果 | アプリの判断 |
| --- | --- |
| 元取引が精算済み、300 USD最小単位 | `match` |
| 元取引が精算済み、350 USDまたは300 EUR最小単位 | `mismatch` |
| 照会不能、別payment ID、処理中、金額が整数でない | `hold` |

期待金額・通貨は保護された承認済み注文から取得し、Receiptから推測しません。
模擬PSPの応答はその期待値から生成せず、独立した値として与えています。
不一致や保留で完了扱いにしたり再決済したりせず、元keyを再照会し運用判断に
引き継ぎます。実PSPへ接続せず、この例には決済実行処理もありません。

### ローカル検証記録（2026-12-26）

ベースmainは `231057907902489d5a3b06ef96a066c4dc28b4e0`。この変更後checkoutを
Linux arm64 Dockerで検証し、実行時通信を無効化しました。公式SDKは上記固定sourceと
Python 3.11.2、cryptography 46.0.5、jwcrypto 1.5.6、pydantic 2.12.5、
sd-jwt 0.10.4、jsonschema 4.26.0を使用しました。関連する上流ファイルはAP2 main
`e1ea56db72a6385bce3e5c1112b3a56ce60acb43`と同一の内容です（ソース照合）。
公開Gem 1.7.0は208,384 bytes、SHA-256
`2a3da0706313fd6ef6bf05dd0aed2f05899a5690b42568b3ebd814b41ad17140` と一致し、
固定Ruby依存を使うクリーンなコンテナへ別途インストールしました。

| Ruby | 使用経路 | Payment | Integration | 実SDK相互運用driver | 精算照合例 |
| --- | --- | --- | --- | --- | --- |
| 3.4.13 | ソース | PASS 179確認 | PASS 456確認、94プロセス | PASS | PASS 7行 |
| 4.0.10 | ソース | PASS 179確認 | PASS 456確認、94プロセス | PASS | PASS 7行 |
| 3.4.13 | 公開1.7.0 | PASS 179確認 | PASS 537確認、94プロセス | PASS | PASS 7行 |
| 4.0.10 | 公開1.7.0 | PASS 179確認 | PASS 537確認、94プロセス | PASS | PASS 7行 |

各Python laneはRubyソースのexportから署名済みfixtureを生成しました。
各Ruby版のソース経路と公開Gem経路は同じPython出力を検証しています。
正常な参照とmode/outcomeの4組は受理し、20件の負例（各組5件）は期待する
診断分類で拒否し、結果を返しません。別取引は自身の文脈でのみ受理されます。
この記録時点では、Python相互運用scriptを実行していなかったCIとは別の
ローカル検証です。
実PSP・実Issuerとの接続は行っていません。今回の結果によりGemの再公開や
互換性fallbackは必要ありません。


### 公式SDK相互運用の継続CI

対象となる製品PRでは、既存のMerchant source and package workflowのLinux amd64
Ruby 3.4.13／4.0.10ソースjobごとに、固定した公式AP2 SDKを実際に実行します。
検証専用Docker imageは既存のRuby CI imageとPython 3.11.18（bookworm）を
組み合わせます。SDKは上記のAP2 v0.2.0コミットをdetach checkoutし、読み込む
Python依存は `.github/interop-python-requirements.lock` でバージョンとwheelの
ハッシュを固定し、合致する公開PyPI wheelだけを導入します（上流全体のlockや非公開
registryの再現ではなく、実行対象のsubset）。

`scripts/check_official_interop.sh` は既存のmerchant、buyer、条件付き・複数商品・
選択的開示Checkout/Payment、PISP／日付制約、継続・長期支払い、Direct／条件付き
Paymentテストを実行します。上記の参照計算・model shapeの意図的な差異も、真正な
署名付き正常対照と拒否例で確認します。Dockerでは実行時ネットワークを無効にし、
ソースとSDKを読み取り専用でmountし、リソースを制限します。実Issuer、PSP、決済は
対象外です。検証失敗・依存不一致はjob失敗とし、互換性fallbackはありません。
今回の継続CIは**ソース経路**で、既存の候補Gemインストールと公開Gemのjobは別です。
上記の2026-12-26公開1.7.0のローカル検証記録とは区別します。

Dockerで再現する手順は[英語版の手順](RUBY_INTEGRATION.md#continuous-official-sdk-regression)
を参照してください。Ruby版ごとに同じ固定SDKを使い、完了後は今回作成した一時
checkoutとテスト用imageタグだけを片付けてください。

### 公開済み1.7.1：実行期限

条件付き／選択的Paymentでは、返された実行期限に検証済みPayment proofの
鮮度期限も含めます。開始時には従来どおり現在の全入力を再検証します。
Direct／LongおよびReceipt照合の契約は変わりません。上記の公開Gem検証記録は
各記録の実配布物に関する履歴です。1.7.1は公開前にRuby 3.4.13／4.0.10で同一候補を検証し、公開後の取得で217,600バイトとSHA-256 `f38ae84d187ace432dacb2427f4d32e685230ad659070b2c7b8103b1808d6714`の一致を確認しました。[CI](https://github.com/cuichangquan/ap2-mandate-verifier/actions/runs/52092025906/attempts/2)・[Release](https://github.com/cuichangquan/ap2-mandate-verifier/releases/tag/v1.7.1)を参照してください。公開Gemネイティブ検証は引き続き1.6.0が対象で、実Issuer・実決済processorとの接続は未検証です。
