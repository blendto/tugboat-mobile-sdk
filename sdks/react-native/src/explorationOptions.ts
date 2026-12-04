// The exploration options of `Tugboat.start` (BLE-784). Android reads them; iOS ignores them for now.
// A privacy-adjacent switch fails closed: only a boolean `true` turns a flag on, and a wrong type is the default.

export type ExplorationOptions = {
  emitSceneInventory: boolean;
  deviceFarmOverrides: boolean;
  /** Absent when blank or not a string. */
  explorationRunId?: string;
};

/** The three values `start` sends native, from whatever the app passed (a plain JavaScript caller may pass anything). */
export function explorationOptions(config: {
  emitSceneInventory?: unknown;
  explorationRunId?: unknown;
  deviceFarmOverrides?: unknown;
}): ExplorationOptions {
  const runId = typeof config.explorationRunId === 'string' ? config.explorationRunId.trim() : '';
  return {
    emitSceneInventory: config.emitSceneInventory === true,
    deviceFarmOverrides: config.deviceFarmOverrides === true,
    ...(runId !== '' ? { explorationRunId: runId } : {}),
  };
}
