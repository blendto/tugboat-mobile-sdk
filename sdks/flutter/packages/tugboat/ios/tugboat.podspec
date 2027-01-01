#
# To learn more about a Podspec see http://guides.cocoapods.org/syntax/podspec.html.
# Run `pod lib lint tugboat.podspec` to validate before publishing.
#
# For apps that still use CocoaPods. Swift Package Manager builds the same sources
# from tugboat/Package.swift. The capture runtime is vendored under tugboat/Sources
# (tool/ci/vendor-flutter-ios.sh) and compiled into this one pod, so no CocoaPods
# trunk pod is involved: trunk is read-only from December 2, 2026.
#
Pod::Spec.new do |s|
  s.name             = 'tugboat'
  s.version          = '0.13.5'
  s.summary          = 'Screenshot-based session replay with compact interaction anchors for Tugboat.'
  s.description      = <<-DESC
    Flutter adapter for Tugboat session replay. Native CPU capture is experimental
opt-in on Android (PixelCopy) and iOS (live Flutter layer). The default remains
Flutter RepaintBoundary. Android loads capture-runtime from Maven Central. iOS
compiles the vendored Apple capture runtime and requires iOS 15.
                       DESC
  s.homepage         = 'https://github.com/blendto/tugboat-mobile-sdk'
  s.license          = { :file => '../LICENSE' }
  s.author           = { 'Tugboat' => 'dev@bijatech.com' }
  s.source           = { :path => '.' }
  s.dependency 'Flutter'
  s.platform = :ios, '15.0'
  s.static_framework = true
  s.swift_version = '5.9'
  s.source_files = 'tugboat/Sources/**/*.{swift,h,mm,cpp}'
  s.public_header_files = 'tugboat/Sources/TugboatImageCoreBridge/include/*.h'
  s.private_header_files = 'tugboat/Sources/TugboatImageCoreBridge/image-core/include/**/*.h'
  # A static pod has no bundle of its own, so the manifest ships in a resource bundle.
  s.resource_bundles = { 'tugboat_privacy' => ['tugboat/Sources/tugboat/PrivacyInfo.xcprivacy'] }
  s.libraries = 'c++'
  s.frameworks = 'UIKit', 'ImageIO', 'CoreGraphics', 'UniformTypeIdentifiers'
  s.pod_target_xcconfig = {
    'DEFINES_MODULE' => 'YES',
    'CLANG_CXX_LANGUAGE_STANDARD' => 'c++17',
    'CLANG_CXX_LIBRARY' => 'libc++',
    'HEADER_SEARCH_PATHS' => '$(inherited) "$(PODS_TARGET_SRCROOT)/tugboat/Sources/TugboatImageCoreBridge/include" "$(PODS_TARGET_SRCROOT)/tugboat/Sources/TugboatImageCoreBridge/image-core/include"',
    'EXCLUDED_ARCHS[sdk=iphonesimulator*]' => 'i386',
  }
end
