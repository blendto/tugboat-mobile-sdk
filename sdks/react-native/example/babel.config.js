module.exports = {
  presets: ['module:@react-native/babel-preset'],
  // STRIP_TESTID=1: measurement build without testIDs (BLE-726).
  plugins: process.env.STRIP_TESTID === '1' ? [require('./tools/strip-testid')] : [],
};
