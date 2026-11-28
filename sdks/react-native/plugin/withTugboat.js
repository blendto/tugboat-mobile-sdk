'use strict';

const NEW_ARCH_MESSAGE =
  '@tugboat-ai/react-native needs the New Architecture (a TurboModule and a Fabric component). ' +
  'Remove `newArchEnabled: false` from app.json (Expo SDK 55+ always uses it) or from ' +
  'android/gradle.properties.';

/**
 * Throws when the app config turns the New Architecture off. Exported for tests.
 * @param {{ newArchEnabled?: boolean, android?: { newArchEnabled?: boolean }, ios?: { newArchEnabled?: boolean } }} config
 */
function assertNewArchitecture(config) {
  const off = [config.newArchEnabled, config.android?.newArchEnabled, config.ios?.newArchEnabled].some(
    (v) => v === false,
  );
  if (off) throw new Error(NEW_ARCH_MESSAGE);
}

/** Throws when the Gradle properties turn the New Architecture off. Exported for tests. */
function assertGradlePropertiesNewArchitecture(items) {
  const flag = items.find((i) => i.type === 'property' && i.key === 'newArchEnabled');
  if (flag && String(flag.value) === 'false') throw new Error(NEW_ARCH_MESSAGE);
}

function withTugboat(config) {
  const { withGradleProperties } = require('expo/config-plugins');
  assertNewArchitecture(config);
  return withGradleProperties(config, (c) => {
    assertGradlePropertiesNewArchitecture(c.modResults);
    return c;
  });
}

const pkg = require('../package.json');
module.exports = (config) => {
  const { createRunOncePlugin } = require('expo/config-plugins');
  return createRunOncePlugin(withTugboat, pkg.name, pkg.version)(config);
};
module.exports.assertNewArchitecture = assertNewArchitecture;
module.exports.assertGradlePropertiesNewArchitecture = assertGradlePropertiesNewArchitecture;
