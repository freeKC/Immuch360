import UIKit
import WebKit

/// The page of a sending by light on iPhone and iPad (lot VQ5-IOS-SEND, plan of 20 December 2026, M5): a WKWebView
/// full screen that shows the page the app serves on its media bridge, as SplatViewerActivity does with its light
/// purpose on Android. The status bar and the home indicator are hidden, the screen is kept on, and its brightness is
/// raised to full while the page shows unless the user turned the switch off; both are given back at the close. The
/// web view is kept to the session's folder (LightPageRules.allows), within the safe area so that the bar and the
/// element stay whole beside the notch, the Dynamic Island and the home indicator. The page closes when it is swiped
/// down, when the app closes it, when its page fails, when WebKit's process ends, and when the app leaves the screen:
/// a suspended WKWebView stops its timers, and a sending must not start again by itself on the return. The element's
/// "Choose another file" and a file dropped on the page are answered by LightPageRules.chooserScript, never by WebKit's
/// own picker. No script message handler is added: the page talks to the app over HTTP.
final class LightPageViewController: UIViewController, WKNavigationDelegate, UIGestureRecognizerDelegate {
  private let raiseBrightness: Bool
  private var prefix: String
  private var webView: WKWebView?
  private var closed = false
  private var brightnessBefore: CGFloat?
  private var idleTimerBefore = false
  /// The screen kept on (and its brightness raised): given back at the close
  private var screenTaken = false
  /// The page has appeared: before that, UIKit is still presenting it
  private var appeared = false
  /// Closed while it was still being presented: dismissed as soon as it appears
  private var leaveWhenShown = false
  /// The page to load once the web view has its size, so that the element's first layout is the screen's. Its first
  /// plan may still say 1 x 1 px before its resize observer answers, and it plans again; once, on the iOS 16.4
  /// simulator (run 50724533118), it did not, with the page loaded before the web view had a size
  private var pendingURL: URL?

  /// The viewing shown, told back with its closing
  private(set) var viewing: Int64

  /// Called once, on the main thread, with the reason and the viewing, after the page is gone
  var onClose: ((String, Int64) -> Void)?

  private let url: URL

