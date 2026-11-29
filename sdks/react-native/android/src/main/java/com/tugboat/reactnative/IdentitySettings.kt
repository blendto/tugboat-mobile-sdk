package com.tugboat.reactnative

/** `identity.*` from `Tugboat.start`, read by the view-name provider the init provider installs. */
internal class IdentitySettings {
    /** `identity.testIdInPath` (default true): off, no `testID` enters a path or gives an alias. */
    @Volatile
    var testIdInPath: Boolean = true
}

/** One per process: the init provider runs before the module and JavaScript exist. */
internal val identity = IdentitySettings()
