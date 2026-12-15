import Foundation

/// What `Tugboat.start` needs (native SDK note section 3). Everything not
/// here comes from the session engine's defaults (stateful-engine.md
/// section 6).
public struct TugboatConfig {
  public var collector: Collector
  public var app: App
  /// Whether `Tugboat.start` starts a session at once. Off by default, as
  /// Flutter's `TugboatReplayConfig.enabled`: Tugboat stays dormant (no
  /// engine, observers, method exchange, threads, or network; nothing
  /// recorded; the app unchanged) until `Tugboat.activate`. When true, a
  /// session starts at `start` with no `activationRequestId`. Either way,
  /// `Tugboat.deactivate` turns capture off until the next `activate`.
  public var enabled: Bool
  /// Only `allTextAndMedia` exists in this release.
  public var maskLevel: MaskLevel
  /// Records `focus_changed` for text-input focus transitions (engine
  /// capability `focusChanges`).
  public var captureFocusChanges: Bool
  /// Records bounded `capture_diagnostic` events (engine capability
  /// `captureDiagnostics`), as Flutter's `emitCaptureDiagnostics`.
  public var captureDiagnostics: Bool
  /// Takes one more frame of what a tap's network calls rendered (engine
  /// `interaction.resultFrames`, BLE-782), as Flutter's
  /// `TugboatReplayConfig.captureResultFrames`. A call that starts within 1 s
  /// after a pointer release, before the next pointer-down, is caused by that
  /// interaction; once the caused calls have been quiet for 300 ms the engine
  /// requests one frame with trigger `result`, and each caused `network_call`
  /// carries `relatedEventId` and `afterFrame`. Off by default: a contract
  /// change when on (a new frame trigger, new `network_call` envelope fields),
  /// so turn it on only once the collector accepts them.
  public var captureResultFrames: Bool
  /// Reports SwiftUI hosting controllers' appearance as routes until the
  /// first `.tugboatScreen` appears. Installs a one-time method exchange on
  /// `UIViewController` appearance when the first session starts (never
  /// while dormant); set false to rely on `.tugboatScreen` alone. The
  /// exchange is never undone: after `deactivate` or `stop` it forwards to
  /// the original methods and records nothing.
  public var trackHostingControllers: Bool
  /// Opt-in identity for untagged SwiftUI taps from the in-process
  /// accessibility tree (ADR 0010). Off by default; prefer `.tugboatTag`
  /// (optionally `accessibility: true`) on the controls that matter.
  ///
  /// It only changes taps that would otherwise resolve to
  /// `no_actionable_candidate` or to a list cell or scroll view with no
  /// control under it: the tap gets an `AX<Role>#<k>` path segment (role from
  /// the element's traits) or `AXIdentified#<k>` when the app set an
  /// `accessibilityIdentifier`. Only identifiers, traits and frames are read;
  /// labels and values are never read or sent, and the identifier's value is
  /// never sent. Tagged taps and UIKit control taps are unchanged.
  ///
  /// Pros:
  /// - Identity and control type for untagged SwiftUI controls, with no code
  ///   changes.
  /// - App-set accessibility identifiers become reachable: used as path
  ///   evidence now, and as aliases once a filter for data-derived ids exists.
  ///
  /// Cons, measured on one device, iOS 18, Release build:
  /// - Building the tree stalls the main thread once, for up to a few hundred
  ///   milliseconds. It
  ///   runs on the main queue's next turn after the first qualifying tap
  ///   ends; that tap is reported as with the option off.
  /// - The cost starts at the first tree read and cannot be turned off for
  ///   the rest of the process: more main-thread time when scrolling lazy
  ///   stacks and on state updates, higher process CPU, and a few megabytes
  ///   more memory.
  /// - The host app's `@Environment(\.accessibilityEnabled)` becomes true for
  ///   the rest of the process, so UI that adapts to assistive users adapts
  ///   for everyone in that process.
  /// - It relies on an undocumented UIKit side effect of the public
  ///   `accessibilityActivate()`, which Apple can change.
  /// - `accessibilityHitTest(_:)` stays nil, so a tap is matched to the
  ///   smallest element whose frame contains it.
  /// - A lazy-stack hang with the tree built is documented on iOS 26 (Pendo;
  ///   Apple FB21851974).
  ///
  /// It runs only on iOS majors where it was measured (iOS 18); elsewhere it
  /// behaves as `.off` and logs once. `.sampled(rate:)` is drawn once per
  /// process launch. With `.off` the tree is never built or read, even when
  /// VoiceOver is running. Changing this changes identity: sampled-in
  /// processes give some taps a deeper path and a different fingerprint.
  public var swiftUIAccessibilityIdentity: SwiftUIAccessibilityIdentity
  /// Sent on every `session.start` when non-blank (omitted when nil or
  /// blank), as Flutter's `TugboatReplayConfig.explorationRunId`. The
  /// activation id is not configuration: it comes from `Tugboat.activate`.
  public var explorationRunId: String?
  /// Keeps collector requests the collector has not yet accepted on disk
  /// (`Application Support/Tugboat/outbox/v1/`, excluded from backup, file
  /// protection `completeUntilFirstUserAuthentication`) and sends them again
  /// after the process restarts, while a later session runs. Off by default.
  /// Entries hold only what is already on the wire: masked JPEGs and the
  /// same JSON bodies, never the API key. A `start` with this false deletes
  /// any pending entries; `Tugboat.clearPendingData()` deletes them at any
  /// time. `enabled` false (dormant) keeps them, and nothing is sent while
  /// dormant.
  public var durableOutbox: Bool
  /// Upper bound on the outbox's size on disk, in bytes (default 20 MiB).
  /// Over it, entries from earlier sessions go first, oldest first, frames
  /// before events; lifecycle posts are removed only by age.
  public var outboxMaxBytes: Int
  /// Upper bound on the number of outbox entries (each frame counts one);
  /// default 1000. Evicts as `outboxMaxBytes` does.
  public var outboxMaxEntries: Int
  /// Entries older than this are deleted unsent (default 72 hours).
  public var outboxMaxAgeMs: Int
  /// Sends of one entry, counted across launches, after which it is deleted
  /// unsent (default 8).
  public var outboxMaxAttempts: Int
  /// The `X-Sdk-Version` of every collector request, for a wrapper (React
  /// Native) that reports its own package version, as Flutter reports its
  /// package's. Nil or blank: this library's version.
  public var sdkVersion: String?
  /// JPEG pixels per point of a replay frame, before `degradedCaptureScale`
  /// (Flutter's `TugboatReplayConfig.capturePixelRatio`). Default 0.75: a
  /// 393 x 852 pt window gives 295 x 639 px frames. Higher is sharper and
  /// costs more capture time, memory and upload bytes, and fewer frames fit
  /// the engine's 8 MiB of frames waiting to upload. Never above the
  /// screen's own scale (frames are not upscaled), and at most 4.0. A
  /// non-finite, zero or negative value is the default, with a warning when
  /// a session starts. Mask rectangles and pointer positions do not depend on it.
  public var capturePixelRatio: Double
  /// Lowers `capturePixelRatio` so a frame is at most this many pixels wide
  /// (before `degradedCaptureScale`), as Flutter's `captureMaxWidth`, for the
  /// key window's width when the capture is requested. Nil (the default),
  /// zero or negative: no limit.
  public var captureMaxWidth: Int?
  /// As `captureMaxWidth`, for the frame's height (Flutter's `captureMaxHeight`).
  public var captureMaxHeight: Int?
  /// Multiplies `capturePixelRatio` while the screenshot budget (60 ms per
  /// 5 s) is exceeded: the engine's `capture.degradedScale`, Flutter's
  /// `degradedCaptureScale`. Default 0.8; a value outside (0, 1] is the
  /// default, with a warning when a session starts.
  public var degradedCaptureScale: Double
  /// Error tracking (`Tugboat.captureException` and uncaught `NSException`
  /// capture). Nil (the default): off, and `captureException` records
  /// nothing. Set it, for example to `ErrorTracking()`, to record handled
  /// errors; `autocapture` is still off by default. Do not set it until your
  /// collector accepts `error` events: today's collector rejects a whole
  /// event batch that holds one.
  public var errorTracking: ErrorTracking?

