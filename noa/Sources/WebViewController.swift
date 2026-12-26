import UIKit
import WebKit

/// muse.ai を表示するだけの最小ラッパー。
/// - WebView は1つだけ保持し、前面復帰では再読込しない
/// - ログイン状態は WKWebsiteDataStore.default() に保持
/// - 軽量モード（既定ON）: CSS注入でアニメーション/ぼかし/影を抑える
final class WebViewController: UIViewController {
    private static let homeURL = URL(string: "https://muse.ai")!
    private static let lightModeKey = "noa.lightMode"

    private var webView: WKWebView!
    private let progressView = UIProgressView(progressViewStyle: .bar)
    /// 右端中央の小さなタブ。タップでメニュー、上下ドラッグで移動。
    /// 送信ボタンや入力欄（画面下部）と重ならない位置が既定。
    private let edgeTab = UIButton(type: .custom)
    private var edgeTabCenterY: NSLayoutConstraint!
    private var fadeTimer: Timer?
    private var dragStartConstant: CGFloat = 0
    private static let tabOffsetKey = "noa.edgeTabOffsetY"
    private var progressObservation: NSKeyValueObservation?
    private var popupController: PopupViewController?
    private var backgroundedAt: Date?

    private var lightMode: Bool {
        get {
            if UserDefaults.standard.object(forKey: Self.lightModeKey) == nil { return true }
            return UserDefaults.standard.bool(forKey: Self.lightModeKey)
        }
        set { UserDefaults.standard.set(newValue, forKey: Self.lightModeKey) }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground

        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.preferences.javaScriptCanOpenWindowsAutomatically = true
        config.preferences.isElementFullscreenEnabled = true
        config.preferences.isFraudulentWebsiteWarningEnabled = true
        config.userContentController.addUserScript(lightModeScript(enabled: lightMode))

        webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        // safe area の帯（ステータスバー/ホームインジケータ）と色を揃える
        webView.backgroundColor = .systemBackground
        webView.scrollView.backgroundColor = .systemBackground
        webView.underPageBackgroundColor = .systemBackground
        webView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(webView)

        let refresh = UIRefreshControl()
        refresh.addTarget(self, action: #selector(pullToRefresh), for: .valueChanged)
        webView.scrollView.refreshControl = refresh

        progressView.translatesAutoresizingMaskIntoConstraints = false
        progressView.trackTintColor = .clear
        view.addSubview(progressView)

        setupEdgeTab()

        // Webコンテンツは safe area の内側だけに置く。ステータスバーや
        // ホームインジケータとWeb側ヘッダー/タブバーが重ならないようにする。
        let safe = view.safeAreaLayoutGuide
        edgeTabCenterY = edgeTab.centerYAnchor.constraint(
            equalTo: safe.centerYAnchor,
            constant: CGFloat(UserDefaults.standard.double(forKey: Self.tabOffsetKey)))
        NSLayoutConstraint.activate([
            webView.topAnchor.constraint(equalTo: safe.topAnchor),
            webView.leadingAnchor.constraint(equalTo: safe.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: safe.trailingAnchor),
            webView.bottomAnchor.constraint(equalTo: safe.bottomAnchor),
            progressView.topAnchor.constraint(equalTo: safe.topAnchor),
            progressView.leadingAnchor.constraint(equalTo: safe.leadingAnchor),
            progressView.trailingAnchor.constraint(equalTo: safe.trailingAnchor),
            progressView.heightAnchor.constraint(equalToConstant: 2),
            edgeTab.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            edgeTab.widthAnchor.constraint(equalToConstant: 44),
            edgeTab.heightAnchor.constraint(equalToConstant: 64),
            edgeTabCenterY,
        ])
        scheduleFade()

        progressObservation = webView.observe(\.estimatedProgress, options: [.new]) { [weak self] webView, _ in
            guard let self else { return }
            let value = Float(webView.estimatedProgress)
            self.progressView.setProgress(value, animated: true)
            self.progressView.isHidden = value >= 1.0 || value == 0
        }

        // コールド起動では古いHTMLシェルを掴まないよう、キャッシュを
        // サーバへ再検証してから使う（静的アセットのキャッシュは活かす）
        webView.load(homeRequest())

        NotificationCenter.default.addObserver(
            self, selector: #selector(appDidEnterBackground),
            name: UIApplication.didEnterBackgroundNotification, object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(appWillEnterForeground),
            name: UIApplication.willEnterForegroundNotification, object: nil)
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    private func homeRequest() -> URLRequest {
        var request = URLRequest(url: Self.homeURL)
        request.cachePolicy = .reloadRevalidatingCacheData
        request.timeoutInterval = 30
        return request
    }

    // MARK: - 鮮度対策（古い会話のまま固まらないように）

    @objc private func appDidEnterBackground() {
        backgroundedAt = Date()
    }

    @objc private func appWillEnterForeground() {
        guard let webView, !webView.isLoading, popupController == nil,
              presentedViewController == nil else { return }
        // まず再読込なしで、Web側に復帰/再接続のきっかけだけ渡す
        webView.evaluateJavaScript(
            "document.dispatchEvent(new Event('visibilitychange'));" +
            "window.dispatchEvent(new Event('online'));" +
            "window.dispatchEvent(new Event('focus'));",
            completionHandler: nil)
        // 長時間バックグラウンドにいた場合だけ、入力中でなければ再検証リロード。
        // 短時間の復帰では何もしないので、スクロール位置や入力は壊れない。
        guard let since = backgroundedAt,
              Date().timeIntervalSince(since) >= 15 * 60 else { return }
        backgroundedAt = nil
        let check = """
        (function(){
          var ae = document.activeElement;
          if(!ae) return false;
          var editable = ae.tagName === 'INPUT' || ae.tagName === 'TEXTAREA' ||
                         ae.tagName === 'SELECT' || ae.isContentEditable;
          return editable;
        })()
        """
        webView.evaluateJavaScript(check) { [weak self] result, _ in
            guard let self, (result as? Bool) != true else { return }
            // 同じページを再検証リロード（ホームへ飛ばさない）
            var request = URLRequest(url: self.webView.url ?? Self.homeURL)
            request.cachePolicy = .reloadRevalidatingCacheData
            self.webView.load(request)
        }
    }

    // MARK: - 軽量モード

    private func lightModeScript(enabled: Bool) -> WKUserScript {
        let css = """
        *{animation-duration:0.01ms!important;animation-iteration-count:1!important;\
        transition-duration:0.01ms!important;scroll-behavior:auto!important;\
        backdrop-filter:none!important;-webkit-backdrop-filter:none!important;\
        box-shadow:none!important;text-shadow:none!important;will-change:auto!important}
        """
        let source = """
        (function(){
          var css = \(css.debugDescription);
          var state = \(enabled ? "true" : "false");
          function apply(on){
            state = on;
            var el = document.getElementById('noa-light-mode');
            if(on){
              if(!el){
                el = document.createElement('style');
                el.id = 'noa-light-mode';
                el.textContent = css;
                (document.head || document.documentElement).appendChild(el);
              }
            } else if(el){ el.remove(); }
          }
          window.__noaSetLight = apply;
          apply(state);
          document.addEventListener('DOMContentLoaded', function(){ apply(state); });
        })();
        """
        return WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: false)
    }

    private func applyLightMode() {
        webView.evaluateJavaScript("window.__noaSetLight && window.__noaSetLight(\(lightMode))",
                                   completionHandler: nil)
    }

    // MARK: - 右端タブ / メニュー

    private func setupEdgeTab() {
        edgeTab.backgroundColor = .clear
        edgeTab.accessibilityLabel = "メニュー。上下にドラッグで移動できます"
        edgeTab.translatesAutoresizingMaskIntoConstraints = false
        // 見た目は幅20の半透明ピル、タップ判定はボタン全体の44x64
        let pill = UIView()
        pill.isUserInteractionEnabled = false
        pill.backgroundColor = UIColor.secondarySystemBackground.withAlphaComponent(0.88)
        pill.layer.cornerRadius = 10
        pill.layer.maskedCorners = [.layerMinXMinYCorner, .layerMinXMaxYCorner]
        pill.translatesAutoresizingMaskIntoConstraints = false
        edgeTab.addSubview(pill)
        let dots = UILabel()
        dots.text = "⋮"
        dots.font = .systemFont(ofSize: 20, weight: .semibold)
        dots.textColor = .secondaryLabel
        dots.textAlignment = .center
        dots.isUserInteractionEnabled = false
        dots.translatesAutoresizingMaskIntoConstraints = false
        pill.addSubview(dots)
        NSLayoutConstraint.activate([
            pill.trailingAnchor.constraint(equalTo: edgeTab.trailingAnchor),
            pill.centerYAnchor.constraint(equalTo: edgeTab.centerYAnchor),
            pill.widthAnchor.constraint(equalToConstant: 20),
            pill.heightAnchor.constraint(equalToConstant: 56),
            dots.centerXAnchor.constraint(equalTo: pill.centerXAnchor),
            dots.centerYAnchor.constraint(equalTo: pill.centerYAnchor),
        ])
        edgeTab.addTarget(self, action: #selector(edgeTabTapped), for: .touchUpInside)
        edgeTab.addGestureRecognizer(
            UIPanGestureRecognizer(target: self, action: #selector(edgeTabPanned(_:))))
        view.addSubview(edgeTab)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        // 回転などで safe area が変わったらタブを範囲内に戻す
        guard edgeTabCenterY != nil else { return }
        let clamped = clampedTabOffset(edgeTabCenterY.constant)
        if clamped != edgeTabCenterY.constant { edgeTabCenterY.constant = clamped }
    }

    private func clampedTabOffset(_ offset: CGFloat) -> CGFloat {
        let limit = max(0, view.safeAreaLayoutGuide.layoutFrame.height / 2 - 44)
        return min(max(offset, -limit), limit)
    }

    @objc private func edgeTabPanned(_ gesture: UIPanGestureRecognizer) {
        switch gesture.state {
        case .began:
            dragStartConstant = edgeTabCenterY.constant
            wakeTab()
        case .changed:
            edgeTabCenterY.constant = clampedTabOffset(
                dragStartConstant + gesture.translation(in: view).y)
        case .ended, .cancelled:
            UserDefaults.standard.set(Double(edgeTabCenterY.constant),
                                      forKey: Self.tabOffsetKey)
            scheduleFade()
        default:
            break
        }
    }

    private func wakeTab() {
        fadeTimer?.invalidate()
        UIView.animate(withDuration: 0.15) { self.edgeTab.alpha = 1 }
    }

    private func scheduleFade() {
        fadeTimer?.invalidate()
        fadeTimer = Timer.scheduledTimer(withTimeInterval: 3.5, repeats: false) { [weak self] _ in
            UIView.animate(withDuration: 0.4) { self?.edgeTab.alpha = 0.45 }
        }
    }

    @objc private func edgeTabTapped() {
        wakeTab()
        showMenu()
        scheduleFade()
    }

    private func showMenu() {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"
        let lightTitle = lightMode ? "軽量モード: ON（タップでOFF）" : "軽量モード: OFF（タップでON）"
        let sheet = UIAlertController(title: "ノア \(version) (\(build))",
                                      message: nil, preferredStyle: .actionSheet)
        sheet.addAction(UIAlertAction(title: "ホームへ戻る", style: .default) { [weak self] _ in
            if let self { self.webView.load(self.homeRequest()) }
        })
        sheet.addAction(UIAlertAction(title: "再読込", style: .default) { [weak self] _ in
            self?.webView.reloadFromOrigin()
        })
        sheet.addAction(UIAlertAction(title: "戻る", style: .default) { [weak self] _ in
            if self?.webView.canGoBack == true { self?.webView.goBack() }
        })
        sheet.addAction(UIAlertAction(title: "進む", style: .default) { [weak self] _ in
            if self?.webView.canGoForward == true { self?.webView.goForward() }
        })
        sheet.addAction(UIAlertAction(title: lightTitle, style: .default) { [weak self] _ in
            guard let self else { return }
            self.lightMode.toggle()
            self.applyLightMode()
        })
        sheet.addAction(UIAlertAction(title: "Safariで開く", style: .default) { [weak self] _ in
            if let url = self?.webView.url { UIApplication.shared.open(url) }
        })
        sheet.addAction(UIAlertAction(title: "キャッシュ削除（ログイン保持）",
                                      style: .default) { [weak self] _ in
            self?.clearCacheKeepingLogin()
        })
        sheet.addAction(UIAlertAction(title: "全データ削除（ログアウト）",
                                      style: .destructive) { [weak self] _ in
            self?.confirmClearAll()
        })
        sheet.addAction(UIAlertAction(title: "キャンセル", style: .cancel))
        if let popover = sheet.popoverPresentationController {
            popover.sourceView = edgeTab
            popover.sourceRect = edgeTab.bounds
        }
        present(sheet, animated: true)
    }

    private func clearCacheKeepingLogin() {
        let types: Set<String> = [
            WKWebsiteDataTypeDiskCache,
            WKWebsiteDataTypeMemoryCache,
            WKWebsiteDataTypeOfflineWebApplicationCache,
        ]
        WKWebsiteDataStore.default().removeData(ofTypes: types, modifiedSince: .distantPast) { [weak self] in
            self?.webView.reload()
        }
    }

    private func confirmClearAll() {
        let alert = UIAlertController(
            title: "全データを削除しますか？",
            message: "Cookieや保存データが消え、ログアウト状態になります。",
            preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "キャンセル", style: .cancel))
        alert.addAction(UIAlertAction(title: "削除する", style: .destructive) { [weak self] _ in
            WKWebsiteDataStore.default().removeData(
                ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(),
                modifiedSince: .distantPast) {
                if let self { self.webView.load(self.homeRequest()) }
            }
        })
        present(alert, animated: true)
    }

    @objc private func pullToRefresh() {
        webView.reloadFromOrigin()
    }

    fileprivate func topViewController() -> UIViewController {
        var top: UIViewController = self
        while let presented = top.presentedViewController { top = presented }
        return top
    }
}

// MARK: - 遷移ポリシー

extension WebViewController: WKNavigationDelegate {
    /// アプリ内で開くホスト（muse.ai 本体とログイン系）。それ以外のリンクはSafariへ。
    fileprivate func isInAppHost(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased() else { return false }
        let suffixes = ["muse.ai", "meta.com", "facebook.com", "instagram.com", "threads.net"]
        if suffixes.contains(where: { host == $0 || host.hasSuffix("." + $0) }) { return true }
        let exact = ["accounts.google.com", "appleid.apple.com",
                     "login.microsoftonline.com", "login.live.com", "github.com"]
        return exact.contains(host)
    }

    func webView(_ webView: WKWebView,
                 decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = navigationAction.request.url else {
            decisionHandler(.allow)
            return
        }
        let scheme = url.scheme?.lowercased() ?? ""
        if !["http", "https", "about", "blob", "data", "javascript"].contains(scheme) {
            // tel: / mailto: / itms-apps: などは外部アプリへ
            UIApplication.shared.open(url)
            decisionHandler(.cancel)
            return
        }
        if navigationAction.shouldPerformDownload {
            decisionHandler(.download)
            return
        }
        // iframe（スペース内の埋め込み等）はそのまま許可
        if let frame = navigationAction.targetFrame, !frame.isMainFrame {
            decisionHandler(.allow)
            return
        }
        // 外部サイトへのリンクタップだけSafariへ。リダイレクトやフォーム送信はアプリ内
        if navigationAction.navigationType == .linkActivated,
           (scheme == "http" || scheme == "https"),
           !isInAppHost(url) {
            UIApplication.shared.open(url)
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView,
                 decidePolicyFor navigationResponse: WKNavigationResponse,
                 decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        if !navigationResponse.canShowMIMEType {
            decisionHandler(.download)
            return
        }
        if let http = navigationResponse.response as? HTTPURLResponse,
           let disposition = http.value(forHTTPHeaderField: "Content-Disposition"),
           disposition.lowercased().contains("attachment") {
            decisionHandler(.download)
            return
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        download.delegate = self
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        download.delegate = self
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        webView.scrollView.refreshControl?.endRefreshing()
        if webView == self.webView { applyLightMode() }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        webView.scrollView.refreshControl?.endRefreshing()
    }

    func webView(_ webView: WKWebView,
                 didFailProvisionalNavigation navigation: WKNavigation!,
                 withError error: Error) {
        webView.scrollView.refreshControl?.endRefreshing()
        let nsError = error as NSError
        // キャンセルやダウンロード開始に伴う中断は無視
        if nsError.code == NSURLErrorCancelled { return }
        if nsError.domain == "WebKitErrorDomain" && nsError.code == 102 { return }
        let alert = UIAlertController(
            title: "読み込めませんでした",
            message: error.localizedDescription,
            preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "再試行", style: .default) { _ in webView.reload() })
        alert.addAction(UIAlertAction(title: "閉じる", style: .cancel))
        topViewController().present(alert, animated: true)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        webView.reload()
    }
}

// MARK: - ダウンロード

extension WebViewController: WKDownloadDelegate {
    func download(_ download: WKDownload,
                  decideDestinationUsing response: URLResponse,
                  suggestedFilename: String,
                  completionHandler: @escaping (URL?) -> Void) {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        var destination = docs.appendingPathComponent(suggestedFilename)
        var counter = 1
        while FileManager.default.fileExists(atPath: destination.path) {
            let ext = destination.pathExtension
            let base = destination.deletingPathExtension().lastPathComponent
            let name = ext.isEmpty ? "\(base)-\(counter)" : "\(base)-\(counter).\(ext)"
            destination = docs.appendingPathComponent(name)
            counter += 1
        }
        completionHandler(destination)
    }

    func downloadDidFinish(_ download: WKDownload) {
        guard let url = download.progress.fileURL else { return }
        let sheet = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        if let popover = sheet.popoverPresentationController {
            popover.sourceView = edgeTab
            popover.sourceRect = edgeTab.bounds
        }
        topViewController().present(sheet, animated: true)
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        let alert = UIAlertController(
            title: "ダウンロードに失敗しました",
            message: error.localizedDescription,
            preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "閉じる", style: .cancel))
        topViewController().present(alert, animated: true)
    }
}

// MARK: - ポップアップ / JSダイアログ / メディア許可

extension WebViewController: WKUIDelegate {
    func webView(_ webView: WKWebView,
                 createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction,
                 windowFeatures: WKWindowFeatures) -> WKWebView? {
        guard let url = navigationAction.request.url else { return nil }
        // 外部リンクの新規タブはSafariへ。ログイン/スペース系ポップアップは
        // 同じ設定（Cookie共有）のモーダルWebViewで開き、window.closeで閉じる
        if (url.scheme == "http" || url.scheme == "https"), !isInAppHost(url),
           navigationAction.navigationType == .linkActivated {
            UIApplication.shared.open(url)
            return nil
        }
        let popup = PopupViewController(configuration: configuration, delegate: self)
        popupController = popup
        topViewController().present(popup, animated: true)
        // 返したWebViewへシステムがリクエストを読み込む
        return popup.webView
    }

    func webViewDidClose(_ webView: WKWebView) {
        if let popup = popupController, popup.webView == webView {
            popup.dismiss(animated: true)
            popupController = nil
        }
    }

    func webView(_ webView: WKWebView,
                 requestMediaCapturePermissionFor origin: WKSecurityOrigin,
                 initiatedByFrame frame: WKFrameInfo,
                 type: WKMediaCaptureType,
                 decisionHandler: @escaping (WKPermissionDecision) -> Void) {
        // システムの許可ダイアログ（Info.plistの用途説明）が別途出る
        decisionHandler(.grant)
    }

    func webView(_ webView: WKWebView,
                 runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping () -> Void) {
        let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler() })
        topViewController().present(alert, animated: true)
    }

    func webView(_ webView: WKWebView,
                 runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping (Bool) -> Void) {
        let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "キャンセル", style: .cancel) { _ in completionHandler(false) })
        alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler(true) })
        topViewController().present(alert, animated: true)
    }

    func webView(_ webView: WKWebView,
                 runJavaScriptTextInputPanelWithPrompt prompt: String,
                 defaultText: String?,
                 initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping (String?) -> Void) {
        let alert = UIAlertController(title: nil, message: prompt, preferredStyle: .alert)
        alert.addTextField { $0.text = defaultText }
        alert.addAction(UIAlertAction(title: "キャンセル", style: .cancel) { _ in completionHandler(nil) })
        alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in
            completionHandler(alert.textFields?.first?.text)
        })
        topViewController().present(alert, animated: true)
    }
}

