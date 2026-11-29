const plugins = [];
// STRIP_TESTID=1: measurement build without testIDs (BLE-726).
if (process.env.STRIP_TESTID === '1') plugins.push(require('./tools/strip-testid'));
// TUGBOAT_COLLECTOR_PORT=<port>: collector on another host port (BLE-730 gate).
if (process.env.TUGBOAT_COLLECTOR_PORT) plugins.push(require('./tools/collector-port'));

module.exports = {
  presets: ['module:@react-native/babel-preset'],
  plugins,
};
