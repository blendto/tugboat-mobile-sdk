const path = require('path');
const { getDefaultConfig, mergeConfig } = require('@react-native/metro-config');

// @tugboat-ai/react-native is `file:..`: Metro must watch it, and resolve react and
// react-native from this app only.
const sdk = path.resolve(__dirname, '..');

// The two build-time switches of babel.config.js change the output without changing any file Metro
// hashes, so they go into the cache version (BLE-730).
const config = {
  cacheVersion: `1.0-strip${process.env.STRIP_TESTID || 0}-port${process.env.TUGBOAT_COLLECTOR_PORT || 0}`,
  watchFolders: [sdk],
  resolver: {
    nodeModulesPaths: [path.resolve(__dirname, 'node_modules')],
    extraNodeModules: {
      react: path.resolve(__dirname, 'node_modules/react'),
      'react-native': path.resolve(__dirname, 'node_modules/react-native'),
    },
  },
};

module.exports = mergeConfig(getDefaultConfig(__dirname), config);
