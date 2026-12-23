/**
 * Where the weather widget looks, in order (§10.8 Weather):
 *   1. the widget's own `config.location`,
 *   2. this PC's override (`thisPc.ts`): a place, or this device's location,
 *   3. `settings.weather.defaultLocation`, the default every browser shares,
 *   4. this device's location (`navigator.geolocation`) when `config.useDeviceLocation` or
 *      `settings.weather.defaultUsesDevice` is on; a page load only asks the browser when it
 *      already allows it (see `useDeviceLocation`).
 * Otherwise the widget shows its not-configured state ("Set location").
 *
 * A device location is named by `GET /api/weather/place` (Nominatim reverse geocoding) through
 * {@link nameDevicePlace}; until that answers, or when it cannot, it is "Current location".
 */
import { useCallback, useEffect, useRef, useState } from 'react';
import type { GeoPlace } from '@portly/shared';
import { toast } from '../../ui/toast.ts';
import type { WeatherThisPc } from './thisPc.ts';

export type DeviceLocationState =
  | { status: 'idle' }
  | { status: 'pending' }
  /** The browser would ask, and nothing the user did just now asked for it (see {@link useDeviceLocation}). */
  | { status: 'needs-permission' }
  | { status: 'ready'; lat: number; lon: number; at: number }
  | { status: 'denied' }
  | { status: 'unavailable' }
  | { status: 'error'; message: string };

export type LocationSource = 'widget' | 'this-pc' | 'default' | 'device';

export type ResolvedLocation =
  /** Settings are still loading (the default location is not known yet). */
  | { status: 'loading' }
  | { status: 'ready'; place: GeoPlace; source: LocationSource }
  | { status: 'locating' }
  | { status: 'device-needs-permission' }
  | { status: 'device-denied' }
  | { status: 'device-unavailable' }
  | { status: 'device-error'; message: string }
  | { status: 'not-configured' };

export const DEVICE_PLACE_NAME = 'Current location';

export interface ResolveLocationInput {
  configLocation: GeoPlace | null;
  useDeviceLocation: boolean;
  /** `undefined` while settings are loading; `null` when no default is set. */
  defaultLocation: GeoPlace | null | undefined;
  /** The shared default is each device's own position (`settings.weather.defaultUsesDevice`). */
  defaultUsesDevice?: boolean;
  /** This PC's override, if any. */
  thisPc?: WeatherThisPc | null;
  device: DeviceLocationState;
}

export function resolveLocation(input: ResolveLocationInput): ResolvedLocation {
  const { configLocation, defaultLocation, thisPc, device } = input;
  if (configLocation) return { status: 'ready', place: configLocation, source: 'widget' };
  if (thisPc?.kind === 'place') return { status: 'ready', place: thisPc.place, source: 'this-pc' };
  if (thisPc?.kind !== 'device') {
    if (defaultLocation === undefined) return { status: 'loading' };
    if (defaultLocation) return { status: 'ready', place: defaultLocation, source: 'default' };
    if (!input.useDeviceLocation && input.defaultUsesDevice !== true) return { status: 'not-configured' };
  }
  switch (device.status) {
    case 'ready':
      return { status: 'ready', place: { name: DEVICE_PLACE_NAME, lat: device.lat, lon: device.lon }, source: 'device' };
    case 'needs-permission':
      return { status: 'device-needs-permission' };
    case 'denied':
      return { status: 'device-denied' };
    case 'unavailable':
      return { status: 'device-unavailable' };
    case 'error':
      return { status: 'device-error', message: device.message };
    default:
      return { status: 'locating' };
  }
}

/**
 * The device place with its looked-up name ("Boise", admin1 "Idaho", ...), keeping the
 * device coordinates the forecast uses. Other places, and a missing or failed lookup, are
 * returned unchanged (still "Current location"), so `result !== place` means it was named.
 */
export function nameDevicePlace(place: GeoPlace, source: LocationSource, named: GeoPlace | null | undefined): GeoPlace {
  if (source !== 'device' || !named) return place;
  const result: GeoPlace = { name: named.name, lat: place.lat, lon: place.lon };
  if (named.admin1) result.admin1 = named.admin1;
  if (named.country) result.country = named.country;
  return result;
}

/** Whether the device location is needed (so the browser is only asked when it matters). */
export function needsDeviceLocation(input: Omit<ResolveLocationInput, 'device'>): boolean {
  if (input.configLocation !== null) return false;
  if (input.thisPc) return input.thisPc.kind === 'device';
  return input.defaultLocation === null && (input.useDeviceLocation || input.defaultUsesDevice === true);
}

/** "Berlin, Germany" / "Springfield, Illinois". */
export function placeSubtitle(place: GeoPlace): string {
  return [place.admin1, place.country].filter((part) => part && part !== place.name).join(', ');
}

export function samePlace(a: GeoPlace | null | undefined, b: GeoPlace | null | undefined): boolean {
  if (!a || !b) return false;
  return a.name === b.name && Math.abs(a.lat - b.lat) < 0.005 && Math.abs(a.lon - b.lon) < 0.005;
}

// ---------------------------------------------------------------------------
// Device location
// ---------------------------------------------------------------------------

const STORAGE_KEY = 'portly:weather:device-location';
/** The browser may answer from its own cache for this long. */
const MAX_AGE_MS = 30 * 60 * 1000;
const TIMEOUT_MS = 15_000;

interface StoredPosition {
  lat: number;
  lon: number;
  at: number;
}

let memoryPosition: StoredPosition | null = null;

function round2(value: number): number {
  const rounded = Math.round(value * 100) / 100;
  return rounded === 0 ? 0 : rounded;
}

