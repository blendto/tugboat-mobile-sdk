# The Swift host (`Tugboat`): the engine host, the UIKit and SwiftUI adapter,
# capture and the network helpers. Published to CocoaPods trunk from tag
# `apple-host-v<version>` (publish-apple-sdk.yml, removed: trunk is read-only from December 2, 2026,
# and iOS ships through the SwiftPM mirror, publish-apple-swiftpm.yml). The same sources as the
# `Tugboat` target in Package.swift. `s.version` is the last version published to
# trunk (0.1.3); `TugboatVersion.current` may be newer, and those newer entries ship
# vendored in the React Native package, not as a pod. The dependencies are exact: the
# host needs TugboatCaptureRuntime 0.2.0's maskSupplier capture. The pod pins the trunk
# engine, TugboatSessionEngine 0.1.1, which rejects the `errorBodyDenyUrls`,
# `errorBodyUrls` and `requestUrls` fields: a pod build of these sources with error-body
# URL rules set drops the whole network call (it fails closed, nothing leaks).
Pod::Spec.new do |s|
  s.name             = 'Tugboat'
  s.version          = '0.1.3'
  s.summary          = 'Tugboat session capture for iOS apps.'
  s.homepage         = 'https://github.com/blendto/tugboat-mobile-sdk'
  s.license          = { :type => 'AGPL-3.0-only', :file => 'LICENSE' }
  s.author           = { 'Tugboat' => 'dev@bijatech.com' }
  s.source           = { :git => 'https://github.com/blendto/tugboat-mobile-sdk.git', :tag => "apple-host-v#{s.version}" }
  s.ios.deployment_target = '15.0'
  s.swift_version    = '5.9'
  s.static_framework = true
  s.source_files     = 'platforms/apple/Sources/Tugboat/**/*.swift'
  s.resource_bundles = { 'TugboatPrivacy' => ['platforms/apple/Sources/Tugboat/PrivacyInfo.xcprivacy'] }
  s.dependency 'TugboatSessionEngine', '0.1.1'
  s.dependency 'TugboatCaptureRuntime', '0.2.0'
  s.frameworks       = 'UIKit', 'SwiftUI'
  s.pod_target_xcconfig = {
    'DEFINES_MODULE' => 'YES',
  }
end