/// window.open 用のモーダル。閉じたら破棄されるので常駐メモリは増えない。
final class PopupViewController: UIViewController {
    let webView: WKWebView

    init(configuration: WKWebViewConfiguration, delegate: WebViewController) {
        webView = WKWebView(frame: .zero, configuration: configuration)
        super.init(nibName: nil, bundle: nil)
        webView.navigationDelegate = delegate
        webView.uiDelegate = delegate
        modalPresentationStyle = .pageSheet
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        webView.backgroundColor = .systemBackground
        webView.scrollView.backgroundColor = .systemBackground
        webView.underPageBackgroundColor = .systemBackground
        webView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(webView)

        let close = UIButton(type: .system)
        close.setImage(UIImage(systemName: "xmark.circle.fill"), for: .normal)
        close.tintColor = .white
        close.backgroundColor = UIColor.black.withAlphaComponent(0.35)
        close.layer.cornerRadius = 18
        close.accessibilityLabel = "閉じる"
        close.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
        close.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(close)

        NSLayoutConstraint.activate([
            webView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            webView.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            webView.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
            close.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 8),
            close.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -8),
            close.widthAnchor.constraint(equalToConstant: 36),
            close.heightAnchor.constraint(equalToConstant: 36),
        ])
    }

    func load(_ request: URLRequest) {
        webView.load(request)
    }

    @objc private func closeTapped() {
        dismiss(animated: true)
    }
}
