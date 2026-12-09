// The replay frame-size options: `capturePixelRatio`, `captureMaxWidth`, `captureMaxHeight` and
// `degradedCaptureScale`, with Flutter's `TugboatReplayConfig` names and meaning. A value this SDK cannot use
// (a wrong type, not finite, zero or negative, a scale above 1) is left out, so native uses its default; a
// ratio above `MAX_CAPTURE_PIXEL_RATIO` is that bound. Pure: no React Native import, so it runs under
// `node --test`. The native hosts check the same rules again.

export const DEFAULT_CAPTURE_PIXEL_RATIO = 0.75;
/** The highest ratio sent. Native also never goes above the screen's own pixels per point (no upscaling). */
export const MAX_CAPTURE_PIXEL_RATIO = 4;
export const DEFAULT_DEGRADED_CAPTURE_SCALE = 0.8;

export interface CaptureSizingOptions {
  capturePixelRatio?: number;
  captureMaxWidth?: number;
  captureMaxHeight?: number;
  degradedCaptureScale?: number;
}

const KEYS = ['capturePixelRatio', 'captureMaxWidth', 'captureMaxHeight', 'degradedCaptureScale'] as const;

/** A value as the warning shows it: numbers as `String` (so `NaN` and `Infinity`, not `null`), else JSON. */
function show(value: unknown): string {
  if (typeof value === 'number') return String(value);
  try {
    return JSON.stringify(value) ?? String(value);
  } catch {
    return String(value);
  }
}

function finite(value: unknown): value is number {
  return typeof value === 'number' && Number.isFinite(value);
}

/**
 * The checked options to send native (only the usable ones) and one warning text naming every value that was
 * dropped or bounded, or null. Unset and `null` values are left out with no warning.
 */
export function parseCaptureSizing(config: unknown): { options: CaptureSizingOptions; warning: string | null } {
  const source = (config ?? {}) as Record<string, unknown>;
  const options: CaptureSizingOptions = {};
  const problems: string[] = [];
  const ratio = source.capturePixelRatio;
  if (ratio != null) {
    if (!finite(ratio) || ratio <= 0) {
      problems.push(`capturePixelRatio ${show(ratio)} is not a positive number; using ${DEFAULT_CAPTURE_PIXEL_RATIO}`);
    } else if (ratio > MAX_CAPTURE_PIXEL_RATIO) {
      problems.push(`capturePixelRatio ${ratio} is above ${MAX_CAPTURE_PIXEL_RATIO}; using ${MAX_CAPTURE_PIXEL_RATIO}`);
      options.capturePixelRatio = MAX_CAPTURE_PIXEL_RATIO;
    } else {
      options.capturePixelRatio = ratio;
    }
  }
  for (const key of ['captureMaxWidth', 'captureMaxHeight'] as const) {
    const value = source[key];
    if (value == null) continue;
    if (finite(value) && value >= 1) {
      options[key] = Math.floor(value);
    } else {
      problems.push(`${key} ${show(value)} is not a positive number of pixels; no limit`);
    }
  }
  const scale = source.degradedCaptureScale;
  if (scale != null) {
    if (finite(scale) && scale > 0 && scale <= 1) {
      options.degradedCaptureScale = scale;
    } else {
      problems.push(`degradedCaptureScale ${show(scale)} is not in (0, 1]; using ${DEFAULT_DEGRADED_CAPTURE_SCALE}`);
    }
  }
  return { options, warning: problems.length === 0 ? null : `[Tugboat] ${problems.join('; ')}.` };
}

/** `config` without the four raw options, so only the checked ones reach native. */
export function withoutCaptureSizing<T extends object>(config: T): T {
  const copy = { ...config } as Record<string, unknown>;
  for (const key of KEYS) delete copy[key];
  return copy as T;
}
