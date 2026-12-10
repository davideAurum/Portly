/**
 * Frosted glass (§7a Theme rendering): a live blur of the photo behind glass surfaces.
 * `settings.general.frostedGlass` is the setting every browser shares (off by default). It is kept
 * out of the synced theme because an older Pages site drops a whole theme that carries a field
 * it does not know. What it costs depends on a PC's graphics, so this PC may override it (on or
 * off), in this browser (`lib/thisPc.ts`). The key is the one the per-browser setting used
 * before, where `'1'` meant on: a browser that had it on keeps it on, now as this PC's override.
 */
import { thisPcValue } from '../lib/thisPc.ts';

export const FROSTED_GLASS_KEY = 'portly:frosted-glass';

/** This PC's override: true (on here), false (off here) or null (as every PC). */
export const frostedGlassOverride = thisPcValue<boolean>(
  FROSTED_GLASS_KEY,
  (raw) => (raw === '1' ? true : raw === '0' ? false : null),
  (on) => (on ? '1' : '0'),
);

/** Whether frosted glass is on here: this PC's override, else the shared setting. */
export function effectiveFrostedGlass(shared: boolean | undefined, override: boolean | null): boolean {
  return override ?? shared ?? false;
}
