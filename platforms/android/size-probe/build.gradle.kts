// Measurement-only app (BLE-632): one release APK per `-Ptugboat.sizeProbe=<name>`, diffed to get what
// each Tugboat piece adds to an app. Not published, not shipped, not in CI builds (settings.gradle.kts
// includes it only when the property is set). See docs/performance/binary-size-and-cold-start.md.
plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
}

val probe = providers.gradleProperty("tugboat.sizeProbe").get()
val usesTugboat = probe in setOf("android", "android-okhttp", "okhttp", "android-compose", "compose", "full")
val usesOkHttp = probe in setOf("base-okhttp", "android-okhttp", "okhttp", "full", "full-nosdk")
val usesAdapterOkHttp = probe in setOf("okhttp", "full")
val usesCompose = probe in setOf("base-compose", "android-compose", "compose", "full", "full-nosdk")
val usesAdapterCompose = probe in setOf("compose", "full")
if (usesCompose) apply(plugin = "org.jetbrains.kotlin.plugin.compose")

android {
    namespace = "com.tugboat.probe"
    compileSdk = 36
    defaultConfig {
        applicationId = "com.tugboat.probe"
        minSdk = 24
        targetSdk = 36
        versionCode = 1
        versionName = "1.0"
        manifestPlaceholders["activity"] = if (usesCompose) ".ComposeProbeActivity" else ".ProbeActivity"
    }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_11
        targetCompatibility = JavaVersion.VERSION_11
    }
    kotlinOptions { jvmTarget = "11" }
    sourceSets.getByName("main") {
        java.srcDir("src/variants/$probe/java")
        // The SDK's own manifest adds INTERNET; its no-SDK twin declares it so the loopback collector can bind.
        if (probe == "full-nosdk") manifest.srcFile("src/variants/full-nosdk/AndroidManifest.xml")
        if (usesTugboat) java.srcDir("src/tugboat/java")
        if (usesCompose) java.srcDir("src/composeActivity/java")
        if (probe == "full" || probe == "full-nosdk") java.srcDir("src/startup/java")
    }
    // One APK per ABI: the closest local stand-in for what a store delivers to a device
    // (bundletool is not installed here). The universal APK is kept for the all-ABI total.
    splits {
        abi {
            isEnable = true
            reset()
            include("arm64-v8a", "armeabi-v7a", "x86_64")
            isUniversalApk = true
        }
    }
    buildTypes {
        release {
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"))
            signingConfig = signingConfigs.getByName("debug")
        }
    }
}

dependencies {
    if (probe == "runtime") implementation(project(":capture-runtime"))
    if (usesTugboat) implementation(project(":tugboat-android"))
    if (usesOkHttp) implementation("com.squareup.okhttp3:okhttp:4.12.0")
    if (usesAdapterOkHttp) implementation(project(":tugboat-okhttp"))
    if (usesAdapterCompose) implementation(project(":tugboat-compose"))
    if (usesCompose) {
        implementation(platform("androidx.compose:compose-bom:2025.06.01"))
        implementation("androidx.compose.ui:ui")
        implementation("androidx.compose.foundation:foundation")
        implementation("androidx.compose.material3:material3")
        implementation("androidx.activity:activity-compose:1.9.3")
    }
}
