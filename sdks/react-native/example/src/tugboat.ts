import { Linking, Platform, Settings } from 'react-native';
import { Tugboat } from '@tugboat-ai/react-native';

/**
 * Starts the SDK once. The collector is the local capture collector:
 * `python3 tool/dev/capture-collector/capture_collector.py --port 3000 --out <dir>`
 * and `adb reverse tcp:3000 tcp:3000` on Android. The iOS simulator shares the Mac's
 * network; `127.0.0.1`, not `localhost`, which can resolve to another process on IPv6.
 */
const COLLECTOR_URL = Platform.OS === 'ios' ? 'http://127.0.0.1:3000' : 'http://localhost:3000';

/**
 * The device labs configure a launch with `maskLevel` and `collectorPort`, so one build serves every level and a
 * lab can use a collector port of its own. A normal launch has neither and gets the defaults. Any `maskLevel` is
 * handed to `Tugboat.start`, which treats an unknown one as the default.
 * - Android (`tools/maskdrive.py`): the launch URL, `tugboat-lab://start?maskLevel=allText&collectorPort=3780`.
 * - iOS (`tools/run-mask-levels-ios.sh`): the same two names as launch arguments,
 *   `xcrun simctl launch ... -tugboatMaskLevel allText -tugboatCollectorPort 3780`, which the app reads through
 *   `Settings`. A launch URL, when present, wins on both platforms.
 */
export type LaunchParams = { maskLevel?: string; collectorPort?: string };

async function launchParams(): Promise<LaunchParams> {
  const argument = (name: string) => {
    const value = Platform.OS === 'ios' ? Settings.get(`tugboat${name}`) : undefined;
    return value == null ? undefined : String(value);
  };
  let url = '';
  try {
    url = (await Linking.getInitialURL()) ?? '';
  } catch {
    // No URL: the launch arguments, then the defaults.
  }
  const param = (name: string) => {
    const match = new RegExp(`[?&]${name}=([^&#]*)`).exec(url);
    return match ? decodeURIComponent(match[1]) : undefined;
  };
  return {
    maskLevel: param('maskLevel') ?? argument('MaskLevel'),
    collectorPort: param('collectorPort') ?? argument('CollectorPort'),
  };
}

export function init(): void {
  void launchParams().then(start);
}

function start({ maskLevel, collectorPort }: LaunchParams): void {
  Tugboat.start({
    maskLevel: maskLevel as never,
    collector: { baseUrl: collectorPort ? COLLECTOR_URL.replace(/:3000$/, `:${collectorPort}`) : COLLECTOR_URL, apiKey: 'rn-example' },
    app: { name: 'Tugboat RN Example' },
    enabled: true,
    // `true` is for this example only. In an app use `__DEV__` or a build flag: with it on, another app or `adb`
    // can force capture on through the launch extras.
    // Exploration runs (BLE-784): `adb shell am start ... --ez tugboat_emit_scene_inventory true` turns on the scene
    // inventory, and `--es tugboat_collector_base_url http://127.0.0.1:<port>` points a debug build at a local collector.
    deviceFarmOverrides: true,
    // Per-frame masking coverage (`capture_masking`): which masks applied, for the mask lab's device checks.
    captureDiagnostics: true,
    // Focus facts (`focus {kind}`) for the text input lab's device checks (BLE-686); off by default.
    captureFocusChanges: true,
    // Route patterns (BLE-671), matched in native code: a call to /orders/8841 is recorded as
    // /orders/:id. A path no pattern matches is recorded as its path (`networkUnmatchedRoutes: 'path'`, the default).
    networkRoutes: ['/orders/:id', '/users/:userId/addresses'],
  });
}

/** Wrap anything that must never be recorded (card fields, OTP codes, ...). */
export const Sensitive = Tugboat.Sensitive;
