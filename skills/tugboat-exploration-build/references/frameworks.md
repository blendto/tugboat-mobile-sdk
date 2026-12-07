# Where the binary lands

Usual output paths and the version source per framework. Confirm against the project's own build config: flavors, custom `outputDir`s, and CI overrides (`--build-number`, `versionCode` from env) move them. The script reads the final values from the binary, so what matters is the path.

| Framework | Android APK | iOS IPA | Version / build come from |
|---|---|---|---|
| Flutter | `build/app/outputs/flutter-apk/app-<variant>.apk` (`flutter build apk --<variant>`) | `build/ios/ipa/*.ipa` (`flutter build ipa --export-method <m>`) | `pubspec.yaml` `version: X.Y.Z+N`, unless `--build-name` / `--build-number` override |
| Native Android (Gradle) | `app/build/outputs/apk/<flavor>/<type>/*.apk` (`./gradlew assemble<Flavor><Type>`) | n/a | `versionName` / `versionCode` in `build.gradle(.kts)` |
| Native iOS (Xcode) | n/a | `xcodebuild -exportArchive -exportPath <dir>` → `<dir>/*.ipa` | `MARKETING_VERSION` / `CURRENT_PROJECT_VERSION` build settings |
| React Native (bare) | `android/app/build/outputs/apk/<type>/app-<type>.apk` | as native iOS, from `ios/*.xcworkspace` | `android/app/build.gradle`; Xcode build settings |
| Expo / EAS | EAS profile with `android.buildType: "apk"`; download from `eas build --json` (`artifacts.buildUrl`) | EAS profile with `distribution: "internal"`; same download | `app.json` / `app.config.*` `version`, `android.versionCode`, `ios.buildNumber` (or EAS `autoIncrement`) |
| Kotlin / Compose Multiplatform | `composeApp/build/outputs/apk/...` (Gradle, as native) | as native iOS, from `iosApp/` | Gradle; Xcode build settings |
| Capacitor / Ionic | `android/app/build/outputs/apk/...` after `npx cap sync` | as native iOS, from `ios/App` | native projects (not `package.json`) |
| .NET MAUI | `bin/Release/net*-android/*-Signed.apk` (`dotnet publish -f net*-android -p:AndroidPackageFormat=apk`) | `bin/Release/net*-ios/ios-arm64/publish/*.ipa` | `ApplicationDisplayVersion` / `ApplicationVersion` in the `.csproj` |
| Unity | Build Settings → Android, "Build App Bundle" off | Xcode project export, then as native iOS | Player Settings `bundleVersion`, `Android.bundleVersionCode`, `iOS.buildNumber` |

Android defaults to `.aab` in several of these (Gradle `bundle*`, EAS production, Unity "Build App Bundle"); switch to APK output or convert with `bundletool build-apks --mode=universal` and unzip `universal.apk`.
