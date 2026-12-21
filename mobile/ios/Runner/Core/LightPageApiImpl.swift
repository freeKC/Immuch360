import UIKit

/// The page of a sending by light on iPhone and iPad (lot VQ5-IOS-SEND): [LightPageViewController] full screen over the
/// Flutter view, opened and closed by pigeon (pigeon/light_page_api.dart), its closing told back with the number of its
/// viewing. Pigeon calls it on the main thread.
final class LightPageApiImpl: LightPageHostApi {
  private let events: LightPageEvents
  private weak var current: LightPageViewController?

  init(events: LightPageEvents) {
    self.events = events
  }

  func open(pageUrl: String, viewing: Int64, raiseBrightness: Bool) throws {
    guard let url = URL(string: pageUrl), let prefix = LightPageRules.prefix(of: pageUrl) else {
      tell(LightPageRules.closedError, viewing)
      return
    }
    if let page = current {
      // A page still shows: it takes the new one, its own viewing ends as the user's
      page.show(url: url, prefix: prefix, viewing: viewing)
      return
    }
    // UIKit refuses a presentation over a view controller that is being presented or dismissed, or whose view is in no
    // window, and then the page never loads: the open ends at once instead of never
    guard let presenter = topViewController(),
      LightPageRules.presentable(
        beingPresented: presenter.isBeingPresented,
        beingDismissed: presenter.isBeingDismissed,
        inWindow: presenter.viewIfLoaded?.window != nil)
    else {
      tell(LightPageRules.closedError, viewing)
      return
    }
    let page = LightPageViewController(url: url, prefix: prefix, viewing: viewing, raiseBrightness: raiseBrightness)
    page.onClose = { [weak self] reason, viewing in self?.tell(reason, viewing) }
    current = page
    NSLog("LIGHTPROBE \(String(format: "%.3f", ProcessInfo.processInfo.systemUptime)) present")
    presenter.present(page, animated: true) {
      NSLog("LIGHTPROBE \(String(format: "%.3f", ProcessInfo.processInfo.systemUptime)) presented")
    }
  }

  func close() throws {
    current?.close()
  }

  func screen() throws -> LightPageScreen {
    let screen = keyWindow()?.windowScene?.screen ?? UIScreen.main
    return LightPageScreen(
      scale: Double(screen.scale),
      nativeScale: Double(screen.nativeScale),
      nativeWidth: Int64(screen.nativeBounds.width.rounded()),
      nativeHeight: Int64(screen.nativeBounds.height.rounded()),
      systemVersion: UIDevice.current.systemVersion
    )
  }

  private func tell(_ reason: String, _ viewing: Int64) {
    events.closed(reason: reason, viewing: viewing) { _ in }
  }

  private func keyWindow() -> UIWindow? {
    let windows = UIApplication.shared.connectedScenes
      .compactMap { $0 as? UIWindowScene }
      .flatMap { $0.windows }
    return windows.first(where: { $0.isKeyWindow }) ?? windows.first
  }

  private func topViewController() -> UIViewController? {
    var top = keyWindow()?.rootViewController
    while let presented = top?.presentedViewController {
      top = presented
    }
    return top
  }
}
