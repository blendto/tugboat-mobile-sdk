// swift-tools-version: 5.9
import PackageDescription

// The Flutter plugin as a Swift package (Flutter 3.44 and later use Swift Package
// Manager by default). `tugboat.podspec` builds the same sources for apps that
// still use CocoaPods.
//
// TugboatCaptureRuntime and TugboatImageCoreBridge are verbatim copies of
// platforms/apple/Sources and core/image-processing, made by
// tool/ci/vendor-flutter-ios.sh. They are compiled here rather than taken from
// CocoaPods trunk, which is read-only from December 2, 2026.
let package = Package(
  name: "tugboat",
  platforms: [
    .iOS("15.0"),
  ],
  products: [
    .library(name: "tugboat", targets: ["tugboat"]),
  ],
  dependencies: [
    .package(name: "FlutterFramework", path: "../FlutterFramework"),
  ],
  targets: [
    .target(
      name: "tugboat",
      dependencies: [
        "TugboatCaptureRuntime",
        .product(name: "FlutterFramework", package: "FlutterFramework"),
      ],
      resources: [
        .process("PrivacyInfo.xcprivacy"),
      ]
    ),
    .target(
      name: "TugboatCaptureRuntime",
      dependencies: ["TugboatImageCoreBridge"]
    ),
    // The Objective-C++ bridge and the C++17 image core it calls (C ABI).
    .target(
      name: "TugboatImageCoreBridge",
      cxxSettings: [
        .headerSearchPath("image-core/include"),
      ],
      linkerSettings: [
        .linkedLibrary("c++"),
      ]
    ),
  ],
  cxxLanguageStandard: .cxx17
)
