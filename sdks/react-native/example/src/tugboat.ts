import { Linking, Platform, Settings } from 'react-native';
import { Tugboat } from '@tugboat-ai/react-native';

/**
 * Starts the SDK once. The collector is the local capture collector:
 * `python3 tool/dev/capture-collector/capture_collector.py --port 3000 --out <dir>`
 * and `adb reverse tcp:3000 tcp:3000` on Android. The iOS simulator shares the Mac's
 * network; `127.0.0.1`, not `localhost`, which can resolve to another process on IPv6.
 */
// iOS: `-tugboatCollectorPort <port>` on the launch command line moves the collector (the mask level lab, BLE-781).
const COLLECTOR_URL =
  Platform.OS === 'ios' ? `http://127.0.0.1:${Settings.get('tugboatCollectorPort') ?? 3000}` : 'http://localhost:3000';

/**
 * The mask level lab (`tools/maskdrive.py --level`) picks the level with the launch URL, for example
 * `tugboat-lab://start?maskLevel=allText`, so one build serves every level. A normal launch has no URL and
 * gets the default. Any value is handed to `Tugboat.start`, which treats an unknown one as the default.
 */
async function launchMaskLevel(): Promise<string | undefined> {
  // iOS: `xcrun simctl launch ... -tugboatMaskLevel <level>` (`tools/run-mask-levels-ios.sh`), no URL needed.
  const argument = Platform.OS === 'ios' ? Settings.get('tugboatMaskLevel') : undefined;
  if (typeof argument === 'string') return argument;
  try {
    const match = /[?&]maskLevel=([^&#]*)/.exec((await Linking.getInitialURL()) ?? '');
    return match ? decodeURIComponent(match[1]) : undefined;
  } catch {
    return undefined;
  }
}

export function init(): void {
  void launchMaskLevel().then(start);
}

function start(maskLevel: string | undefined): void {
  Tugboat.start({
    maskLevel: maskLevel as never,
    collector: { baseUrl: COLLECTOR_URL, apiKey: 'rn-example' },
    app: { name: 'Tugboat RN Example' },
    enabled: true,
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
