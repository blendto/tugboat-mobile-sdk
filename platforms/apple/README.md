# Apple capture runtime

Swift module and CocoaPod `TugboatCaptureRuntime`; versions and history are
in the [CHANGELOG](CHANGELOG.md) (0.2.0 is on CocoaPods trunk). Experimental iOS 15
CPU path: render the live Flutter layer into a bitmap, C++ masks/dHash, and
ImageIO JPEG. Flutter's layer delegate preserves Metal content. The slower
`drawHierarchy` path remains available through `CaptureCoverage.viewHierarchy`
for UIKit platform-view compatibility.

`Package.swift` and `TugboatCaptureRuntime.podspec` live at the repository
root. CocoaPods trunk is read-only from December 2, 2026, and 0.2.0 is the last
trunk release: the Flutter plugin compiles a copy of these sources
(`tool/ci/vendor-flutter-ios.sh`) and the React Native package vendors them at
`npm pack`.

See [apple-development.md](../../docs/integration/apple-development.md).

The native SwiftUI SDK (`Tugboat`) is in [Sources/Tugboat](Sources/Tugboat/README.md)
and its sample app in [Samples/TugboatSwiftUISample](Samples/TugboatSwiftUISample/README.md).

The optional Alamofire adapter is the separate SwiftPM package
[TugboatAlamofire](TugboatAlamofire/README.md).
