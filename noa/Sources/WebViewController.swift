import UIKit
import WebKit

/// muse.ai を表示するだけの最小ラッパー。
/// - WebView は1つだけ保持し、前面復帰では再読込しない
/// - ログイン状態は WKWebsiteDataStore.default() に保持
/// - 軽量モード（既定ON）: CSS注入でアニメーション/ぼかし/影を抑える
/// - メニューは右端の細いタブを長押し→ホイールで選んで離すと実行
final class WebViewController: UIViewController {
    private static let homeURL = URL(string: "https://muse.ai")!
    private static let lightModeKey = "noa.lightMode"
    private static let enterNewlineKey = "noa.enterNewline"
    private static let shiftPillKey = "noa.shiftActivityPill"

    private var webView: WKWebView!
    private let progressView = UIProgressView(progressViewStyle: .bar)
    /// 右端中央の細いタブ。長押しでホイールメニュー、上下ドラッグで移動。
    /// タップだけでは何も起きない（誤タップ対策）。
    private let edgeTab = UIButton(type: .custom)
    private var edgeTabCenterY: NSLayoutConstraint!
    private var fadeTimer: Timer?
    private var dragStartConstant: CGFloat = 0
    private static let tabOffsetKey = "noa.edgeTabOffsetY"
    private var progressObservation: NSKeyValueObservation?
    private var popupController: PopupViewController?
    private var backgroundedAt: Date?

    // safe area の帯（上下左右）。Web側ヘッダー/タブバーの色に寄せて
    // 純黒の帯で「フルスクリーンじゃない」感じにならないようにする。
    private let topBand = UIView()
    private let bottomBand = UIView()
    private let leftBand = UIView()
    private let rightBand = UIView()
    private var statusBarStyleValue: UIStatusBarStyle = .default

    // ホイールメニュー
    private var wheelView: WheelMenuView?
    private var wheelSelection: Int?
    private let selectionHaptics = UISelectionFeedbackGenerator()
    private var panGesture: UIPanGestureRecognizer!
    // ホイール実行のフィードバック用トースト
    private let toastView = UIView()
    private let toastLabel = UILabel()
    private var toastTimer: Timer?

    private var lightMode: Bool {
        get {
            if UserDefaults.standard.object(forKey: Self.lightModeKey) == nil { return true }
            return UserDefaults.standard.bool(forKey: Self.lightModeKey)
        }
        set { UserDefaults.standard.set(newValue, forKey: Self.lightModeKey) }
    }

    /// 帯の初期色。Web側の色が取れるまではヘッダー/タブバーに近い近似色。
    private static var bandFallbackColor: UIColor {
        UIColor { trait in
            trait.userInterfaceStyle == .dark
                ? UIColor(red: 0.11, green: 0.11, blue: 0.12, alpha: 1)   // #1c1c1e
                : UIColor(red: 0.95, green: 0.95, blue: 0.97, alpha: 1)   // #f2f2f7
        }
    }

    override var preferredStatusBarStyle: UIStatusBarStyle { statusBarStyleValue }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Self.bandFallbackColor
        statusBarStyleValue = traitCollection.userInterfaceStyle == .dark
            ? .lightContent : .darkContent

        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.preferences.javaScriptCanOpenWindowsAutomatically = true
        config.preferences.isElementFullscreenEnabled = true
        config.preferences.isFraudulentWebsiteWarningEnabled = true
        config.userContentController.addUserScript(lightModeScript(enabled: lightMode))
        config.userContentController.addUserScript(themeScript())
        config.userContentController.addUserScript(spaceFixScript())
        config.userContentController.addUserScript(enterKeyScript(enabled: enterNewline))
        config.userContentController.addUserScript(activityPillScript(enabled: shiftPill))
        config.userContentController.add(
            WeakScriptMessageHandler(delegate: self), name: "noaTheme")

        webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.backgroundColor = Self.bandFallbackColor
        webView.scrollView.backgroundColor = Self.bandFallbackColor
        webView.underPageBackgroundColor = Self.bandFallbackColor
        webView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(webView)

