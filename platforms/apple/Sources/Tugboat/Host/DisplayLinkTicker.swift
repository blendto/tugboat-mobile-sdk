#if canImport(UIKit)
import QuartzCore

/// A `CADisplayLink` that ticks only between `start` and `stop`, at about 10
/// per second: the watcher reports at most one frame per 100 ms, so a faster
/// link only wakes the main thread for nothing.
final class DisplayLinkTicker: NSObject, FrameTicker {
  var onTick: (() -> Void)?
  private var link: CADisplayLink?

  func start() {
    guard link == nil else { return }
    let link = CADisplayLink(target: self, selector: #selector(tick))
    if #available(iOS 15, tvOS 15, *) {
      link.preferredFrameRateRange = CAFrameRateRange(minimum: 8, maximum: 15, preferred: 10)
    } else {
      link.preferredFramesPerSecond = 10
    }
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
