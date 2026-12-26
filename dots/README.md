# Dotsラッパー (DotsWrapper) iOS 17

chatgpt.com/dots をデスクトップ表示で開く軽量ラッパーアプリ。
iOS/iPadOS 17.0以上、ユニバーサル。TrollStore専用機能・private entitlement は
使わない通常IPA（未署名）。インストールには ESign / AltStore 等での署名が必要。

DotsはモバイルWeb非対応で、そのまま開くと「アプリを取ってね」画面になるため、
Mac Safari相当のUser-Agent＋デスクトップ幅（1180px）viewportを既定ONにしている。

- デスクトップ表示ON/OFFはホイールメニューから切替（切替時に再読込）。
  ピンチズーム可能、「その他」からズームリセット
- WKWebView 1つだけを保持し、前面復帰で再読込しない。ログイン状態は保持
- Webコンテンツは safe area の内側に配置。上下左右の帯はページ色に寄せる
- ログイン等のポップアップはモーダルWebViewで開く。外部リンクは Safari
- iframeに microphone/camera/autoplay の allow を付与する
  （親ページ側のPermissions-Policyで塞がれている場合マイクは開けられない）
- 軽量モード（既定ON）: CSS注入でアニメーション/ぼかし/影を抑える
- メニュー: 右端の細いタブを長押しすると丸いアイコンのホイールが開く。
  指を滑らせて選び、離すと実行。中心で離すとキャンセル
- 複数行入力欄では改行キーで送信せず改行する（既定ON、「その他」で切替）

公式アプリではありません。個人利用向けの非公式クライアントです。
OpenAIのログインやCloudflareチェックがWKWebViewで通るかは実機未検証です。
