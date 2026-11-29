# Tugboat network capture decides per client from the building call's stack frames
# (TugboatNetwork.isInternalClient). R8 would rename these classes and inline
# getOkHttpClient(), so the checks could never match in a minified release build.
# A -keep without allowoptimization keeps the name and stops the inlining.
-keep class com.facebook.react.modules.network.OkHttpClientProvider {
    *** getOkHttpClient(...);
}
-keepnames class com.facebook.react.modules.fresco.FrescoModule
-keepnames class expo.modules.image.okhttp.ExpoImageOkHttpClientGlideModule
