// Measurement only (BLE-726): removes every `testID` JSX attribute and the tab
// bar's `tabBarButtonTestID` option at build time, so the sample app behaves
// like an app that never set one. Enabled by STRIP_TESTID=1 in babel.config.js;
// Metro and Gradle need a cache reset / rerun of the bundle task when it flips.
module.exports = function stripTestId() {
  return {
    visitor: {
      JSXAttribute(path) {
        if (path.node.name && path.node.name.name === 'testID') path.remove();
      },
      ObjectProperty(path) {
        const key = path.node.key;
        if (key && key.name === 'tabBarButtonTestID') path.remove();
      },
    },
  };
};
