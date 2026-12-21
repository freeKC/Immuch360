// Unit tests of the rules of the light page of iPhone and iPad (Runner/Core/LightPageRules.swift, lot VQ5-IOS-SEND):
// the folder of the session the WKWebView is kept to, the URLs that may load in it, and the page script that answers
// VORQALUX's "Choose another file"; compiled with that file by run.sh (swiftc, no simulator). The tests also read the
// text of LightPageViewController.swift and LightPageApiImpl.swift, whose UIKit and WebKit only an iOS build compiles.

import Foundation

var failures = 0
var checks = 0
var currentTest = ""

func check(_ condition: Bool, _ message: @autoclosure () -> String = "", line: Int = #line) {
  checks += 1
  if !condition {
    failures += 1
    print("FAIL \(currentTest) line \(line): \(message())")
  }
}

var tests: [(String, () -> Void)] = []
func test(_ name: String, _ body: @escaping () -> Void) { tests.append((name, body)) }

let page = "http://127.0.0.1:41000/token/0123456789abcdef0123456789abcdef/index.html"
let folder = "http://127.0.0.1:41000/token/0123456789abcdef0123456789abcdef/"

test("the folder of the session is the page's own, on the app's loopback only") {
  check(LightPageRules.prefix(of: page) == folder, "\(String(describing: LightPageRules.prefix(of: page)))")
  check(LightPageRules.prefix(of: "https://127.0.0.1:41000/token/s/index.html") == nil, "https")
  check(LightPageRules.prefix(of: "http://example.com:41000/token/s/index.html") == nil, "another host")
  check(LightPageRules.prefix(of: "http://127.0.0.1/token/s/index.html") == nil, "no port")
  check(LightPageRules.prefix(of: "http://127.0.0.1:41000/index.html") == nil, "no session folder")
  check(LightPageRules.prefix(of: "http://127.0.0.1:41000/token/s/index.html?x=1") == nil, "a query")
  check(LightPageRules.prefix(of: "not a url") == nil, "not a URL")
}

test("the session's own files load; nothing outside its folder, written or encoded") {
  for name in ["index.html", "light.js", "light.css", "vorqalux-sender.js", "vorqalux-sender.wasm", "file", "events"] {
    check(LightPageRules.allows(prefix: folder, url: folder + name), name)
  }
  check(LightPageRules.allows(prefix: folder, url: folder + "light.json?x=1"), "a query of its own")
  check(!LightPageRules.allows(prefix: folder, url: folder + "../other/index.html"), "a dot segment")
  check(!LightPageRules.allows(prefix: folder, url: folder + "%2E%2E/other/index.html"), "an encoded dot segment")
  check(!LightPageRules.allows(prefix: folder, url: folder + "./x/.."), "a dot segment at the end")
  check(!LightPageRules.allows(prefix: folder, url: "http://127.0.0.1:41000/token/other/index.html"), "another session")
  check(!LightPageRules.allows(prefix: folder, url: "https://vorqalux.com"), "a site")
}

test("the reasons Flutter reads (pigeon/light_page_api.dart, lightPageClosedOf)") {
  check(LightPageRules.closedByUser == "user")
  check(LightPageRules.closedInBackground == "background")
  check(LightPageRules.closedRendererGone == "rendererGone")
  check(LightPageRules.closedError == "error")
}

test("the page script answers a file input and a dropped file, and never clicks") {
  let script = LightPageRules.chooserScript
  check(script.contains("HTMLInputElement.prototype.click = function () {"))
  check(script.contains("if (this.type === 'file') {"))
  check(script.contains("return click.call(this);"), "other inputs keep their click")
  check(script.contains("window.addEventListener('drop',"))
  check(script.contains("if (typeof window.immuchChooserRefused === 'function') window.immuchChooserRefused();"))
  check(script.contains("JSON.stringify({ type: 'chooser' })"))
  check(!script.contains(".click()"), "the script clicks nothing")
  check(!script.contains("dispatchEvent"), "the script makes no event")
}

/// The listener of [type] in the page script, from its addEventListener to its "}, true);"
func handler(_ script: String, _ type: String) -> String {
  guard let start = script.range(of: "window.addEventListener('\(type)', (event) => {"),
    let end = script.range(of: "}, true);", range: start.upperBound..<script.endIndex)
  else { return "" }
  return String(script[start.lowerBound..<end.upperBound])
}

test("a dragged or dropped file stops at the window, in capture, before the element's own listener") {
  let script = LightPageRules.chooserScript
  for type in ["dragover", "drop"] {
    let body = handler(script, type)
    check(!body.isEmpty, "\(type): its listener in capture")
    check(body.contains("if (!files(event)) return;"), "\(type): files only")
    check(body.contains("event.preventDefault();"), "\(type): the browser's handling prevented")
    check(body.contains("event.stopImmediatePropagation();"), "\(type): the element never reached")
  }
  check(handler(script, "drop").contains("refuse();"), "a drop is answered")
  check(!handler(script, "dragover").contains("refuse();"), "a drag over the page is not")
}

test("the view controller: the script at document start, the screen given back, the page closed in the background") {
  guard CommandLine.arguments.count > 1,
    let controller = try? String(contentsOfFile: CommandLine.arguments[1], encoding: .utf8)
  else {
    check(false, "run.sh passes the path of LightPageViewController.swift")
    return
  }
  check(
    controller.contains(
      "WKUserScript(source: LightPageRules.chooserScript, injectionTime: .atDocumentStart, forMainFrameOnly: true)"))
  check(controller.contains("UIApplication.didEnterBackgroundNotification"))
  check(controller.contains("UIApplication.shared.isIdleTimerDisabled = idleTimerBefore"))
  check(controller.contains("screen?.brightness = before"))
  check(controller.contains("override var prefersStatusBarHidden: Bool { true }"))
  check(controller.contains("override var prefersHomeIndicatorAutoHidden: Bool { true }"))
  check(controller.contains("func webViewWebContentProcessDidTerminate("))
  check(controller.contains(".nonPersistent()"), "nothing kept between sendings")
  check(!controller.contains("WKScriptMessageHandler"), "the page talks to the app over HTTP only")
  check(!controller.contains("evaluateJavaScript"), "the host never drives the page")
}