  init(url: URL, prefix: String, viewing: Int64, raiseBrightness: Bool) {
    self.url = url
    self.prefix = prefix
    self.viewing = viewing
    self.raiseBrightness = raiseBrightness
    super.init(nibName: nil, bundle: nil)
    modalPresentationStyle = .fullScreen
    modalPresentationCapturesStatusBarAppearance = true
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) is not used")
  }

  override var prefersStatusBarHidden: Bool { true }
  override var prefersHomeIndicatorAutoHidden: Bool { true }
  override var preferredScreenEdgesDeferringSystemGestures: UIRectEdge { .bottom }

  /// PROBE (temporary, follow-up of 21 December 2026): the page's milestones in the unified log
  private func probe(_ what: String) {
    let web = webView.map { "\(Int($0.bounds.width))x\(Int($0.bounds.height))" } ?? "none"
    NSLog(
      "LIGHTPROBE \(String(format: "%.3f", ProcessInfo.processInfo.systemUptime)) \(what) view \(Int(view.bounds.width))x"
        + "\(Int(view.bounds.height)) web \(web) window \(view.window != nil) state "
        + "\(UIApplication.shared.applicationState.rawValue)")
  }

  override func viewDidLoad() {
    super.viewDidLoad()
    probe("viewDidLoad")
    view.backgroundColor = .black

    let configuration = WKWebViewConfiguration()
    // Nothing kept between sendings: no cookie, no storage, no cache of the page
    configuration.websiteDataStore = .nonPersistent()
    configuration.mediaTypesRequiringUserActionForPlayback = .all
    configuration.userContentController.addUserScript(
      WKUserScript(source: LightPageRules.chooserScript, injectionTime: .atDocumentStart, forMainFrameOnly: true))

    let web = WKWebView(frame: .zero, configuration: configuration)
    web.isOpaque = false
    web.backgroundColor = .black
    web.scrollView.backgroundColor = .black
    web.scrollView.isScrollEnabled = false
    web.scrollView.bounces = false
    web.scrollView.contentInsetAdjustmentBehavior = .never
    web.allowsBackForwardNavigationGestures = false
    web.allowsLinkPreview = false
    web.navigationDelegate = self
    #if DEBUG
      if #available(iOS 16.4, *) {
        web.isInspectable = true
      }
    #endif
    web.translatesAutoresizingMaskIntoConstraints = false
    view.addSubview(web)
    let safe = view.safeAreaLayoutGuide
    NSLayoutConstraint.activate([
      web.leadingAnchor.constraint(equalTo: safe.leadingAnchor),
      web.trailingAnchor.constraint(equalTo: safe.trailingAnchor),
      web.topAnchor.constraint(equalTo: safe.topAnchor),
      web.bottomAnchor.constraint(equalTo: safe.bottomAnchor),
    ])
    webView = web

    // A swipe down closes the page, as the bar says ("Swipe down to close this page"); a tap stays the element's
    let swipe = UISwipeGestureRecognizer(target: self, action: #selector(swipedDown))
    swipe.direction = .down
    swipe.delegate = self
    view.addGestureRecognizer(swipe)

    NotificationCenter.default.addObserver(
      self, selector: #selector(leftScreen), name: UIApplication.didEnterBackgroundNotification, object: nil)

    guard LightPageRules.allows(prefix: prefix, url: url.absoluteString) else {
      finish(LightPageRules.closedError)
      return
    }
    pendingURL = url
    view.setNeedsLayout()
  }

  override func viewDidLayoutSubviews() {
    super.viewDidLayoutSubviews()
    probe("viewDidLayoutSubviews pending \(pendingURL != nil)")
    guard let url = pendingURL, !closed, let web = webView,
      web.bounds.width >= 1, web.bounds.height >= 1
    else { return }
    pendingURL = nil
    probe("load")
    web.load(URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData))
  }

  override func viewWillAppear(_ animated: Bool) {
    super.viewWillAppear(animated)
    probe("viewWillAppear")
  }

  func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
    probe("didStartProvisionalNavigation")
  }

  func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
    probe("didCommit")
  }

  func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
    probe("didFinish")
  }

  override func viewDidAppear(_ animated: Bool) {
    super.viewDidAppear(animated)
    probe("viewDidAppear")
    appeared = true
    if leaveWhenShown {
      leaveWhenShown = false
      dismiss(animated: false)
      return
    }
    guard !closed, !screenTaken else { return }
    screenTaken = true
    idleTimerBefore = UIApplication.shared.isIdleTimerDisabled
    UIApplication.shared.isIdleTimerDisabled = true
    if raiseBrightness, let screen = screen {
      brightnessBefore = screen.brightness
      screen.brightness = 1.0
    }
  }

  /// The screen of this page's window
  private var screen: UIScreen? {
    view.window?.windowScene?.screen ?? presentingViewController?.view.window?.windowScene?.screen
  }

  /// Another page while this one shows: this viewing ends as the user's, and the web view loads the new one
  func show(url: URL, prefix: String, viewing: Int64) {
    guard !closed else {
      // This page is already leaving and has no web view: the new viewing ends at once, and may be asked again
      onCloseOf(viewing, LightPageRules.closedError)
      return
    }
    let previous = self.viewing
    self.prefix = prefix
    self.viewing = viewing
    onCloseOf(previous, LightPageRules.closedByUser)
    guard LightPageRules.allows(prefix: prefix, url: url.absoluteString) else {
      finish(LightPageRules.closedError)
      return
    }
    if pendingURL != nil {
      // The first page has not loaded yet: this one loads instead, once the web view has its size
      pendingURL = url
      return
    }
    webView?.load(URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData))
  }

  /// Closes the page (the app asked)
  func close() {
    finish(LightPageRules.closedByUser)
  }

  @objc private func swipedDown() {
    finish(LightPageRules.closedByUser)
  }

  /// VoiceOver's escape (a Z drawn with two fingers): VoiceOver takes a one finger swipe for itself
  override func accessibilityPerformEscape() -> Bool {
    finish(LightPageRules.closedByUser)
    return true
  }

  @objc private func leftScreen() {
    finish(LightPageRules.closedInBackground)
  }

  func gestureRecognizer(
    _ gestureRecognizer: UIGestureRecognizer,
    shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
  ) -> Bool {
    true
  }

  private func onCloseOf(_ viewing: Int64, _ reason: String) {
    onClose?(reason, viewing)
  }

  /// Once: the web view stopped and dropped (nothing of the page runs on), the brightness and the idle timer given
  /// back, the page dismissed, then Flutter told
  private func finish(_ reason: String) {
    guard !closed else { return }
    closed = true
    NotificationCenter.default.removeObserver(self)
    if let web = webView {
      web.stopLoading()
      web.navigationDelegate = nil
      web.configuration.userContentController.removeAllUserScripts()
      web.loadHTMLString("", baseURL: nil)
      web.removeFromSuperview()
    }
    webView = nil
    if screenTaken {
      if let before = brightnessBefore {
        screen?.brightness = before
        brightnessBefore = nil
      }
      UIApplication.shared.isIdleTimerDisabled = idleTimerBefore
    }
    let viewing = self.viewing
    let tell: () -> Void = { [weak self] in self?.onCloseOf(viewing, reason) }
    if !appeared {
      // Still being presented (the page failed at once): UIKit ignores a dismiss during a presentation and never calls
      // its completion, so Flutter is told now and the page leaves as soon as it appears
      leaveWhenShown = true
      onCloseOf(viewing, reason)
    } else if presentingViewController != nil {
      // Without animation when the app leaves the screen: it may be suspended before an animation ends
      dismiss(animated: reason != LightPageRules.closedInBackground, completion: tell)
    } else {
      tell()
    }
  }

  // MARK: - WKNavigationDelegate

  func webView(
    _ webView: WKWebView,
    decidePolicyFor navigationAction: WKNavigationAction,
    decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
  ) {
    let target = navigationAction.request.url?.absoluteString ?? ""
    if target == "about:blank" || LightPageRules.allows(prefix: prefix, url: target) {
      decisionHandler(.allow)
    } else {
      NSLog("LightPage: the page was kept from leaving its folder")
      decisionHandler(.cancel)
    }
  }

  func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
    let code = (error as NSError).code
    // A load stopped by the next one (another page while this one shows) is not a failure of the page
    if code == NSURLErrorCancelled { return }
    NSLog("LightPage: the page did not load: \(code)")
    finish(LightPageRules.closedError)
  }

  func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
    let code = (error as NSError).code
    // A load stopped by the next one is not a failure of the page
    if code == NSURLErrorCancelled { return }
    NSLog("LightPage: the page failed: \(code)")
    finish(LightPageRules.closedError)
  }

  func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
    NSLog("LightPage: WebKit's process of the page ended")
    finish(LightPageRules.closedRendererGone)
  }
}
