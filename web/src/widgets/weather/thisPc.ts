/**
 * The weather location on this PC (ROADMAP B.11): overrides the default location every browser
 * shares (`settings.weather`) on this PC only, for a laptop that travels. Either a place or this
 * PC's own position. Kept in this browser (`lib/thisPc.ts`); a widget's own location still wins.
 */
import { z } from 'zod';
import { GeoPlaceSchema, type GeoPlace } from '@portly/shared';
import { thisPcValue } from '../../lib/thisPc.ts';

export const WEATHER_THIS_PC_KEY = 'portly:weather:this-pc';

export type WeatherThisPc = { kind: 'device' } | { kind: 'place'; place: GeoPlace };

const WeatherThisPcSchema = z.discriminatedUnion('kind', [
  z.object({ kind: z.literal('device') }).strict(),
  z.object({ kind: z.literal('place'), place: GeoPlaceSchema }).strict(),
]);

export const weatherThisPc = thisPcValue<WeatherThisPc>(
  WEATHER_THIS_PC_KEY,
  (raw) => {
    const parsed = WeatherThisPcSchema.safeParse(JSON.parse(raw));
    return parsed.success ? parsed.data : null;
  },
  (value) => JSON.stringify(value),
);