  public init(
    collector: Collector,
    app: App,
    enabled: Bool = false,
    maskLevel: MaskLevel = .allTextAndMedia,
    captureFocusChanges: Bool = false,
    captureDiagnostics: Bool = false,
    captureResultFrames: Bool = false,
    trackHostingControllers: Bool = true,
    swiftUIAccessibilityIdentity: SwiftUIAccessibilityIdentity = .off,
    explorationRunId: String? = nil,
    durableOutbox: Bool = false,
    outboxMaxBytes: Int = 20 * 1024 * 1024,
    outboxMaxEntries: Int = 1000,
    outboxMaxAgeMs: Int = 72 * 60 * 60 * 1000,
    outboxMaxAttempts: Int = 8,
    sdkVersion: String? = nil,
    capturePixelRatio: Double = 0.75,
    captureMaxWidth: Int? = nil,
    captureMaxHeight: Int? = nil,
    degradedCaptureScale: Double = 0.8,
    errorTracking: ErrorTracking? = nil
  ) {
    self.collector = collector
    self.app = app
    self.enabled = enabled
    self.maskLevel = maskLevel
    self.captureFocusChanges = captureFocusChanges
    self.captureDiagnostics = captureDiagnostics
    self.captureResultFrames = captureResultFrames
    self.trackHostingControllers = trackHostingControllers
    self.swiftUIAccessibilityIdentity = swiftUIAccessibilityIdentity
    self.explorationRunId = explorationRunId
    self.durableOutbox = durableOutbox
    self.outboxMaxBytes = outboxMaxBytes
    self.outboxMaxEntries = outboxMaxEntries
    self.outboxMaxAgeMs = outboxMaxAgeMs
    self.outboxMaxAttempts = outboxMaxAttempts
    self.sdkVersion = sdkVersion
    self.capturePixelRatio = capturePixelRatio
    self.captureMaxWidth = captureMaxWidth
    self.captureMaxHeight = captureMaxHeight
    self.degradedCaptureScale = degradedCaptureScale
    self.errorTracking = errorTracking
  }

