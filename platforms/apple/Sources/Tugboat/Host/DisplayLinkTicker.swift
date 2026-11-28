#if canImport(UIKit)
import QuartzCore

/// A `CADisplayLink` that ticks only between `start` and `stop`.
final class DisplayLinkTicker: NSObject, FrameTicker {
  var onTick: (() -> Void)?
  private var link: CADisplayLink?

  func start() {
    guard link == nil else { return }
    let link = CADisplayLink(target: self, selector: #selector(tick))
    link.add(to: .main, forMode: .common)
    self.link = link
  }

  func stop() {
    link?.invalidate()
    link = nil
  }

  @objc private func tick() {
    onTick?()
  }

  deinit {
    link?.invalidate()
  }
}
#endif
