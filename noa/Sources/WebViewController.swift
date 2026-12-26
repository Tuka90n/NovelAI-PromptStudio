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
    private let menuButton = UIButton(type: .system)
    private var progressObservation: NSKeyValueObservation?
    private var popupController: PopupViewController?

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
        webView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(webView)

        let refresh = UIRefreshControl()
        refresh.addTarget(self, action: #selector(pullToRefresh), for: .valueChanged)
        webView.scrollView.refreshControl = refresh

        progressView.translatesAutoresizingMaskIntoConstraints = false
        progressView.trackTintColor = .clear
        view.addSubview(progressView)

        menuButton.setImage(UIImage(systemName: "ellipsis.circle.fill"), for: .normal)
        menuButton.tintColor = .white
        menuButton.backgroundColor = UIColor.black.withAlphaComponent(0.35)
        menuButton.layer.cornerRadius = 18
        menuButton.accessibilityLabel = "メニュー"
        menuButton.showsMenuAsPrimaryAction = true
        menuButton.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(menuButton)
        updateMenu()

        NSLayoutConstraint.activate([
            webView.topAnchor.constraint(equalTo: view.topAnchor),
            webView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            webView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            progressView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            progressView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            progressView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            progressView.heightAnchor.constraint(equalToConstant: 2),
            menuButton.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -8),
            menuButton.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -96),
            menuButton.widthAnchor.constraint(equalToConstant: 36),
            menuButton.heightAnchor.constraint(equalToConstant: 36),
        ])

        progressObservation = webView.observe(\.estimatedProgress, options: [.new]) { [weak self] webView, _ in
            guard let self else { return }
            let value = Float(webView.estimatedProgress)
            self.progressView.setProgress(value, animated: true)
            self.progressView.isHidden = value >= 1.0 || value == 0
        }

        webView.load(URLRequest(url: Self.homeURL))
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

    // MARK: - メニュー

    private func updateMenu() {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"
        let lightTitle = lightMode ? "軽量モード: ON（タップでOFF）" : "軽量モード: OFF（タップでON）"
        menuButton.menu = UIMenu(children: [
            UIAction(title: "ホームへ戻る", image: UIImage(systemName: "house")) { [weak self] _ in
                self?.webView.load(URLRequest(url: Self.homeURL))
            },
            UIAction(title: "再読込", image: UIImage(systemName: "arrow.clockwise")) { [weak self] _ in
                self?.webView.reload()
            },
            UIAction(title: "戻る", image: UIImage(systemName: "chevron.backward")) { [weak self] _ in
                if self?.webView.canGoBack == true { self?.webView.goBack() }
            },
            UIAction(title: "進む", image: UIImage(systemName: "chevron.forward")) { [weak self] _ in
                if self?.webView.canGoForward == true { self?.webView.goForward() }
            },
            UIAction(title: lightTitle, image: UIImage(systemName: "feather")) { [weak self] _ in
                guard let self else { return }
                self.lightMode.toggle()
                self.applyLightMode()
                self.updateMenu()
            },
            UIAction(title: "Safariで開く", image: UIImage(systemName: "safari")) { [weak self] _ in
                if let url = self?.webView.url { UIApplication.shared.open(url) }
            },
            UIAction(title: "キャッシュ削除（ログイン保持）",
                     image: UIImage(systemName: "trash")) { [weak self] _ in
                self?.clearCacheKeepingLogin()
            },
            UIAction(title: "全データ削除（ログアウト）",
                     image: UIImage(systemName: "exclamationmark.triangle"),
                     attributes: .destructive) { [weak self] _ in
                self?.confirmClearAll()
            },
            UIAction(title: "ノア \(version) (\(build))", attributes: .disabled) { _ in },
        ])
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
                self?.webView.load(URLRequest(url: Self.homeURL))
            }
        })
        present(alert, animated: true)
    }

    @objc private func pullToRefresh() {
        webView.reload()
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
        if navigationResponse.shouldPerformDownload || !navigationResponse.canShowMIMEType {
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
            popover.sourceView = menuButton
            popover.sourceRect = menuButton.bounds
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
            webView.topAnchor.constraint(equalTo: view.topAnchor),
            webView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            webView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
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