  /// How errors are recorded (`error` evidence events).
  public struct ErrorTracking {
    /// Records uncaught Objective-C exceptions (`NSException`) as fatal
    /// errors: Tugboat chains `NSSetUncaughtExceptionHandler` (the handler
    /// installed before it still runs, and the app still crashes), writes
    /// the error to disk synchronously and sends it on the next launch. Off
    /// by default. Swift runtime traps (`fatalError`, a force unwrap of nil)
    /// and signals are not exceptions and are not recorded.
    public var autocapture: Bool
    /// Whether exception messages (`NSException.reason`, an error's
    /// description) are sent. Messages can hold user data.
    public var messages: Messages
    /// The build id sent with every error: what its stacks are symbolicated
    /// against later. Nil or blank (the default): the main executable's
    /// Mach-O `LC_UUID`, as `dwarfdump --uuid` prints it for the app's dSYM.
    /// Pass your own when you upload symbols under another id.
    public var buildId: String?

    public init(autocapture: Bool = false, messages: Messages = .keep, buildId: String? = nil) {
      self.autocapture = autocapture
      self.messages = messages
      self.buildId = buildId
    }

    public enum Messages {
      /// Sent, cut to 1024 UTF-16 units (the default).
      case keep
      /// Never sent.
      case drop
    }
  }

  /// The collector the SDK delivers to. `.init(apiKey:)` delivers to
  /// Tugboat's collector, `defaultBaseURL`.
  public struct Collector: CustomStringConvertible {
    /// Tugboat's collector, `https://collector.gettugboat.com`.
    public static let defaultBaseURL = URL(string: "https://collector.gettugboat.com")!

    /// For example `https://collector.example.com`; request paths are
    /// resolved against it.
    public var baseURL: URL
    public var apiKey: String

    public init(baseURL: URL = Collector.defaultBaseURL, apiKey: String) {
      self.baseURL = baseURL
      self.apiKey = apiKey
    }

    /// Never prints the API key.
    public var description: String {
      "Collector(baseURL: \(baseURL.absoluteString))"
    }
  }

  /// The app as the collector files it. Every field is required: the
  /// collector rejects a `session_start` without the version and build
  /// number, so `Tugboat.start` refuses the configuration (and logs why)
  /// when one is blank.
  public struct App {
    public var name: String
    public var version: String
    public var buildNumber: String
    /// The bundle identifier. Also sent as the `X-App-Id` header.
    public var appId: String
    /// Stable per install. Optional: when blank the SDK mints a random UUID
    /// on first launch (seeded with `identifierForVendor`, which survives a
    /// reinstall while another app from the same vendor stays installed) and
    /// keeps it in its own file under the app support directory, where
    /// Flutter keeps it (a plain app file: removing app data removes it).
    /// A non-blank id the app passes wins over the SDK's.
    public var installationId: String

    public init(name: String, version: String, buildNumber: String, appId: String, installationId: String = "") {
      self.name = name
      self.version = version
      self.buildNumber = buildNumber
      self.appId = appId
      self.installationId = installationId
    }
  }

  /// What screenshots mask before they are encoded.
  public enum MaskLevel {
    /// Text (UIKit text views and SwiftUI text layers), media (images), and
    /// fail-closed bounds for content the SDK cannot see into (web views,
    /// representables, renderers); the whole frame when the screen cannot
    /// be enumerated with confidence.
    case allTextAndMedia
    /// Text only: every text view and every editable field. Images and views
    /// the SDK does not classify are not masked. Content the SDK cannot see
    /// into (web views, representables, renderers) and `.tugboatSensitive`
    /// marks stay masked, as does the whole frame when the screen cannot be
    /// enumerated with confidence.
    case allText
    /// Secure inputs only: a text field or text view with `isSecureTextEntry`,
    /// an email or phone `keyboardType`, or an email, phone or password
    /// `textContentType`. Other text and images are not masked. The same
    /// content as `allText` stays masked: what the SDK cannot see into,
    /// sensitive marks and the whole-frame fallbacks.
    case sensitiveInputsOnly
  }
}