test("the view controller: a closing while the page is still coming, a page asked of a closing one, VoiceOver") {
  guard CommandLine.arguments.count > 1,
    let controller = try? String(contentsOfFile: CommandLine.arguments[1], encoding: .utf8)
  else {
    check(false, "run.sh passes the path of LightPageViewController.swift")
    return
  }
  // UIKit ignores a dismiss during the presentation and never calls its completion: Flutter told at once, the page
  // dismissed once it shows
  check(controller.contains("if !appeared {"), "a closing before the page appeared")
  check(controller.contains("leaveWhenShown = true"))
  check(controller.contains("appeared = true"))
  check(controller.contains("if leaveWhenShown {"), "viewDidAppear dismisses the page closed while it came")
  // Review 2, R10: the dismiss itself, under that test, in viewDidAppear
  let appear = controller.range(of: "override func viewDidAppear(_ animated: Bool) {").map { start in
    String(controller[start.upperBound...]).components(separatedBy: "\n  override func ")[0]
  } ?? ""
  let early = appear.range(of: "if leaveWhenShown {").map { String(appear[$0.upperBound...].prefix(200)) } ?? ""
  check(
    early.contains("leaveWhenShown = false\n      dismiss(animated: false)\n      return"), "the early page dismissed")
  // A page asked of a closing page ends at once instead of loading in no web view
  let show = controller.range(of: "func show(url: URL, prefix: String, viewing: Int64) {").map {
    String(controller[$0.upperBound...].prefix(400))
  } ?? ""
  check(show.contains("guard !closed else {"), "show(url:) of a closed page")
  check(show.contains("onCloseOf(viewing, LightPageRules.closedError)"), "the new viewing ends with an error")
  // VoiceOver's escape (two fingers, a Z) closes the page as the swipe does
  check(controller.contains("override func accessibilityPerformEscape() -> Bool {"))
}

test("the page loads once its web view has a size, never in viewDidLoad") {
  guard CommandLine.arguments.count > 1,
    let controller = try? String(contentsOfFile: CommandLine.arguments[1], encoding: .utf8)
  else {
    check(false, "run.sh passes the path of LightPageViewController.swift")
    return
  }
  // The element's first layout is the screen's; once, on the iOS 16.4 simulator (run 50724533118), a page loaded before
  // the web view had a size planned a frame of 1 x 1 px and never planned again
  let didLoad = controller.range(of: "override func viewDidLoad() {").map { start in
    String(controller[start.upperBound...]).components(separatedBy: "\n  override func ")[0]
  } ?? ""
  check(!didLoad.isEmpty, "viewDidLoad")
  check(!didLoad.contains(".load("), "no load before the web view has its size")
  check(controller.contains("override func viewDidLayoutSubviews() {"))
  check(controller.contains("web.bounds.width >= 1, web.bounds.height >= 1"), "loads once the web view is sized")
  check(controller.contains("pendingURL = url"), "a page asked before the first load replaces it")
}

// Review 2, note 3: UIKit refuses to present over a view controller that is itself being presented or dismissed, or
// whose view is in no window; the page then never loads and Dart's openLight never ends
test("a page is presented only where UIKit takes it; elsewhere the open ends at once with an error") {
  check(LightPageRules.presentable(beingPresented: false, beingDismissed: false, inWindow: true), "a settled screen")
  check(!LightPageRules.presentable(beingPresented: true, beingDismissed: false, inWindow: true), "being presented")
  check(!LightPageRules.presentable(beingPresented: false, beingDismissed: true, inWindow: true), "being dismissed")
  check(!LightPageRules.presentable(beingPresented: false, beingDismissed: false, inWindow: false), "in no window")
  guard CommandLine.arguments.count > 2,
    let api = try? String(contentsOfFile: CommandLine.arguments[2], encoding: .utf8)
  else {
    check(false, "run.sh passes the path of LightPageApiImpl.swift")
    return
  }
  // LightPageApiImpl.open asks the rule of the top view controller before it presents, and ends the open otherwise
  let open = api.range(of: "func open(pageUrl: String, viewing: Int64, raiseBrightness: Bool) throws {").map {
    String(api[$0.upperBound...]).components(separatedBy: "\n  func ")[0]
  } ?? ""
  let rule = open.range(of: "LightPageRules.presentable(")
  let present = open.range(of: "presenter.present(page, animated: true)")
  check(rule != nil && present != nil && rule!.lowerBound < present!.lowerBound, "the rule before the present")
  check(open.contains("beingPresented: presenter.isBeingPresented"))
  check(open.contains("beingDismissed: presenter.isBeingDismissed"))
  check(open.contains("inWindow: presenter.viewIfLoaded?.window != nil"))
  let refused = rule.map { String(open[$0.upperBound...].prefix(400)) } ?? ""
  check(
    refused.contains("else {\n      tell(LightPageRules.closedError, viewing)\n      return"), "ended with an error")
}

// MARK: - Run

for (name, body) in tests {
  currentTest = name
  let before = failures
  body()
  print("\(failures == before ? "ok  " : "FAIL") \(name)")
}
print("\(tests.count) tests, \(checks) checks, \(failures) failed")
exit(failures == 0 ? 0 : 1)
