/**
 * When a connected device stops working for lack of use: 30 days after its last use (or, never used,
 * after it connected; DEVICE_IDLE_TTL_MS, ARCHITECTURE section 20). Settings > Devices warns in the
 * last week, so a PC left alone does not silently lose its connection.
 */
import { DEVICE_IDLE_TTL_MS, type DeviceSummary } from '@portly/shared';

export const EXPIRY_WARNING_DAYS = 7;
const DAY_MS = 24 * 60 * 60 * 1000;

/** Whole days left before the device expires from disuse (0 = under a day), or null when it is not close or is in use right now. */
export function daysUntilIdleExpiry(device: Pick<DeviceSummary, 'createdAt' | 'lastUsedAt' | 'current'>, now: number): number | null {
  // The device whose page this is is in use by definition: its next request renews it.
  if (device.current) return null;
  const since = Date.parse(device.lastUsedAt ?? device.createdAt);
  if (Number.isNaN(since)) return null;
  const left = since + DEVICE_IDLE_TTL_MS - now;
  if (left > EXPIRY_WARNING_DAYS * DAY_MS) return null;
  return Math.max(0, Math.floor(left / DAY_MS));
}

export function expiryText(days: number): string {
  return days === 0 ? 'Disconnects within a day unless used' : `Disconnects in ${days} ${days === 1 ? 'day' : 'days'} unless used`;
}
