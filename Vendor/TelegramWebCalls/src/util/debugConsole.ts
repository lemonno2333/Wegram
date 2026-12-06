// Call keys, ICE credentials and signaling must never enter application logs.
export function logDebugMessage(..._args: unknown[]) {}
