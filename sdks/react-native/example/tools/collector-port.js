// BLE-730: the gate picks a free collector port at run time (3000 may be taken), and a Release
// build embeds the JS bundle, so the example's collector URL is rewritten at build time.
// Enabled by TUGBOAT_COLLECTOR_PORT=<port> in babel.config.js; `src/tugboat.ts` is not touched.
const PORT = process.env.TUGBOAT_COLLECTOR_PORT;
module.exports = function collectorPort() {
  return {
    visitor: {
      StringLiteral(path) {
        const m = /^(http:\/\/(?:127\.0\.0\.1|localhost)):3000(?=$|[/?#])/.exec(path.node.value);
        if (m) path.node.value = `${m[1]}:${PORT}${path.node.value.slice(m[0].length)}`;
      },
    },
  };
};