/** The last position this browser gave. It does not expire: a new lookup or a block replaces it. */
function readStored(): StoredPosition | null {
  if (memoryPosition) return memoryPosition;
  try {
    const raw = window.localStorage.getItem(STORAGE_KEY);
    if (!raw) return null;
    const parsed = JSON.parse(raw) as Partial<StoredPosition>;
    if (
      typeof parsed.lat === 'number' &&
      typeof parsed.lon === 'number' &&
      typeof parsed.at === 'number' &&
      Math.abs(parsed.lat) <= 90 &&
      Math.abs(parsed.lon) <= 180
    ) {
      memoryPosition = { lat: parsed.lat, lon: parsed.lon, at: parsed.at };
      return memoryPosition;
    }
  } catch {
    // Storage unavailable (private window, blocked site data): the position is simply re-requested.
  }
  return null;
}

function writeStored(position: StoredPosition | null): void {
  memoryPosition = position;
  try {
    if (position) window.localStorage.setItem(STORAGE_KEY, JSON.stringify(position));
    else window.localStorage.removeItem(STORAGE_KEY);
  } catch {
    // Best effort only.
  }
}

/** Test hook: forget the remembered position. */
export function resetDeviceLocationMemory(): void {
  writeStored(null);
}

function geolocation(): Geolocation | null {
  if (typeof navigator === 'undefined' || !('geolocation' in navigator) || !navigator.geolocation) return null;
  return navigator.geolocation;
}

/** The browser's lasting geolocation decision for this site, or 'unknown' without the Permissions API. */
async function geolocationPermission(): Promise<PermissionState | 'unknown'> {
  try {
    if (typeof navigator === 'undefined' || !navigator.permissions?.query) return 'unknown';
    return (await navigator.permissions.query({ name: 'geolocation' })).state;
  } catch {
    return 'unknown';
  }
}

/** Set by a user action that asks for the device location (the next lookup may make the browser ask). */
let promptAllowed = false;

/**
 * Call from a click or toggle that turns the device location on ("Use my location"): the next
 * lookup may then make the browser ask. Without it, a page load never does.
 */
export function allowLocationPrompt(): void {
  promptAllowed = true;
}

/**
 * The device position (rounded to ~1 km) while `enabled`. The browser is asked on page load only
 * when it already has a lasting "Allow" for this site (then the position is refreshed); otherwise
 * the remembered position is shown as it is, however old, and without one the state is
 * `needs-permission` until the user asks (`retry`, or {@link allowLocationPrompt} before turning
 * it on). So a one-time "Allow this time" is enough; `retry` fetches a fresh position. Without
 * the Permissions API the browser is asked as before. A block is reported (and forgets the position).
 */
export function useDeviceLocation(enabled: boolean): DeviceLocationState & { retry(): void } {
  const [state, setState] = useState<DeviceLocationState>(() => {
    if (!enabled) return { status: 'idle' };
    const stored = readStored();
    return stored ? { status: 'ready', ...stored } : { status: 'pending' };
  });
  const [attempt, setAttempt] = useState(0);
  const latest = useRef(state);
  latest.current = state;
  const asked = useRef(false);

  useEffect(() => {
    if (!enabled) {
      setState({ status: 'idle' });
      return;
    }
    const geo = geolocation();
    if (!geo) {
      setState({ status: 'unavailable' });
      return;
    }
    let cancelled = false;
    const stored = readStored();
    if (stored) setState({ status: 'ready', ...stored });
    else if (latest.current.status !== 'ready') setState({ status: 'pending' });
    // A user action (retry, or turning it on) may make the browser ask; a page load may not.
    const interactive = asked.current || promptAllowed;
    // `retry` wants where the device is now, not the browser's cached answer.
    const fresh = asked.current;
    asked.current = false;
    promptAllowed = false;

    const lookup = (): void => {
      geo.getCurrentPosition(
        (position) => {
          if (cancelled) return;
          const next: StoredPosition = { lat: round2(position.coords.latitude), lon: round2(position.coords.longitude), at: Date.now() };
          writeStored(next);
          setState({ status: 'ready', ...next });
        },
        (error) => {
          if (cancelled) return;
          const forget = (): void => {
            writeStored(null);
            setState({ status: 'denied' });
          };
          // Keep showing a remembered position; say so when the user asked, as nothing changes.
          const keep = (): void => {
            if (fresh) toast.error('Could not update your location.');
          };
          const showing = latest.current.status === 'ready';
          if (error.code === error.PERMISSION_DENIED) {
            if (!fresh || !showing) return forget();
            // A prompt closed without an answer is refused too: only a real block forgets.
            void geolocationPermission().then((permission) => {
              if (cancelled) return;
              if (permission === 'prompt') keep();
              else forget();
            });
            return;
          }
          if (showing) return keep();
          setState({
            status: 'error',
            message: error.code === error.TIMEOUT ? 'Finding your location took too long.' : 'Your location is not available right now.',
          });
        },
        { enableHighAccuracy: false, maximumAge: fresh ? 0 : MAX_AGE_MS, timeout: TIMEOUT_MS },
      );
    };

    if (interactive) lookup();
    else {
      void geolocationPermission().then((permission) => {
        if (cancelled) return;
        if (permission === 'granted' || (permission === 'unknown' && !stored)) lookup();
        else if (permission === 'denied') {
          writeStored(null);
          setState({ status: 'denied' });
        } else if (!stored) setState({ status: 'needs-permission' });
        // Otherwise ('prompt' or unknown, with a remembered position): show it, ask nobody.
      });
    }
    return () => {
      cancelled = true;
      // A user's request survives an effect that is torn down and run again (StrictMode).
      if (interactive) asked.current = true;
    };
  }, [enabled, attempt]);

  const retry = useCallback(() => {
    asked.current = true;
    setAttempt((n) => n + 1);
  }, []);
  return { ...state, retry };
}
