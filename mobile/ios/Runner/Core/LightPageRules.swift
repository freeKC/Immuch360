import Foundation

/// The rules of the light page of iPhone and iPad (lot VQ5-IOS-SEND), in pure Foundation so that
/// SwiftTests/light/main.swift tests them without a simulator: the folder of the session the WKWebView is kept to, the
/// reasons a page closes with, and the page script of this host that answers VORQALUX's "Choose another file".
enum LightPageRules {
  /// The reasons told back to Flutter (LightPageEvents.closed): swiped down or closed by the app; the app left the
  /// screen; WebKit's process ended; the page did not load
  static let closedByUser = "user"
  static let closedInBackground = "background"
  static let closedRendererGone = "rendererGone"
  static let closedError = "error"

  /// The folder of the session a page URL is in, which the WKWebView is kept to:
  /// `http://127.0.0.1:<port>/<token>/<session>/`; nil for a URL that is not the app's own loopback page
  static func prefix(of pageUrl: String) -> String? {
    guard let url = URL(string: pageUrl), url.scheme == "http", url.host == "127.0.0.1", url.port != nil,
      url.query == nil, url.fragment == nil
    else { return nil }
    guard let slash = pageUrl.lastIndex(of: "/") else { return nil }
    let prefix = String(pageUrl[...slash])
    // The page itself in a folder below the token: /<token>/<session>/index.html
    let segments = prefix.split(separator: "/", omittingEmptySubsequences: true)
    return segments.count >= 4 ? prefix : nil
  }

  /// Whether UIKit takes a page presented over the top view controller now: not while that one is being presented or
  /// dismissed, nor when its view is in no window. A presentation UIKit refuses never loads the page, so the open of
  /// LightPageApiImpl would never end; it ends at once with an error instead (review 2 of the lot, note 3)
  static func presentable(beingPresented: Bool, beingDismissed: Bool, inWindow: Bool) -> Bool {
    !beingPresented && !beingDismissed && inWindow
  }

  /// Whether [url] may load in the page of [prefix]: the session's own files only, no dot segment written or encoded
  /// that would climb out of the folder (splatViewerAllows of the Dart side, SplatViewerRules.allows of Android)
  static func allows(prefix: String, url: String) -> Bool {
    guard url.hasPrefix(prefix), URL(string: url) != nil else { return false }
    let rest = url.dropFirst(prefix.count).lowercased()
    let pattern = "(^|/)(\\.|%2e){1,2}(/|\\?|#|$)"
    return rest.range(of: pattern, options: .regularExpression) == nil
  }

  /// The page script of this host, at document start in the main frame (M8 of the plan of 20 December 2026). On a
  /// phone the file is chosen in the app, where its limit, its sheet and its estimate apply: the element's "Choose
  /// another file" calls the hidden file input of its shadow root (vorqalux-sender.js L1277), whose click() is
  /// answered here instead of WebKit's picker, and a file dropped on the page stops at the window, before the
  /// element's own listener. Both put M8's line in the bar where the page has window.immuchChooserRefused() (light.js,
  /// lot VQ3-ANDROID-RX) and tell the app with a "chooser" event. Nothing here clicks or starts anything: the element
  /// starts only on a trusted click.
  static let chooserScript = """
    (() => {
      const refuse = () => {
        if (typeof window.immuchChooserRefused === 'function') window.immuchChooserRefused();
        fetch('events', {
          method: 'POST',
          headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify({ type: 'chooser' }),
          cache: 'no-store',
        }).catch(() => {});
      };
      const click = HTMLInputElement.prototype.click;
      HTMLInputElement.prototype.click = function () {
        if (this.type === 'file') {
          refuse();
          return;
        }
        return click.call(this);
      };
      if (typeof HTMLInputElement.prototype.showPicker === 'function') {
        const showPicker = HTMLInputElement.prototype.showPicker;
        HTMLInputElement.prototype.showPicker = function () {
          if (this.type === 'file') {
            refuse();
            return;
          }
          return showPicker.call(this);
        };
      }
      const files = (event) =>
        !!event.dataTransfer && Array.prototype.indexOf.call(event.dataTransfer.types || [], 'Files') >= 0;
      window.addEventListener('dragover', (event) => {
        if (!files(event)) return;
        event.preventDefault();
        event.stopImmediatePropagation();
      }, true);
      window.addEventListener('drop', (event) => {
        if (!files(event)) return;
        event.preventDefault();
        event.stopImmediatePropagation();
        refuse();
      }, true);
    })();
    """
}