        let refresh = UIRefreshControl()
        refresh.addTarget(self, action: #selector(pullToRefresh), for: .valueChanged)
        webView.scrollView.refreshControl = refresh

        progressView.translatesAutoresizingMaskIntoConstraints = false
        progressView.trackTintColor = .clear
        view.addSubview(progressView)

        toastView.backgroundColor = UIColor.label.withAlphaComponent(0.88)
        toastView.layer.cornerRadius = 18
        toastView.isUserInteractionEnabled = false
        toastView.alpha = 0
        toastView.translatesAutoresizingMaskIntoConstraints = false
        toastLabel.font = .systemFont(ofSize: 15, weight: .semibold)
        toastLabel.textColor = .systemBackground
        toastLabel.textAlignment = .center
        toastLabel.translatesAutoresizingMaskIntoConstraints = false
        toastView.addSubview(toastLabel)
        view.addSubview(toastView)

        for band in [topBand, bottomBand, leftBand, rightBand] {
            band.backgroundColor = Self.bandFallbackColor
            band.isUserInteractionEnabled = false
            band.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(band)
        }

        setupEdgeTab()

        // Webコンテンツは safe area の内側だけに置く。ステータスバーや
        // ホームインジケータとWeb側ヘッダー/タブバーが重ならないようにする。
        // 帯はWeb側の色に寄せるので、継ぎ目は目立たない。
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
            topBand.topAnchor.constraint(equalTo: view.topAnchor),
            topBand.bottomAnchor.constraint(equalTo: safe.topAnchor),
            topBand.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            topBand.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            bottomBand.topAnchor.constraint(equalTo: safe.bottomAnchor),
            bottomBand.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            bottomBand.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            bottomBand.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            leftBand.topAnchor.constraint(equalTo: safe.topAnchor),
            leftBand.bottomAnchor.constraint(equalTo: safe.bottomAnchor),
            leftBand.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            leftBand.trailingAnchor.constraint(equalTo: safe.leadingAnchor),
            rightBand.topAnchor.constraint(equalTo: safe.topAnchor),
            rightBand.bottomAnchor.constraint(equalTo: safe.bottomAnchor),
            rightBand.leadingAnchor.constraint(equalTo: safe.trailingAnchor),
            rightBand.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            edgeTab.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            edgeTab.widthAnchor.constraint(equalToConstant: 24),
            edgeTab.heightAnchor.constraint(equalToConstant: 64),
            edgeTabCenterY,
        ])
        NSLayoutConstraint.activate([
            toastView.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            toastView.bottomAnchor.constraint(equalTo: safe.bottomAnchor, constant: -28),
            toastView.heightAnchor.constraint(equalToConstant: 36),
            toastView.widthAnchor.constraint(greaterThanOrEqualToConstant: 180),
            toastLabel.leadingAnchor.constraint(equalTo: toastView.leadingAnchor, constant: 16),
            toastLabel.trailingAnchor.constraint(equalTo: toastView.trailingAnchor, constant: -16),
            toastLabel.centerYAnchor.constraint(equalTo: toastView.centerYAnchor),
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

    // MARK: - 帯の色（Web側ヘッダー/タブバーへ追従）

    /// ページ上端・下端の背景色を定期サンプリングしてネイティブへ渡す。
    private func themeScript() -> WKUserScript {
        let source = """
        (function(){
          if(window.__noaTheme) return;
          window.__noaTheme = true;
          function bgAt(x, y){
            var el = document.elementFromPoint(x, y);
            while(el){
              var c = getComputedStyle(el).backgroundColor;
              if(c && c !== 'transparent' && c !== 'rgba(0, 0, 0, 0)') return c;
              el = el.parentElement;
            }
            return null;
          }
          function sample(){
            try{
              var meta = document.querySelector('meta[name="theme-color"]');
              var bodyBg = document.body ? getComputedStyle(document.body).backgroundColor : null;
              var top = bgAt(innerWidth / 2, 6) || (meta && meta.content) || bodyBg;
              var bottom = bgAt(innerWidth / 2, innerHeight - 6) || top;
              if(!top) return;
              var key = top + '|' + bottom;
              if(key !== window.__noaThemeKey){
                window.__noaThemeKey = key;
                window.webkit.messageHandlers.noaTheme.postMessage({top: top, bottom: bottom});
              }
            }catch(e){}
          }
          addEventListener('resize', sample);
          document.addEventListener('DOMContentLoaded', sample);
          setInterval(sample, 2500);
          sample();
        })();
        """
        return WKUserScript(source: source, injectionTime: .atDocumentStart,
                            forMainFrameOnly: true)
    }

    fileprivate func applyBandColors(top: String?, bottom: String?) {
        if let top, let color = Self.parseCSSColor(top) {
            topBand.backgroundColor = color
            leftBand.backgroundColor = color
            rightBand.backgroundColor = color
            view.backgroundColor = color
            // ステータスバーの文字が読めるよう明暗で切り替える
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            color.getRed(&r, green: &g, blue: &b, alpha: &a)
            let luminance = 0.2126 * r + 0.7152 * g + 0.0722 * b
            let style: UIStatusBarStyle = luminance < 0.5 ? .lightContent : .darkContent
            if style != statusBarStyleValue {
                statusBarStyleValue = style
                setNeedsStatusBarAppearanceUpdate()
            }
        }
        if let bottom, let color = Self.parseCSSColor(bottom) {
            bottomBand.backgroundColor = color
        }
    }

    private static func parseCSSColor(_ value: String) -> UIColor? {
        let s = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if s.hasPrefix("#") {
            let hex = String(s.dropFirst())
            guard let number = UInt64(hex, radix: 16) else { return nil }
            switch hex.count {
            case 3:
                let r = CGFloat((number >> 8) & 0xF) / 15
                let g = CGFloat((number >> 4) & 0xF) / 15
                let b = CGFloat(number & 0xF) / 15
                return UIColor(red: r, green: g, blue: b, alpha: 1)
            case 6:
                return UIColor(red: CGFloat((number >> 16) & 0xFF) / 255,
                               green: CGFloat((number >> 8) & 0xFF) / 255,
                               blue: CGFloat(number & 0xFF) / 255, alpha: 1)
            case 8:
                return UIColor(red: CGFloat((number >> 24) & 0xFF) / 255,
                               green: CGFloat((number >> 16) & 0xFF) / 255,
                               blue: CGFloat((number >> 8) & 0xFF) / 255, alpha: 1)
            default:
                return nil
            }
        }
        // rgb(r, g, b) / rgba(r, g, b, a)
        let numbers = s.components(separatedBy: CharacterSet(charactersIn: "(), "))
            .filter { !$0.isEmpty && $0 != "rgb" && $0 != "rgba" }
            .compactMap { Double($0) }
        guard numbers.count >= 3 else { return nil }
        return UIColor(red: CGFloat(numbers[0]) / 255,
                       green: CGFloat(numbers[1]) / 255,
                       blue: CGFloat(numbers[2]) / 255, alpha: 1)
    }

    // MARK: - スペース表示の対策（入力欄・マイク）

    /// 大画面iframe（スペース表示）だけを対象に:
    /// - 下部タブバーの裏に入らないよう高さをタブバー分詰める
    /// - allow に microphone/camera/autoplay を付与する
    ///   （付与が読み込み後だった場合は、そのiframeを1回だけ再読込して
    ///     Permissions-Policy を効かせる。無限ループはフラグで防止）
    /// チャット内の小さい埋め込みは触らない。
    /// 親ページ側のPermissions-Policyで塞がれている場合、マイクは開けられない。
    private func spaceFixScript() -> WKUserScript {
        let source = """
        (function(){
          if(window.__noaSpaceFix) return;
          window.__noaSpaceFix = true;
          var TAB = 64; // Muse側下部タブバーの高さ（実測に近い値）
          function isLarge(f){
            var r = f.getBoundingClientRect();
            return r.width >= innerWidth * 0.9 &&
                   r.height >= innerHeight * 0.7 && r.top <= 140;
          }
          function fix(f){
            if(!isLarge(f) && f.dataset.noaShrunk !== '1') return;
            // マイク/カメラ許可の委譲
            var allow = f.getAttribute('allow') || '';
            if(!/microphone/.test(allow)){
              var parts = allow.split(';').map(function(s){ return s.trim(); })
                               .filter(Boolean);
              ['microphone', 'camera', 'autoplay'].forEach(function(p){
                var has = parts.some(function(x){ return x.split(/\\s+/)[0] === p; });
                if(!has) parts.push(p);
              });
              f.setAttribute('allow', parts.join('; '));
              if(f.dataset.noaAllowReload !== '1'){
                f.dataset.noaAllowReload = '1';
                var reload = function(){
                  try{ if(f.src) f.src = f.src; }catch(e){}
                };
                if(f.dataset.noaLoaded === '1'){ reload(); }
                else{
                  f.addEventListener('load', function h(){
                    f.removeEventListener('load', h);
                    reload();
                  });
                }
              }
            }
            if(!f.dataset.noaLoaded){
              f.addEventListener('load', function(){ f.dataset.noaLoaded = '1'; });
            }
            // 下部タブバーの裏に入らないよう高さを詰める
            var r = f.getBoundingClientRect();
            var vv = window.visualViewport;
            var viewH = vv ? vv.height : innerHeight;
            var viewTop = vv ? vv.offsetTop : 0;
            var avail = Math.floor(viewH - (r.top - viewTop) - TAB);
            if(avail <= 200) return;
            var cur = parseFloat(f.style.height) || r.height;
            if(r.height > avail + 4 || (f.dataset.noaShrunk === '1' && cur < avail - 4)){
              f.style.setProperty('height', avail + 'px', 'important');
              f.style.setProperty('max-height', avail + 'px', 'important');
              f.dataset.noaShrunk = '1';
            }
          }
          var scheduled = false;
          function scan(){
            if(scheduled) return;
            scheduled = true;
            setTimeout(function(){
              scheduled = false;
              document.querySelectorAll('iframe').forEach(fix);
            }, 250);
          }
          new MutationObserver(scan).observe(document.documentElement,
                                             {childList: true, subtree: true});
          addEventListener('resize', scan);
          if(window.visualViewport){
            visualViewport.addEventListener('resize', scan);
            visualViewport.addEventListener('scroll', scan);
          }
          setInterval(scan, 1000);
          scan();
        })();
        """
        return WKUserScript(source: source, injectionTime: .atDocumentStart,
                            forMainFrameOnly: true)
    }

    /// 改行キーで送信せず改行する（既定ON）。「その他」シートで切替。
    private var enterNewline: Bool {
        get {
            if UserDefaults.standard.object(forKey: Self.enterNewlineKey) == nil { return true }
            return UserDefaults.standard.bool(forKey: Self.enterNewlineKey)
        }
        set { UserDefaults.standard.set(newValue, forKey: Self.enterNewlineKey) }
    }

    /// 複数行入力欄（textarea / contenteditable）でのEnterを改行に変える。
    /// - 1行入力欄（input type=text 等）のEnter送信は壊さない
    /// - 日本語変換中のEnter（isComposing / keyCode 229）は横取りしない
    /// - Shift+Enter は元の挙動のまま
    private func enterKeyScript(enabled: Bool) -> WKUserScript {
        let source = """
        (function(){
          if(window.__noaEnterKey) return;
          window.__noaEnterKey = true;
          window.__noaEnterNewline = \(enabled ? "true" : "false");
          window.__noaSetEnterNewline = function(on){ window.__noaEnterNewline = on; };
          document.addEventListener('keydown', function(e){
            if(!window.__noaEnterNewline) return;
            if(e.key !== 'Enter' || e.shiftKey || e.metaKey || e.ctrlKey || e.altKey) return;
            if(e.isComposing || e.keyCode === 229) return;
            var t = e.target;
            if(!t || !(t.tagName === 'TEXTAREA' || t.isContentEditable)) return;
            e.preventDefault();
            e.stopPropagation();
            e.stopImmediatePropagation();
            if(!document.execCommand('insertText', false, '\\n')){
              document.execCommand('insertParagraph', false, null);
            }
          }, true);
        })();
        """
        return WKUserScript(source: source, injectionTime: .atDocumentStart,
                            forMainFrameOnly: false)
    }

    private func applyEnterNewline() {
        webView.evaluateJavaScript(
            "window.__noaSetEnterNewline && window.__noaSetEnterNewline(\(enterNewline))",
            completionHandler: nil)
    }

    /// 作業中/承認ピルをヘッダーの下へずらす（既定ON）。「その他」で切替。
    private var shiftPill: Bool {
        get {
            if UserDefaults.standard.object(forKey: Self.shiftPillKey) == nil { return true }
            return UserDefaults.standard.bool(forKey: Self.shiftPillKey)
        }
        set { UserDefaults.standard.set(newValue, forKey: Self.shiftPillKey) }
    }

    /// 上部中央の作業中/承認ピルがヘッダータイトルと重なる問題への対策。
    /// 対象は「fixed・上部・中央寄り・ピル状」で、かつ
    /// aria-live/role=status 系か、作業中・承認系テキスト/クラス名を含む要素に絞る。
    /// ヘッダー自体やタイトルは対象にしない。隠さず下へずらすだけなので
    /// 承認ピルはそのままタップできる。
    private func activityPillScript(enabled: Bool) -> WKUserScript {
        let source = """
        (function(){
          if(window.__noaPill) return;
          window.__noaPill = true;
          window.__noaShiftPill = \(enabled ? "true" : "false");
          window.__noaSetShiftPill = function(on){
            window.__noaShiftPill = on;
            scan();
          };
          var SHIFT = 54;
          var TEXT_RE = /承認|作業中|実行中|生成中|考え中|処理中|確認が必要|入力が必要|調査中|ビルド中|待機中|working|approval|needs your/i;
          var CLASS_RE = /activ|status|working|approval|toast|banner|notice|progress|pill|chip/i;
          function isCandidate(el){
            if(el.dataset && el.dataset.noaShifted === '1') return true;
            var cs = getComputedStyle(el);
            if(cs.position !== 'fixed') return false;
            var r = el.getBoundingClientRect();
            if(r.top < 0 || r.top > 100) return false;
            if(r.height < 24 || r.height > 72) return false;
            if(r.width < 80 || r.width > innerWidth * 0.95) return false;
            var centerX = r.left + r.width / 2;
            if(centerX < innerWidth * 0.3 || centerX > innerWidth * 0.7) return false;
            var radius = parseFloat(cs.borderTopLeftRadius) || 0;
            if(radius < 10) return false;
            if(el.querySelector('input, textarea, select, h1, h2')) return false;
            var text = (el.textContent || '').trim();
            if(text.length < 2 || text.length > 60) return false;
            var role = el.getAttribute('role') || '';
            var live = el.getAttribute('aria-live');
            var cls = (el.className && el.className.baseVal !== undefined)
              ? el.className.baseVal : (el.className || '');
            return !!live || role === 'status' || role === 'alert' ||
                   TEXT_RE.test(text) || CLASS_RE.test(cls);
          }
          function scan(){
            document.querySelectorAll(
              'body > *, body > * > *, body > * > * > *, [role="status"], [role="alert"], [aria-live]'
            ).forEach(function(el){
              if(!el.dataset) return;
              if(window.__noaShiftPill && isCandidate(el)){
                if(el.dataset.noaShifted !== '1'){
                  el.dataset.noaOrigMarginTop = el.style.marginTop || '';
                  var base = parseFloat(getComputedStyle(el).marginTop) || 0;
                  el.style.setProperty('margin-top', (base + SHIFT) + 'px', 'important');
                  el.dataset.noaShifted = '1';
                }
              } else if(el.dataset.noaShifted === '1'){
                el.style.marginTop = el.dataset.noaOrigMarginTop || '';
                delete el.dataset.noaShifted;
              }
            });
          }
          var scheduled = false;
          function schedule(){
            if(scheduled) return;
            scheduled = true;
            setTimeout(function(){ scheduled = false; scan(); }, 300);
          }
          new MutationObserver(schedule).observe(document.documentElement,
                                                 {childList: true, subtree: true});
          addEventListener('resize', schedule);
          setInterval(scan, 1500);
          scan();
        })();
        """
        return WKUserScript(source: source, injectionTime: .atDocumentStart,
                            forMainFrameOnly: true)
    }

    private func applyShiftPill() {
        webView.evaluateJavaScript(
            "window.__noaSetShiftPill && window.__noaSetShiftPill(\(shiftPill))",
            completionHandler: nil)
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

    // MARK: - 右端タブ / ホイールメニュー

    private enum WheelAction: Int, CaseIterable {
        case home, reload, light, share, safari, other

        var title: String {
            switch self {
            case .home: return "ホーム"
            case .reload: return "再読込"
            case .share: return "共有"
            case .light: return "軽量モード"
            case .safari: return "Safari"
            case .other: return "その他"
            }
        }

        var symbol: String {
            switch self {
            case .home: return "house.fill"
            case .reload: return "arrow.clockwise"
            case .share: return "square.and.arrow.up"
            case .light: return "leaf.fill"
            case .safari: return "safari.fill"
            case .other: return "ellipsis"
            }
        }
    }

    private func setupEdgeTab() {
        edgeTab.backgroundColor = .clear
        edgeTab.accessibilityLabel = "メニュー。長押しして指を滑らせて選び、離すと実行。上下ドラッグで移動できます"
        edgeTab.accessibilityCustomActions = [
            UIAccessibilityCustomAction(name: "メニューを開く",
                                        target: self,
                                        selector: #selector(showMenuForAccessibility))
        ]
        edgeTab.translatesAutoresizingMaskIntoConstraints = false
        // 見た目は幅16の半透明ピル、タッチ判定も幅24だけに絞る（誤タップ対策）
        let pill = UIView()
        pill.isUserInteractionEnabled = false
        pill.backgroundColor = UIColor.secondarySystemBackground.withAlphaComponent(0.88)
        pill.layer.cornerRadius = 8
        pill.layer.maskedCorners = [.layerMinXMinYCorner, .layerMinXMaxYCorner]
        pill.translatesAutoresizingMaskIntoConstraints = false
        edgeTab.addSubview(pill)
        let dots = UILabel()
        dots.text = "⋮"
        dots.font = .systemFont(ofSize: 16, weight: .semibold)
        dots.textColor = .secondaryLabel
        dots.textAlignment = .center
        dots.isUserInteractionEnabled = false
        dots.translatesAutoresizingMaskIntoConstraints = false
        pill.addSubview(dots)
        NSLayoutConstraint.activate([
            pill.trailingAnchor.constraint(equalTo: edgeTab.trailingAnchor),
            pill.centerYAnchor.constraint(equalTo: edgeTab.centerYAnchor),
            pill.widthAnchor.constraint(equalToConstant: 16),
            pill.heightAnchor.constraint(equalToConstant: 56),
            dots.centerXAnchor.constraint(equalTo: pill.centerXAnchor),
            dots.centerYAnchor.constraint(equalTo: pill.centerYAnchor),
        ])
        // タップでは開かない。長押しでホイール、ドラッグで移動。
        let longPress = UILongPressGestureRecognizer(
            target: self, action: #selector(edgeTabLongPressed(_:)))
        longPress.minimumPressDuration = 0.35
        // 長押し確定前に大きく動いたらドラッグ移動を優先する
        longPress.allowableMovement = 10000 // 滑らせ操作を途中で失敗させない
        longPress.delegate = self
        edgeTab.addGestureRecognizer(longPress)
        panGesture = UIPanGestureRecognizer(target: self, action: #selector(edgeTabPanned(_:)))
        panGesture.delegate = self
        edgeTab.addGestureRecognizer(panGesture)
        view.addSubview(edgeTab)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        // 回転などで safe area が変わったらタブを範囲内に戻す
        guard edgeTabCenterY != nil else { return }
        let clamped = clampedTabOffset(edgeTabCenterY.constant)
        if clamped != edgeTabCenterY.constant { edgeTabCenterY.constant = clamped }
        wheelView?.frame = view.bounds
    }

    private func clampedTabOffset(_ offset: CGFloat) -> CGFloat {
        let limit = max(0, view.safeAreaLayoutGuide.layoutFrame.height / 2 - 44)
        return min(max(offset, -limit), limit)
    }

    @objc private func edgeTabPanned(_ gesture: UIPanGestureRecognizer) {
        // ホイール表示中はタブを動かさない
        guard wheelView == nil else { return }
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

    @objc private func edgeTabLongPressed(_ gesture: UILongPressGestureRecognizer) {
        let point = gesture.location(in: view)
        switch gesture.state {
        case .began:
            wakeTab()
            panGesture.isEnabled = false
            selectionHaptics.prepare()
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            let items = WheelAction.allCases.map { action in
                (title: action == .light
                    ? "軽量\(lightMode ? "ON" : "OFF")" : action.title,
                 symbol: action.symbol,
                 badge: action == .light ? (lightMode ? "ON" : "OFF") : nil)
            }
            // 起点はタブ位置。扇は画面内側（左）へ半円状に開く。
            let origin = CGPoint(x: view.bounds.width - 12,
                                 y: edgeTab.center.y)
            let wheel = WheelMenuView(frame: view.bounds, items: items,
                                      origin: origin, safeInsets: view.safeAreaInsets)
            wheel.alpha = 0
            view.addSubview(wheel)
            wheelView = wheel
            wheelSelection = nil
            UIView.animate(withDuration: 0.18) { wheel.alpha = 1 }
            wheel.updateSelection(point: point)
        case .changed:
            guard let wheel = wheelView else { return }
            let selection = wheel.updateSelection(point: point)
            if selection != wheelSelection {
                wheelSelection = selection
                if selection != nil { selectionHaptics.selectionChanged() }
            }
        case .ended:
            // 速く滑らせて離した場合も、最終指位置で再判定してから実行する
            let selection = wheelView?.updateSelection(point: point) ?? wheelSelection
            dismissWheel()
            if let selection, let action = WheelAction(rawValue: selection) {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                perform(action)
            } else {
                showToast("キャンセル")
            }
            scheduleFade()
        case .cancelled, .failed:
            dismissWheel()
            scheduleFade()
        default:
            break
        }
    }

    private func dismissWheel() {
        panGesture.isEnabled = true
        guard let wheel = wheelView else { return }
        wheelView = nil
        wheelSelection = nil
        UIView.animate(withDuration: 0.15, animations: { wheel.alpha = 0 },
                       completion: { _ in wheel.removeFromSuperview() })
    }

    /// 実行したことが必ず見えるよう、短いトーストを出す。
    private func showToast(_ message: String) {
        toastLabel.text = message
        view.bringSubviewToFront(toastView)
        toastTimer?.invalidate()
        UIView.animate(withDuration: 0.18) { self.toastView.alpha = 1 }
        toastTimer = Timer.scheduledTimer(withTimeInterval: 1.6, repeats: false) { [weak self] _ in
            UIView.animate(withDuration: 0.3) { self?.toastView.alpha = 0 }
        }
    }

    /// 現在URLをキャッシュ無視で読み直す。SPAでも読み込み中が見えるよう
    /// トーストと進捗バーを必ず出す。
    private func reloadPage() {
        showToast("再読込しています")
        progressView.isHidden = false
        progressView.setProgress(0.08, animated: false)
        if let url = webView.url {
            var request = URLRequest(url: url)
            request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
            request.timeoutInterval = 30
            webView.load(request)
        } else {
            webView.reloadFromOrigin()
        }
    }

    private func perform(_ action: WheelAction) {
        switch action {
        case .home:
            showToast("ホームへ戻ります")
            webView.load(homeRequest())
        case .reload:
            reloadPage()
        case .share:
            if let url = webView.url {
                let sheet = UIActivityViewController(
                    activityItems: [url], applicationActivities: nil)
                if let popover = sheet.popoverPresentationController {
                    popover.sourceView = edgeTab
                    popover.sourceRect = edgeTab.bounds
                }
                present(sheet, animated: true)
            }
        case .light:
            lightMode.toggle()
            applyLightMode()
            showToast("軽量モード \(lightMode ? "ON" : "OFF")")
        case .safari:
            showToast("Safariで開きます")
            if let url = webView.url { UIApplication.shared.open(url) }
        case .other:
            showOtherMenu()
        }
    }

    /// 危険操作とバージョン表示だけのシート（ホイールの「その他」から）。
    private func showOtherMenu() {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"
        let sheet = UIAlertController(title: "Muse \(version) (\(build))",
                                      message: nil, preferredStyle: .actionSheet)
        let enterTitle = enterNewline
            ? "改行キーで送信しない: ON（タップでOFF）"
            : "改行キーで送信しない: OFF（タップでON）"
        sheet.addAction(UIAlertAction(title: enterTitle, style: .default) { [weak self] _ in
            guard let self else { return }
            self.enterNewline.toggle()
            self.applyEnterNewline()
        })
        let pillTitle = shiftPill
            ? "作業中ピルを下にずらす: ON（タップでOFF）"
            : "作業中ピルを下にずらす: OFF（タップでON）"
        sheet.addAction(UIAlertAction(title: pillTitle, style: .default) { [weak self] _ in
            guard let self else { return }
            self.shiftPill.toggle()
            self.applyShiftPill()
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

    /// VoiceOver 用の全項目シート。
    @objc private func showMenuForAccessibility() {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"
        let lightTitle = lightMode ? "軽量モード: ON（タップでOFF）" : "軽量モード: OFF（タップでON）"
        let sheet = UIAlertController(title: "Muse \(version) (\(build))",
                                      message: nil, preferredStyle: .actionSheet)
        sheet.addAction(UIAlertAction(title: "ホームへ戻る", style: .default) { [weak self] _ in
            if let self { self.webView.load(self.homeRequest()) }
        })
        sheet.addAction(UIAlertAction(title: "再読込", style: .default) { [weak self] _ in
            self?.reloadPage()
        })
        sheet.addAction(UIAlertAction(title: "共有", style: .default) { [weak self] _ in
            self?.perform(.share)
        })
        let enterTitle = enterNewline
            ? "改行キーで送信しない: ON（タップでOFF）"
            : "改行キーで送信しない: OFF（タップでON）"
        sheet.addAction(UIAlertAction(title: enterTitle, style: .default) { [weak self] _ in
            guard let self else { return }
            self.enterNewline.toggle()
            self.applyEnterNewline()
        })
        sheet.addAction(UIAlertAction(title: lightTitle, style: .default) { [weak self] _ in
            guard let self else { return }
            self.lightMode.toggle()
            self.applyLightMode()
            self.showToast("軽量モード \(self.lightMode ? "ON" : "OFF")")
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
        reloadPage()
    }

    fileprivate func topViewController() -> UIViewController {
        var top: UIViewController = self
        while let presented = top.presentedViewController { top = presented }
        return top
    }
}

extension WebViewController: UIGestureRecognizerDelegate {
    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        // 長押し（ホイール）とドラッグ移動の判別を両立させる
        true
    }
}

extension WebViewController: WKScriptMessageHandler {
    func userContentController(_ userContentController: WKUserContentController,
                               didReceive message: WKScriptMessage) {
        guard message.name == "noaTheme",
              let body = message.body as? [String: Any] else { return }
        applyBandColors(top: body["top"] as? String,
                        bottom: body["bottom"] as? String)
    }
}

/// WKUserContentController がハンドラを強参照するため、弱参照で中継する。
private final class WeakScriptMessageHandler: NSObject, WKScriptMessageHandler {
    weak var delegate: WKScriptMessageHandler?
    init(delegate: WKScriptMessageHandler) { self.delegate = delegate }
    func userContentController(_ userContentController: WKUserContentController,
                               didReceive message: WKScriptMessage) {
        delegate?.userContentController(userContentController, didReceive: message)
    }
}

/// 右端タブから左へ半円状（扇形）に開くホイールメニュー。
/// 丸いアイコンボタンが弧を描いて並び、指を滑らせて選ぶ。
private final class WheelMenuView: UIView {
    private let items: [(title: String, symbol: String, badge: String?)]
    private let origin: CGPoint
    private let safeInsets: UIEdgeInsets
    private var itemViews: [UIView] = []
    private var iconViews: [UIImageView] = []
    private let centerLabel = UILabel()
    private let centerPill = UIView()
    private var selected: Int?

    private static let radius: CGFloat = 135
    private static let itemSize: CGFloat = 48

    init(frame: CGRect, items: [(title: String, symbol: String, badge: String?)],
         origin: CGPoint, safeInsets: UIEdgeInsets) {
        self.items = items
        self.origin = origin
        self.safeInsets = safeInsets
        super.init(frame: frame)
        backgroundColor = UIColor.black.withAlphaComponent(0.35)
        isUserInteractionEnabled = false // 指の追跡は長押しジェスチャ側で行う

        for item in items {
            let circle = UIView()
            circle.backgroundColor = UIColor.secondarySystemBackground
                .withAlphaComponent(0.95)
            circle.layer.cornerRadius = Self.itemSize / 2
            circle.layer.shadowColor = UIColor.black.cgColor
            circle.layer.shadowOpacity = 0.25
            circle.layer.shadowRadius = 6
            circle.layer.shadowOffset = CGSize(width: 0, height: 2)
            let icon = UIImageView(image: UIImage(
                systemName: item.symbol,
                withConfiguration: UIImage.SymbolConfiguration(
                    pointSize: 20, weight: .semibold)))
            icon.tintColor = .label
            icon.contentMode = .center
            icon.frame = CGRect(x: 0, y: 0, width: Self.itemSize, height: Self.itemSize)
            circle.addSubview(icon)
            if let badge = item.badge {
                let badgeLabel = UILabel()
                badgeLabel.text = badge
                badgeLabel.font = .systemFont(ofSize: 10, weight: .bold)
                badgeLabel.textAlignment = .center
                badgeLabel.textColor = .white
                badgeLabel.backgroundColor = badge == "ON"
                    ? UIColor.systemGreen : UIColor.systemGray
                badgeLabel.layer.cornerRadius = 7
                badgeLabel.layer.masksToBounds = true
                badgeLabel.frame = CGRect(x: Self.itemSize / 2 - 14,
                                          y: Self.itemSize - 13,
                                          width: 28, height: 14)
                circle.addSubview(badgeLabel)
            }
            addSubview(circle)
            itemViews.append(circle)
            iconViews.append(icon)
        }

        centerPill.backgroundColor = UIColor.secondarySystemBackground
            .withAlphaComponent(0.95)
        centerPill.layer.cornerRadius = 18
        centerLabel.font = .systemFont(ofSize: 15, weight: .semibold)
        centerLabel.textColor = .label
        centerLabel.textAlignment = .center
        centerLabel.text = "キャンセル"
        centerPill.addSubview(centerLabel)
        addSubview(centerPill)
        layoutItems()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// 扇の中心。画面外にはみ出さないようクランプする。
    private var fanCenter: CGPoint {
        let r = Self.radius + Self.itemSize / 2 + 8
        let x = min(max(origin.x, r), bounds.width - 8)
        let minY = safeInsets.top + r
        let maxY = bounds.height - safeInsets.bottom - r
        let y = maxY > minY ? min(max(origin.y, minY), maxY) : bounds.height / 2
        return CGPoint(x: x, y: y)
    }

    /// 項目の角度（ラジアン）。左方向（π）を中心に半円状へ展開する。
    private func angle(for index: Int) -> CGFloat {
        let count = CGFloat(items.count)
        // 左上から左下へ、左半円に等間隔で並べる（画面座標はy下向き）
        let start = CGFloat.pi * 1.42
        let end = CGFloat.pi * 0.58
        if count <= 1 { return .pi }
        return start + (end - start) * CGFloat(index) / (count - 1)
    }

    private func itemCenter(for index: Int) -> CGPoint {
        let c = fanCenter
        let a = angle(for: index)
        return CGPoint(x: c.x + Self.radius * cos(a),
                       y: c.y + Self.radius * sin(a))
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layoutItems()
    }

    private func layoutItems() {
        for (index, view) in itemViews.enumerated() {
            let p = itemCenter(for: index)
            view.frame = CGRect(x: p.x - Self.itemSize / 2,
                                y: p.y - Self.itemSize / 2,
                                width: Self.itemSize, height: Self.itemSize)
        }
        let c = fanCenter
        let pillWidth: CGFloat = 140
        // アイコン（特に扇の真ん中）に被らないよう、扇の下へ置く。
        // 下に入らない場合は扇の上へ逃がす。
        var pillY = c.y + Self.radius + Self.itemSize / 2 + 14
        if pillY + 36 > bounds.height - safeInsets.bottom - 8 {
            pillY = c.y - Self.radius - Self.itemSize / 2 - 50
        }
        let pillX = min(max(8, c.x - pillWidth - 40), bounds.width - pillWidth - 8)
        centerPill.frame = CGRect(x: pillX, y: pillY,
                                  width: pillWidth, height: 36)
        centerLabel.frame = centerPill.bounds
    }

    /// 指位置から選択項目を更新し、選択インデックス（なし=nil）を返す。
    @discardableResult
    func updateSelection(point: CGPoint) -> Int? {
        let c = fanCenter
        let centerDistance = hypot(point.x - c.x, point.y - c.y)
        var newSelection: Int?
        // 中心付近（タブの上）で離したらキャンセル。それ以外は
        // 角度ではなく「最も近いアイコン中心」で判定し、許容距離を広く取る。
        if centerDistance > 28 {
            var bestDistance = CGFloat.greatestFiniteMagnitude
            for index in items.indices {
                let p = itemCenter(for: index)
                let d = hypot(point.x - p.x, point.y - p.y)
                if d < bestDistance {
                    bestDistance = d
                    newSelection = index
                }
            }
            if bestDistance > 95 { newSelection = nil }
        }
        if newSelection != selected {
            selected = newSelection
            centerLabel.text = newSelection.map { items[$0].title } ?? "キャンセル"
            for (index, view) in itemViews.enumerated() {
                let isSelected = index == newSelection
                UIView.animate(withDuration: 0.15) {
                    view.transform = isSelected
                        ? CGAffineTransform(scaleX: 1.15, y: 1.15) : .identity
                    view.backgroundColor = isSelected
                        ? UIColor.systemBlue : UIColor.secondarySystemBackground
                            .withAlphaComponent(0.95)
                }
                iconViews[index].tintColor = isSelected ? .white : .label
            }
        }
        return selected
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

    override var preferredStatusBarStyle: UIStatusBarStyle {
        traitCollection.userInterfaceStyle == .dark ? .lightContent : .darkContent
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        let band = UIColor { trait in
            trait.userInterfaceStyle == .dark
                ? UIColor(red: 0.11, green: 0.11, blue: 0.12, alpha: 1)
                : UIColor(red: 0.95, green: 0.95, blue: 0.97, alpha: 1)
        }
        view.backgroundColor = band
        webView.backgroundColor = band
        webView.scrollView.backgroundColor = band
        webView.underPageBackgroundColor = band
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
