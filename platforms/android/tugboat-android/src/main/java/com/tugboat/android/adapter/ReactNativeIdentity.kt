package com.tugboat.android.adapter

import android.view.View

/**
 * Path identity for React Native views (`docs/design/capture-and-fingerprint.md`,
 * "React Native canonicalization"). Pure functions; the React Native SDK
 * installs them with [TugboatAdapters.setViewTokenMapper] and
 * [TugboatAdapters.setViewNameProvider].
 */
@TugboatAdapterApi
object ReactNativeIdentity {
    private const val PRESSABLE = "Pressable"
    private const val TEXT_INPUT = "TextInput"
    private const val SWITCH = "Switch"
    private const val SCROLLABLE = "Scrollable"
    private const val IMAGE = "Image"
    private const val TEXT = "Text"
    private const val VIEW = "View"
    private const val NODE = "Node"

    private const val PLATFORM_PREFIX = "android."

    /**
     * Native React Native classes to portable role tokens, matched by class
     * name so this library needs no React Native dependency. A subclass takes
     * its nearest listed ancestor's token.
     */
    private val classTokens = mapOf(
        "com.facebook.react.views.textinput.ReactEditText" to TEXT_INPUT,
        "com.facebook.react.views.switchview.ReactSwitch" to SWITCH,
        "com.facebook.react.views.scroll.ReactScrollView" to SCROLLABLE,
        "com.facebook.react.views.scroll.ReactHorizontalScrollView" to SCROLLABLE,
        "com.facebook.react.views.scroll.ReactNestedScrollView" to SCROLLABLE,
        "com.facebook.react.views.image.ReactImageView" to IMAGE,
        "com.facebook.react.views.text.ReactTextView" to TEXT,
                "com.facebook.react.views.view.ReactViewGroup" to VIEW,
    )
    // React Native 0.88.1 names no other text view class. With `enablePreparedTextLayout` on (off
    // by default) text is a `PreparedLayoutTextView`, a ViewGroup: it reads as `Node` and is not kept.

    private val classCache = HashMap<Class<*>, String>()

    /**
     * The mapper for [TugboatAdapters.setViewTokenMapper]: [roleToken] for a view [isReactNativeView]
     * accepts, null for any other view. The host decides what a React Native view is (the React
     * Native module asks the Fabric mount registry); this library has no React Native dependency.
     */
    @JvmStatic
    fun mapper(isReactNativeView: (View) -> Boolean): (View) -> String? =
        { view -> if (isReactNativeView(view)) roleToken(view) else null }

    /**
     * The role token of [view], which the caller knows is a React Native view. A tap target is
     * `Pressable` (clickable or long-clickable, which is what `Pressable` and `Touchable*` set);
     * a plain view is `View`; a React Native view of any other class (`react-native-svg`, a
     * map) is `Node`. Does not decide whether [view] is one: see [mapper].
     */
    @JvmStatic
    fun roleToken(view: View): String {
        val base = baseToken(view.javaClass)
        return if ((base == VIEW || base == NODE) && (view.isClickable || view.isLongClickable)) PRESSABLE else base
    }

    private fun baseToken(type: Class<*>): String = synchronized(classCache) {
        classCache.getOrPut(type) { resolve(type) }
    }

    /** The nearest listed class's token, else `Node`. */
    private fun resolve(start: Class<*>): String {
        var type: Class<*>? = start
        while (type != null && !type.name.startsWith(PLATFORM_PREFIX)) {
            classTokens[type.name]?.let { return it }
            type = type.superclass
        }
        return NODE
    }

    /**
     * A `testID` as a path name, or null when it is not usable (the spec's
     * floor until BLE-631, tested on the raw value): (a) empty; (b) all
     * digits (a trailing `#<digits>` is an ordinal to consumers); (c) four or
     * more digits in a row; (d) a UUID; (e) sixteen or more hex digits in a
     * row; (f) an `@`; (g) longer than 64 UTF-8 bytes (not characters). A backstop, not a
     * guarantee:
     * `checkout-jane-doe` passes, so an app that builds `testID`s from user
     * data turns `identity.testIdInPath` off.
     */
    @JvmStatic
    fun usableTestId(raw: String?): String? {
        if (raw.isNullOrEmpty()) return null
        if (ALL_DIGITS.matches(raw) || DIGIT_RUN.containsMatchIn(raw) || UUID.containsMatchIn(raw)) return null
        if (HEX_RUN.containsMatchIn(raw) || '@' in raw) return null
        if (raw.toByteArray(Charsets.UTF_8).size > MAX_BYTES) return null
        return raw
    }

    private const val MAX_BYTES = 64
    private val ALL_DIGITS = Regex("[0-9]+")
    private val DIGIT_RUN = Regex("[0-9]{4,}")
    private val HEX_RUN = Regex("[0-9a-fA-F]{16,}")
    private val UUID = Regex("[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}")
}
