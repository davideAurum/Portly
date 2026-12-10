import { afterEach, describe, expect, it } from 'vitest';
import { WEATHER_THIS_PC_KEY, weatherThisPc } from './thisPc.ts';

describe("the weather location on this PC", () => {
  afterEach(() => window.localStorage.removeItem(WEATHER_THIS_PC_KEY));

  it('stores this PC\'s own position or a place, and removes the key for "same as every PC"', () => {
    weatherThisPc.write({ kind: 'device' });
    expect(weatherThisPc.read()).toEqual({ kind: 'device' });
    weatherThisPc.write({ kind: 'place', place: { name: 'Lisbon', lat: 38.72, lon: -9.14 } });
    expect(weatherThisPc.read()).toEqual({ kind: 'place', place: { name: 'Lisbon', lat: 38.72, lon: -9.14 } });
    weatherThisPc.write(null);
    expect(window.localStorage.getItem(WEATHER_THIS_PC_KEY)).toBeNull();
  });

  it('ignores a damaged or unknown value', () => {
    for (const raw of ['not json', '{}', '{"kind":"place"}', '{"kind":"place","place":{"name":"X","lat":200,"lon":0}}', '{"kind":"device","x":1}']) {
      window.localStorage.setItem(WEATHER_THIS_PC_KEY, raw);
      expect(weatherThisPc.read()).toBeNull();
    }
  });
});
