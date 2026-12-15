import { Tugboat } from '@tugboat-ai/react-native';

/**
 * The three kinds of JavaScript error the SDK records (BLE-658). The Errors screen runs them from buttons,
 * and a launch with `errorDemo` (see `src/tugboat.ts`) runs one or all of them after `Tugboat.start`.
 */

class PaymentDeclined extends Error {
  constructor(message: string, options?: { cause?: unknown }) {
    super(message, options);
    this.name = 'PaymentDeclined';
  }
}

/** `Tugboat.captureException` with a cause chain and properties: `manual`, handled. */
export function captureHandledError(): void {
  try {
    const timeout = new Error('request timed out after 15000 ms');
    timeout.name = 'NetworkTimeout';
    throw new PaymentDeclined('payment declined by the issuer', { cause: timeout });
  } catch (e) {
    Tugboat.captureException(e, { step: 'payment', attempt: 2 });
  }
}

/** A promise rejected with nobody to handle it: `unhandled_rejection`, not handled. */
export function rejectUnhandled(): void {
  void loadCart();
}

async function loadCart(): Promise<void> {
  throw new TypeError("Cannot read property 'items' of undefined");
}

/** An error thrown out of a timer: React Native's global handler, `js_global`, fatal. */
export function throwFatal(): void {
  setTimeout(() => {
    const order: { lines?: { total: number }[] } = {};
    // A real bug: `lines` is missing.
    throw new RangeError(`order total is ${order.lines![0].total}`);
  }, 0);
}

/** `handled`, `rejection`, `fatal`, or `all` (the three in that order, the fatal one last). */
export function runErrorDemo(which: string): void {
  if (which === 'handled' || which === 'all') captureHandledError();
  if (which === 'rejection' || which === 'all') rejectUnhandled();
  if (which === 'fatal') throwFatal();
  // After the first two reached native (the rejection tracker runs after the microtask queue drains).
  if (which === 'all') setTimeout(throwFatal, 3000);
}
