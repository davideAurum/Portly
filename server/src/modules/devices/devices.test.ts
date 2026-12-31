import type { Hono } from 'hono';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import {
  DEVICE_CODE_REGEX,
  DEVICE_COOKIE,
  DEVICE_IDLE_TTL_MS,
  DEVICE_REQUEST_TTL_MS,
  DeviceNameSuggestionResponseSchema,
  DeviceRequestCreateResponseSchema,
  DeviceRequestStatusResponseSchema,
  DeviceStatusResponseSchema,
  DevicesResponseSchema,
  ENROLL_COOKIE,
  MAX_PENDING_DEVICE_REQUESTS,
  type DeviceNameSuggestionResponse,
  type DeviceRequestCreateResponse,
  type DeviceRequestStatusResponse,
  type DeviceStatusResponse,
  type DevicesResponse,
} from '@portly/shared';
import { createApp } from '../../app.ts';
import type { AppEnv } from '../../context.ts';
import { createTestContext, type TestContext } from '../../testing/test-context.ts';
import { REQUEST_RETENTION_MS, TOUCH_INTERVAL_MS } from '../../security/devices.ts';
import { connectTestDevice, cookieValueOf, setCookieFor } from '../../testing/test-devices.ts';
import {
  TEST_PAGES_ENV,
  TEST_PAGES_ORIGIN,
  TEST_REMOTE_ENV,
  TEST_REMOTE_ORIGIN,
  pagesHeaders,
  remoteHeaders,
  remotePagesHeaders,
  testRequest,
  type TestRequestOptions,
} from '../../testing/test-request.ts';
import { prefixes, register } from './index.ts';

const CHROME_WINDOWS =
  'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/142.0.0.0 Safari/537.36';

interface ErrorBody {
  error: { code: string };
}

describe('devices routes', () => {
  let ctx: TestContext;
  let app: Hono<AppEnv>;
  let now: number;

  function setup(env: Record<string, string> = { ...TEST_REMOTE_ENV }, peerNames?: TestContext['peerNames']): void {
    now = Date.parse('2026-10-21T10:00:00Z');
    ctx = createTestContext({ env, now: () => now, peerNames });
    app = createApp(ctx, { modules: [{ name: 'devices', prefixes, register }], webDist: null }).app;
  }

  afterEach(() => ctx.close());

  const json = async <T>(method: string, path: string, options?: TestRequestOptions): Promise<{ status: number; body: T; res: Response }> => {
    const res = await testRequest(app, method, path, options);
    const text = await res.text();
    return { status: res.status, body: (text ? JSON.parse(text) : undefined) as T, res };
  };

  /** The other PC asks: 201 and the enrollment cookie's value. */
  async function ask(label = 'Laptop'): Promise<{ body: DeviceRequestCreateResponse; enroll: string; res: Response }> {
    const res = await testRequest(app, 'POST', '/api/devices/requests', {
      headers: remoteHeaders(null, { 'User-Agent': CHROME_WINDOWS, Origin: TEST_REMOTE_ORIGIN }),
      body: { label },
    });
    expect(res.status).toBe(201);
    const body = (await res.json()) as DeviceRequestCreateResponse;
    const line = setCookieFor(res, ENROLL_COOKIE);
    if (line === undefined) throw new Error('no enrollment cookie');
    return { body, enroll: cookieValueOf(line), res };
  }

  const poll = (enroll: string | null) =>
    json<DeviceRequestStatusResponse>('GET', '/api/devices/requests/current', { headers: remoteHeaders(null, { Cookie: enroll === null ? null : `${ENROLL_COOKIE}=${enroll}` }) });

  const infoLines = () =>
    ctx.logs
      .query({ level: 'info' })
      .records.filter((r) => r.msg.startsWith('device '))
      .map((r) => [r.msg, r.msg.startsWith('device request') ? r.fields.deviceRequestId : r.fields.deviceId, r.fields.by ?? null]);

  describe('asking to connect', () => {
    beforeEach(() => setup());

    it('creates a request with a code and the enrollment cookie, logging only its id', async () => {
      const { body, res } = await ask('Laptop');
      expect(body.code).toMatch(DEVICE_CODE_REGEX);
      expect(body.expiresAt).toBe(new Date(now + DEVICE_REQUEST_TTL_MS).toISOString());
      expect(DeviceRequestCreateResponseSchema.parse(body)).toEqual(body);
      const cookie = setCookieFor(res, ENROLL_COOKIE) ?? '';
      expect(cookie).toMatch(
        new RegExp(`^${ENROLL_COOKIE}=[A-Za-z0-9_-]{43}; Path=/; Secure; HttpOnly; SameSite=Strict; Max-Age=${(DEVICE_REQUEST_TTL_MS + REQUEST_RETENTION_MS) / 1000}$`),
      );
      expect(setCookieFor(res, DEVICE_COOKIE)).toBeUndefined();
      expect(ctx.devices.listRequests().map((r) => [r.label, r.browser, r.code])).toEqual([['Laptop', 'Chrome on Windows', body.code]]);
      expect(infoLines()).toEqual([['device request created', body.id, null]]);
      const logged = JSON.stringify(ctx.logs.query({}).records);
      expect(logged).not.toContain('Laptop');
      expect(logged).not.toContain(body.code);
      expect(logged).not.toContain(cookieValueOf(cookie));
    });

    it('validates the label (422)', async () => {
      for (const body of [
        {},
        { label: '' },
        { label: '   ' },
        { label: 'x'.repeat(61) },
        { label: 'ok', extra: 1 },
        { label: 'Lap\ntop' },
        { label: 'Lap\u0000top' },
        { label: 'Laptop\u202E' },
        { label: 'Lap\u2028top' },
      ]) {
        const res = await json<ErrorBody>('POST', '/api/devices/requests', { headers: remoteHeaders(null), body });
        expect(res.status, JSON.stringify(body)).toBe(422);
      }
      expect(ctx.devices.listRequests()).toEqual([]);
    });

    it('validates the scope (422): only the known ones, and a PC that sends none is full', async () => {
      for (const scope of ['admin', '', 7, null]) {
        const res = await json<ErrorBody>('POST', '/api/devices/requests', { headers: remoteHeaders(null), body: { label: 'Laptop', scope } });
        expect(res.status, JSON.stringify(scope)).toBe(422);
      }
      expect(ctx.devices.listRequests()).toEqual([]);
      await ask('Laptop');
      expect(ctx.devices.listRequests().map((r) => r.scope)).toEqual(['full']);
    });

    it('connects a helper app as a reporter, native-client style, and tells the main PC what it is', async () => {
      // No Origin and no fetch metadata: the cookies travel as plain headers.
      const asked = await testRequest(app, 'POST', '/api/devices/requests', {
        headers: remoteHeaders(null, { 'User-Agent': 'Portly helper' }),
        body: { label: 'Phone', scope: 'reporter' },
      });
      expect(asked.status).toBe(201);
      const { id } = (await asked.json()) as DeviceRequestCreateResponse;
      const enroll = cookieValueOf(setCookieFor(asked, ENROLL_COOKIE) ?? '');

      const listed = await json<DevicesResponse>('GET', '/api/devices');
      expect(DevicesResponseSchema.parse(listed.body)).toEqual(listed.body);
      expect(listed.body.requests.map((r) => [r.label, r.scope])).toEqual([['Phone', 'reporter']]);

      expect((await testRequest(app, 'POST', `/api/devices/requests/${id}/approve`)).status).toBe(200);
      const answer = await poll(enroll);
      expect(answer.body.status).toBe('approved');
      const secret = cookieValueOf(setCookieFor(answer.res, DEVICE_COOKIE) ?? '');
      expect(ctx.devices.verify(secret)?.scope).toBe('reporter');

      const after = await json<DevicesResponse>('GET', '/api/devices');
      expect(after.body.devices.map((d) => [d.label, d.scope, d.lastUsedAt])).toEqual([['Phone', 'reporter', null]]);

      // It may leave, and may not look at the list of devices.
      expect((await testRequest(app, 'GET', '/api/devices', { headers: remoteHeaders(secret) })).status).toBe(403);
      expect((await testRequest(app, 'GET', '/api/device', { headers: remoteHeaders(secret) })).status).toBe(403);
      const left = await testRequest(app, 'DELETE', '/api/device', { headers: remoteHeaders(secret) });
      expect(left.status).toBe(204);
      expect(setCookieFor(left, DEVICE_COOKIE)).toBe(`${DEVICE_COOKIE}=; Path=/; Secure; HttpOnly; SameSite=Strict; Max-Age=0`);
      expect(ctx.devices.verify(secret)).toBeNull();
    });

    it('reads an answer from an older server, which names no scope, as full', () => {
      const at = new Date(now).toISOString();
      const device = { id: 'd1', label: 'Laptop', browser: 'Edge on Windows', createdAt: at, lastUsedAt: null, current: false };
      const request = { id: 'r1', code: 'K7Q-4MP', label: 'Tablet', browser: 'Safari on iOS', createdAt: at, expiresAt: at };
      const read = DevicesResponseSchema.parse({ remoteOrigin: null, devices: [device], requests: [request] });
      expect(read.devices[0]?.scope).toBe('full');
      expect(read.requests[0]?.scope).toBe('full');
    });

    it('lets a device that lost its reporter cookie ask again: the old cookie is simply left out', async () => {
      const phone = connectTestDevice(ctx, { label: 'Phone', scope: 'reporter' });
      const stale = await testRequest(app, 'POST', '/api/devices/requests', { headers: remoteHeaders(phone.secret), body: { label: 'Phone', scope: 'reporter' } });
      expect(stale.status).toBe(403);
      await ask('Phone');
      expect(ctx.devices.listRequests()).toHaveLength(1);
    });

    it('refuses a fourth pending request with 429 and Retry-After', async () => {
      for (let i = 0; i < MAX_PENDING_DEVICE_REQUESTS; i++) await ask(`PC ${i}`);
      const res = await json<ErrorBody>('POST', '/api/devices/requests', { headers: remoteHeaders(null), body: { label: 'one more' } });
      expect(res.status).toBe(429);
      expect(res.body.error.code).toBe('rate_limited');
      expect(res.res.headers.get('retry-after')).toBe('60');
      expect(setCookieFor(res.res, ENROLL_COOKIE)).toBeUndefined();
    });

    it("is for other PCs: Portly's own page answers 409 conflict", async () => {
      const res = await json<ErrorBody>('POST', '/api/devices/requests', { body: { label: 'this PC' } });
      expect(res.status).toBe(409);
      expect(res.body.error.code).toBe('conflict');
      expect(ctx.devices.listRequests()).toEqual([]);
    });

    it('shows a pending request to its own cookie only', async () => {
      const { body, enroll } = await ask();
      const pending = await poll(enroll);
      expect(pending.status).toBe(200);
      expect(pending.body).toEqual({ status: 'pending', id: body.id, code: body.code, expiresAt: body.expiresAt, device: null });
      expect(DeviceRequestStatusResponseSchema.parse(pending.body)).toEqual(pending.body);
      expect(pending.res.headers.getSetCookie()).toEqual([]);
      expect((await poll(null)).status).toBe(404);
      const unknown = await poll('A'.repeat(43));
      expect(unknown.status).toBe(404);
      expect(setCookieFor(unknown.res, ENROLL_COOKIE)).toBe(`${ENROLL_COOKIE}=; Path=/; Secure; HttpOnly; SameSite=Strict; Max-Age=0`);
    });

    it('hands the device cookie out again while the first answer may have been lost (never after first use)', async () => {
      const { body, enroll } = await ask('Laptop');
      await testRequest(app, 'POST', `/api/devices/requests/${body.id}/approve`);
      const first = await poll(enroll);
      expect(first.body.status).toBe('approved');
      const firstSecret = cookieValueOf(setCookieFor(first.res, DEVICE_COOKIE) ?? '');
      // The answer never arrived: the same enrollment cookie asks again and gets a fresh secret for the same device.
      const again = await poll(enroll);
      expect(again.status).toBe(200);
      expect(again.body).toEqual(first.body);
      const secondSecret = cookieValueOf(setCookieFor(again.res, DEVICE_COOKIE) ?? '');
      expect(secondSecret).not.toBe(firstSecret);
      expect(setCookieFor(again.res, ENROLL_COOKIE)).toContain('Max-Age=0');
      expect(ctx.devices.verify(firstSecret)).toBeNull();
      expect(ctx.devices.verify(secondSecret)?.id).toBe(first.body.device?.id);
      expect((await json<DevicesResponse>('GET', '/api/devices')).body.devices).toHaveLength(1);
      // Once the device has been used, the enrollment cookie is spent for good.
      expect((await json<DevicesResponse>('GET', '/api/devices', { headers: remoteHeaders(secondSecret) })).status).toBe(200);
      expect((await poll(enroll)).status).toBe(404);
      expect(ctx.devices.verify(secondSecret)?.id).toBe(first.body.device?.id);
    });

    it('swaps a still-valid older device cookie for the new one without renewing the old', async () => {
      const older = connectTestDevice(ctx, { label: 'Before' });
      ctx.devices.touch(older.record.id);
      // The older device is due for a renewal, the new request is fresh.
      now += TOUCH_INTERVAL_MS + 1;
      const { body, enroll } = await ask('Laptop again');
      await testRequest(app, 'POST', `/api/devices/requests/${body.id}/approve`);
      const res = await testRequest(app, 'GET', '/api/devices/requests/current', {
        headers: remoteHeaders(older.secret, { Cookie: `${DEVICE_COOKIE}=${older.secret}; ${ENROLL_COOKIE}=${enroll}` }),
      });
      expect(res.status).toBe(200);
      const deviceLines = res.headers.getSetCookie().filter((l) => l.startsWith(`${DEVICE_COOKIE}=`));
      expect(deviceLines).toHaveLength(1);
      expect(cookieValueOf(deviceLines[0] ?? '')).not.toBe(older.secret);
      expect(ctx.devices.verify(older.secret)?.lastUsedAt).toBe(now);
    });

    it('reports an expired request once and clears its cookie', async () => {
      const { body, enroll } = await ask();
      now += DEVICE_REQUEST_TTL_MS + 1;
      const expired = await poll(enroll);
      expect(expired.body).toMatchObject({ status: 'expired', id: body.id, device: null });
      expect(setCookieFor(expired.res, ENROLL_COOKIE)).toContain('Max-Age=0');
      expect((await json<ErrorBody>('POST', `/api/devices/requests/${body.id}/approve`)).status).toBe(404);
    });
  });

  describe('the name to suggest', () => {
    const lookup = vi.fn(async (address: string) => (address === '100.101.102.103' ? 'STUDY-LAPTOP' : null));
    beforeEach(() => {
      lookup.mockClear();
      setup({ ...TEST_REMOTE_ENV }, { lookup });
    });

    it("asks Tailscale about the address the proxy itself added (the last one) for a request from the other PC", async () => {
      const res = await json<DeviceNameSuggestionResponse>('GET', '/api/devices/requests/suggestion', {
        headers: remoteHeaders(null, { 'X-Forwarded-For': '100.64.0.9, 10.0.0.2 , 100.101.102.103 ' }),
      });
      expect(res.status).toBe(200);
      expect(res.body).toEqual({ label: 'STUDY-LAPTOP' });
      expect(DeviceNameSuggestionResponseSchema.parse(res.body)).toEqual(res.body);
      expect(lookup).toHaveBeenCalledWith('100.101.102.103');
      expect(lookup).toHaveBeenCalledTimes(1);
    });

    it('says the request will be approved only when Tailscale names the configured login', async () => {
      ctx.close();
      setup({ ...TEST_REMOTE_ENV, PORTLY_REMOTE_LOGIN: 'owner@example.invalid' }, { lookup });
      const ask = async (extra: Record<string, string>) =>
        (await json<DeviceNameSuggestionResponse>('GET', '/api/devices/requests/suggestion', { headers: remoteHeaders(null, extra) })).body;
      expect(await ask({ 'Tailscale-User-Login': 'owner@example.invalid' })).toEqual({ label: null, autoApprove: true });
      expect(await ask({ 'Tailscale-User-Login': 'someone@example.invalid' })).toEqual({ label: null });
      expect(await ask({})).toEqual({ label: null });
    });

    it('answers no name when Tailscale has none, or when no address was forwarded', async () => {
      const unknown = await json<DeviceNameSuggestionResponse>('GET', '/api/devices/requests/suggestion', {
        headers: remoteHeaders(null, { 'X-Forwarded-For': '100.64.0.9' }),
      });
      expect(unknown.body).toEqual({ label: null });
      const bare = await json<DeviceNameSuggestionResponse>('GET', '/api/devices/requests/suggestion', { headers: remoteHeaders(null) });
      expect(bare.body).toEqual({ label: null });
      expect(lookup).toHaveBeenCalledTimes(1);
    });

    it("never looks anything up for this PC's own page, and is not for the Pages site", async () => {
      const own = await json<DeviceNameSuggestionResponse>('GET', '/api/devices/requests/suggestion');
      expect(own.status).toBe(200);
      expect(own.body).toEqual({ label: null });
      expect(lookup).not.toHaveBeenCalled();
      ctx.close();
      setup({ ...TEST_REMOTE_ENV, ...TEST_PAGES_ENV }, { lookup });
      const { token } = ctx.pairing.create({ label: 'Chrome on Windows', origin: TEST_PAGES_ORIGIN });
      const pages = await json<ErrorBody>('GET', '/api/devices/requests/suggestion', { headers: pagesHeaders(token) });
      expect(pages.status).toBe(403);
    });
  });

  describe('approving on the main PC', () => {
    beforeEach(() => setup());

    it('lists the waiting request, approves it, and the other PC gets its device cookie on the next poll', async () => {
      const { body, enroll } = await ask('Laptop');
      const list = await json<DevicesResponse>('GET', '/api/devices');
      expect(list.status).toBe(200);
      expect(list.body).toEqual({
        remoteOrigin: TEST_REMOTE_ORIGIN,
        tailscaleSignIn: false,
        devices: [],
        requests: [{ id: body.id, code: body.code, label: 'Laptop', browser: 'Chrome on Windows', scope: 'full', createdAt: new Date(now).toISOString(), expiresAt: body.expiresAt }],
      });
      expect(DevicesResponseSchema.parse(list.body)).toEqual(list.body);

      const approved = await json<{ approved: true }>('POST', `/api/devices/requests/${body.id}/approve`);
      expect(approved.status).toBe(200);
      expect(approved.body).toEqual({ approved: true });
      expect((await json<ErrorBody>('POST', `/api/devices/requests/${body.id}/approve`)).status).toBe(404);
      expect((await json<DevicesResponse>('GET', '/api/devices')).body.requests).toEqual([]);

      now += 2000;
      const connected = await poll(enroll);
      expect(connected.status).toBe(200);
      expect(connected.body).toEqual({
        status: 'approved',
        id: body.id,
        code: body.code,
        expiresAt: body.expiresAt,
        device: { id: expect.any(String), label: 'Laptop', createdAt: new Date(now).toISOString() },
      });
      const deviceCookie = setCookieFor(connected.res, DEVICE_COOKIE) ?? '';
      expect(deviceCookie).toMatch(new RegExp(`^${DEVICE_COOKIE}=[A-Za-z0-9_-]{43}; Path=/; Secure; HttpOnly; SameSite=Strict; Max-Age=${DEVICE_IDLE_TTL_MS / 1000}$`));
      expect(setCookieFor(connected.res, ENROLL_COOKIE)).toContain('Max-Age=0');
      const secret = cookieValueOf(deviceCookie);
      expect(secret).not.toBe(enroll);

      // The device works, sees itself as current, and the main PC sees it too.
      const mine = await json<DevicesResponse>('GET', '/api/devices', { headers: remoteHeaders(secret) });
      expect(mine.status).toBe(200);
      expect(mine.body.devices).toEqual([
        { id: connected.body.device?.id, label: 'Laptop', browser: 'Chrome on Windows', scope: 'full', approvedVia: 'main-pc', approvedBy: null, createdAt: new Date(now).toISOString(), lastUsedAt: new Date(now).toISOString(), current: true },
      ]);
      expect((await json<DevicesResponse>('GET', '/api/devices')).body.devices[0]?.current).toBe(false);
      // Used once, the enrollment cookie is spent.
      expect((await poll(enroll)).status).toBe(404);
      const self = await json<DeviceStatusResponse>('GET', '/api/device', { headers: remoteHeaders(secret) });
      expect(self.body).toEqual({ device: connected.body.device });
      expect(DeviceStatusResponseSchema.parse(self.body)).toEqual(self.body);
      expect((await json<ErrorBody>('GET', '/api/device')).status).toBe(409);

      expect(infoLines()).toEqual([
        ['device request created', body.id, null],
        ['device request approved', body.id, 'main-pc'],
        ['device connected', connected.body.device?.id, null],
      ]);
      const logged = JSON.stringify(ctx.logs.query({}).records);
      expect(logged).not.toContain(secret);
      expect(logged).not.toContain(enroll);
      expect(logged).not.toContain(body.code);
      expect(logged).not.toContain('Laptop');
    });

    it('denies a request: the other PC learns it once and loses its cookie', async () => {
      const { body, enroll } = await ask();
      expect((await testRequest(app, 'POST', `/api/devices/requests/${body.id}/deny`)).status).toBe(204);
      expect((await testRequest(app, 'POST', `/api/devices/requests/${body.id}/deny`)).status).toBe(404);
      expect((await testRequest(app, 'POST', '/api/devices/requests/nope/deny')).status).toBe(404);
      const denied = await poll(enroll);
      expect(denied.body).toMatchObject({ status: 'denied', id: body.id, device: null });
      expect(setCookieFor(denied.res, ENROLL_COOKIE)).toContain('Max-Age=0');
      expect(infoLines()).toEqual([
        ['device request created', body.id, null],
        ['device request denied', body.id, null],
      ]);
    });

    it('a connected full device approves and denies; the Pages site on another PC may not, and the new device says who approved it', async () => {
      ctx.close();
      setup({ ...TEST_REMOTE_ENV, ...TEST_PAGES_ENV });
      const device = connectTestDevice(ctx, { label: 'Desk' });
      const first = await ask('Laptop');
      const second = await ask('Tablet');
      // The Pages site on another PC (its device secret) is refused.
      for (const action of ['approve', 'deny']) {
        const res = await json<ErrorBody>('POST', `/api/devices/requests/${first.body.id}/${action}`, { headers: remotePagesHeaders(device.secret) });
        expect(res.status, action).toBe(403);
        expect(res.body.error.code, action).toBe('local_only');
      }
      expect(ctx.devices.listRequests().map((r) => r.status)).toEqual(['pending', 'pending']);

      // The device on Portly's own page may.
      const approved = await json<{ approved: true }>('POST', `/api/devices/requests/${first.body.id}/approve`, { headers: remoteHeaders(device.secret) });
      expect(approved.status).toBe(200);
      expect((await testRequest(app, 'POST', `/api/devices/requests/${second.body.id}/deny`, { headers: remoteHeaders(device.secret) })).status).toBe(204);
      expect((await poll(first.enroll)).body).toMatchObject({ status: 'approved', device: { label: 'Laptop' } });
      expect((await poll(second.enroll)).body).toMatchObject({ status: 'denied' });
      const list = await json<DevicesResponse>('GET', '/api/devices', { headers: remoteHeaders(device.secret) });
      expect(list.body.devices.map((d) => [d.label, d.approvedBy])).toEqual([['Laptop', 'Desk'], ['Desk', null]]);

      // Removing devices stays on this PC.
      const removal = await json<ErrorBody>('DELETE', `/api/devices/${device.record.id}`, { headers: remoteHeaders(device.secret) });
      expect(removal.status).toBe(403);
    });

    it('a PC let in by Tailscale, or approved by another PC, may not approve or deny', async () => {
      ctx.close();
      setup({ ...TEST_REMOTE_ENV, ...TEST_PAGES_ENV });
      const main = connectTestDevice(ctx, { label: 'Desk' });
      const viaTailscale = connectTestDevice(ctx, { label: 'Auto', via: 'tailscale' });
      const viaDevice = connectTestDevice(ctx, { label: 'Second', byDevice: main.record.id });
      const { body } = await ask('Laptop');
      for (const who of [viaTailscale, viaDevice]) {
        for (const action of ['approve', 'deny']) {
          const res = await json<ErrorBody>('POST', `/api/devices/requests/${body.id}/${action}`, { headers: remoteHeaders(who.secret) });
          expect(res.status, `${who.record.label} ${action}`).toBe(403);
          expect(res.body.error.code).toBe('local_only');
        }
      }
      expect(ctx.devices.listRequests().map((r) => r.status)).toEqual(['pending']);
      const ok = await json<{ approved: true }>('POST', `/api/devices/requests/${body.id}/approve`, { headers: remoteHeaders(main.secret) });
      expect(ok.status).toBe(200);
    });

    it('the Pages site paired on this PC approves and denies, but may not ask to connect', async () => {
      ctx.close();
      setup({ ...TEST_REMOTE_ENV, ...TEST_PAGES_ENV });
      const token = ctx.pairing.create({ label: 'Chrome on Windows', origin: TEST_PAGES_ORIGIN }).token;
      const first = await ask('Laptop');
      const second = await ask('Tablet');
      const listed = await json<DevicesResponse>('GET', '/api/devices', { headers: pagesHeaders(token) });
      expect(listed.body.requests.map((r) => r.label)).toEqual(['Laptop', 'Tablet']);

      const approved = await json<{ approved: true }>('POST', `/api/devices/requests/${first.body.id}/approve`, { headers: pagesHeaders(token) });
      expect(approved.status).toBe(200);
      expect(approved.res.headers.get('access-control-allow-origin')).toBe(TEST_PAGES_ORIGIN);
      expect((await testRequest(app, 'POST', `/api/devices/requests/${second.body.id}/deny`, { headers: pagesHeaders(token) })).status).toBe(204);
      expect((await poll(first.enroll)).body).toMatchObject({ status: 'approved', device: { label: 'Laptop' } });
      expect((await poll(second.enroll)).body).toMatchObject({ status: 'denied' });

      // Without a pairing token it is just another site.
      const third = await ask('Phone');
      const unpaired = await json<ErrorBody>('POST', `/api/devices/requests/${third.body.id}/approve`, { headers: pagesHeaders(null) });
      expect(unpaired.status).toBe(401);
      expect(ctx.devices.listRequests().find((r) => r.id === third.body.id)?.status).toBe('pending');
      expect((await json<ErrorBody>('POST', '/api/devices/requests', { headers: pagesHeaders(token), body: { label: 'x' } })).body.error.code).toBe('local_only');
    });
  });

  describe('the Pages site opened on another PC', () => {
    beforeEach(() => setup({ ...TEST_REMOTE_ENV, ...TEST_PAGES_ENV }));

    it('asks, waits and connects with secrets in bodies and headers, never a cookie', async () => {
      const asked = await json<DeviceRequestCreateResponse>('POST', '/api/devices/requests', {
        headers: remotePagesHeaders(null, { 'User-Agent': CHROME_WINDOWS }),
        body: { label: 'Laptop' },
      });
      expect(asked.status).toBe(201);
      expect(DeviceRequestCreateResponseSchema.parse(asked.body)).toEqual(asked.body);
      expect(asked.body.secret).toMatch(/^[A-Za-z0-9_-]{43}$/);
      expect(asked.res.headers.getSetCookie()).toEqual([]);
      expect(asked.res.headers.get('access-control-allow-origin')).toBe(TEST_PAGES_ORIGIN);
      const enroll = asked.body.secret ?? '';

      const pollPages = (value: string | null) =>
        json<DeviceRequestStatusResponse>('GET', '/api/devices/requests/current', { headers: remotePagesHeaders(null, { 'X-Portly-Enroll': value }) });
      const pending = await pollPages(enroll);
      expect(pending.body).toMatchObject({ status: 'pending', id: asked.body.id, code: asked.body.code, device: null });
      expect(pending.body.secret).toBeUndefined();
      // An enrollment cookie means nothing to the Pages site, and no header finds no request.
      expect((await json<ErrorBody>('GET', '/api/devices/requests/current', { headers: remotePagesHeaders(null, { Cookie: `${ENROLL_COOKIE}=${enroll}` }) })).status).toBe(404);

      expect((await json<{ approved: true }>('POST', `/api/devices/requests/${asked.body.id}/approve`)).status).toBe(200);
      const connected = await pollPages(enroll);
      expect(connected.status).toBe(200);
      expect(DeviceRequestStatusResponseSchema.parse(connected.body)).toEqual(connected.body);
      expect(connected.body).toMatchObject({ status: 'approved', device: { label: 'Laptop' } });
      expect(connected.res.headers.getSetCookie()).toEqual([]);
      const secret = connected.body.secret ?? '';
      expect(secret).toMatch(/^[A-Za-z0-9_-]{43}$/);
      expect(secret).not.toBe(enroll);

      const self = await json<DeviceStatusResponse>('GET', '/api/device', { headers: remotePagesHeaders(secret) });
      expect(self.status).toBe(200);
      expect(self.body).toEqual({ device: connected.body.device });
      const list = await json<DevicesResponse>('GET', '/api/devices', { headers: remotePagesHeaders(secret) });
      expect(list.body.devices.map((d) => [d.label, d.current])).toEqual([['Laptop', true]]);

      const left = await testRequest(app, 'DELETE', '/api/device', { headers: remotePagesHeaders(secret) });
      expect(left.status).toBe(204);
      expect(left.headers.getSetCookie()).toEqual([]);
      expect((await json<ErrorBody>('GET', '/api/device', { headers: remotePagesHeaders(secret) })).status).toBe(401);

      const logged = JSON.stringify(ctx.logs.query({}).records);
      expect(logged).not.toContain(secret);
      expect(logged).not.toContain(enroll);
      expect(logged).not.toContain('Laptop');
    });

    it('learns a denial once, without a cookie to clear', async () => {
      const asked = await json<DeviceRequestCreateResponse>('POST', '/api/devices/requests', { headers: remotePagesHeaders(null), body: { label: 'Laptop' } });
      expect((await testRequest(app, 'POST', `/api/devices/requests/${asked.body.id}/deny`)).status).toBe(204);
      const denied = await json<DeviceRequestStatusResponse>('GET', '/api/devices/requests/current', {
        headers: remotePagesHeaders(null, { 'X-Portly-Enroll': asked.body.secret ?? '' }),
      });
      expect(denied.body).toMatchObject({ status: 'denied', device: null });
      expect(denied.res.headers.getSetCookie()).toEqual([]);
    });
  });

  describe('connected devices', () => {
    beforeEach(() => setup());

    it('revokes a device from the main PC: its cookie stops working at once', async () => {
      const device = connectTestDevice(ctx, { label: 'Laptop' });
      expect((await json<DevicesResponse>('GET', '/api/devices', { headers: remoteHeaders(device.secret) })).status).toBe(200);
      expect((await testRequest(app, 'DELETE', `/api/devices/${device.record.id}`)).status).toBe(204);
      expect((await testRequest(app, 'DELETE', `/api/devices/${device.record.id}`)).status).toBe(404);
      const after = await json<ErrorBody>('GET', '/api/devices', { headers: remoteHeaders(device.secret) });
      expect(after.status).toBe(401);
      expect(after.body.error.code).toBe('login_required');
      expect((await json<DevicesResponse>('GET', '/api/devices')).body.devices).toEqual([]);
      expect(infoLines()).toEqual([
        ['device connected', device.record.id, null],
        ['device removed', device.record.id, 'revoked'],
      ]);
    });

    it('lets a device disconnect itself, clearing its cookie', async () => {
      const device = connectTestDevice(ctx, { label: 'Laptop' });
      const res = await testRequest(app, 'DELETE', '/api/device', { headers: remoteHeaders(device.secret) });
      expect(res.status).toBe(204);
      // The first use would have renewed the cookie; the clear is the only Set-Cookie.
      expect(res.headers.getSetCookie()).toEqual([`${DEVICE_COOKIE}=; Path=/; Secure; HttpOnly; SameSite=Strict; Max-Age=0`]);
      expect((await json<ErrorBody>('GET', '/api/device', { headers: remoteHeaders(device.secret) })).status).toBe(401);
      expect((await json<ErrorBody>('DELETE', '/api/device')).status).toBe(409);
      expect(infoLines().at(-1)).toEqual(['device removed', device.record.id, 'disconnected']);
      // A stray device cookie on a local request names no device for these routes either.
      const fresh = connectTestDevice(ctx, { label: 'Fresh' });
      expect((await json<ErrorBody>('GET', '/api/device', { headers: { Cookie: `${DEVICE_COOKIE}=${fresh.secret}` } })).status).toBe(409);
      expect((await json<ErrorBody>('DELETE', '/api/device', { headers: { Cookie: `${DEVICE_COOKIE}=${fresh.secret}` } })).status).toBe(409);
      expect(ctx.devices.verify(fresh.secret)).not.toBeNull();
    });

    it('a device may not remove another device (nor approve one): other PCs are managed on the main PC', async () => {
      const a = connectTestDevice(ctx, { label: 'A' });
      const b = connectTestDevice(ctx, { label: 'B' });
      const res = await json<ErrorBody>('DELETE', `/api/devices/${b.record.id}`, { headers: remoteHeaders(a.secret) });
      expect(res.status).toBe(403);
      expect(res.body.error.code).toBe('local_only');
      expect(ctx.devices.verify(b.secret)).not.toBeNull();
      // It may still disconnect itself, and read the list.
      expect((await json<DevicesResponse>('GET', '/api/devices', { headers: remoteHeaders(a.secret) })).status).toBe(200);
      expect((await testRequest(app, 'DELETE', '/api/device', { headers: remoteHeaders(a.secret) })).status).toBe(204);
    });
  });

  describe('Tailscale sign-in (PORTLY_REMOTE_LOGIN)', () => {
    const LOGIN = 'owner@example.com';
    beforeEach(() => setup({ ...TEST_REMOTE_ENV, ...TEST_PAGES_ENV, PORTLY_REMOTE_LOGIN: 'Owner@Example.com' }));

    /** The other PC asks through Serve, which names the sender's login (or none, for a tagged device). */
    const askAs = (login: string | null, label = 'Laptop') =>
      json<DeviceRequestCreateResponse>('POST', '/api/devices/requests', {
        headers: remoteHeaders(null, { 'User-Agent': CHROME_WINDOWS, Origin: TEST_REMOTE_ORIGIN, 'Tailscale-User-Login': login }),
        body: { label },
      });

    it("approves the owner's own device by itself; its first poll connects it, marked as signed in with Tailscale", async () => {
      const asked = await askAs(LOGIN);
      expect(asked.status).toBe(201);
      const enroll = cookieValueOf(setCookieFor(asked.res, ENROLL_COOKIE) ?? '');
      // Nothing waits on the main PC, and the list says sign-in is on without naming the login.
      const list = await json<DevicesResponse>('GET', '/api/devices');
      expect(list.body.tailscaleSignIn).toBe(true);
      expect(list.body.requests).toEqual([]);
      expect(JSON.stringify(list.body)).not.toContain('example.com');

      const connected = await poll(enroll);
      expect(connected.body.status).toBe('approved');
      const secret = cookieValueOf(setCookieFor(connected.res, DEVICE_COOKIE) ?? '');
      const mine = await json<DevicesResponse>('GET', '/api/devices', { headers: remoteHeaders(secret) });
      expect(mine.status).toBe(200);
      expect(mine.body.devices.map((d) => [d.label, d.approvedVia, d.current])).toEqual([['Laptop', 'tailscale', true]]);
      expect(DevicesResponseSchema.parse(mine.body)).toEqual(mine.body);

      expect(infoLines()).toEqual([
        ['device request created', asked.body.id, null],
        ['device request approved', asked.body.id, 'tailscale'],
        ['device connected', connected.body.device?.id, null],
      ]);
      // The login is a user name: never logged (section 17).
      expect(JSON.stringify(ctx.logs.query({}).records).toLowerCase()).not.toContain('example.com');

      // Removing it works as for any device.
      expect((await testRequest(app, 'DELETE', `/api/devices/${connected.body.device?.id}`)).status).toBe(204);
      expect((await json<ErrorBody>('GET', '/api/device', { headers: remoteHeaders(secret) })).status).toBe(401);
    });

    it('matches the login without regard to case or surrounding spaces', async () => {
      const asked = await askAs('  OWNER@example.COM ');
      expect(asked.status).toBe(201);
      expect((await json<DevicesResponse>('GET', '/api/devices')).body.requests).toEqual([]);
    });

    it.each([
      ['no login (a tagged device)', null],
      ['an empty login', ''],
      ["someone else's login", 'friend@example.com'],
      ['a login that only starts like it', 'owner@example.com.evil'],
      ['the header sent twice', 'owner@example.com, owner@example.com'],
    ])('leaves a request with %s waiting for approval on the main PC', async (_name, login) => {
      const asked = await askAs(login);
      expect(asked.status).toBe(201);
      const list = await json<DevicesResponse>('GET', '/api/devices');
      expect(list.body.requests.map((r) => r.id)).toEqual([asked.body.id]);
      const enroll = cookieValueOf(setCookieFor(asked.res, ENROLL_COOKIE) ?? '');
      expect((await poll(enroll)).body.status).toBe('pending');
      // Approved there, it is marked as approved on the main PC.
      expect((await json<{ approved: true }>('POST', `/api/devices/requests/${asked.body.id}/approve`)).status).toBe(200);
      const connected = await poll(enroll);
      const secret = cookieValueOf(setCookieFor(connected.res, DEVICE_COOKIE) ?? '');
      const mine = await json<DevicesResponse>('GET', '/api/devices', { headers: remoteHeaders(secret) });
      expect(mine.body.devices.map((d) => d.approvedVia)).toEqual(['main-pc']);
    });

    it('works the same for the Pages site opened on another PC', async () => {
      const asked = await json<DeviceRequestCreateResponse>('POST', '/api/devices/requests', {
        headers: remotePagesHeaders(null, { 'User-Agent': CHROME_WINDOWS, 'Tailscale-User-Login': LOGIN }),
        body: { label: 'Laptop' },
      });
      expect(asked.status).toBe(201);
      const connected = await json<DeviceRequestStatusResponse>('GET', '/api/devices/requests/current', {
        headers: remotePagesHeaders(null, { 'X-Portly-Enroll': asked.body.secret ?? '' }),
      });
      expect(connected.body.status).toBe('approved');
      expect(connected.body.secret).toMatch(/^[A-Za-z0-9_-]{43}$/);
    });

    it("this PC's own page never connects, header or not, and a proxied header on the main port is refused", async () => {
      const own = await json<ErrorBody>('POST', '/api/devices/requests', { headers: { 'Tailscale-User-Login': LOGIN }, body: { label: 'x' } });
      expect(own.status).toBe(403);
      expect(own.body.error.code).toBe('forbidden');
    });

    it('still refuses a fourth request while three strangers wait (429), signed in or not', async () => {
      for (let i = 0; i < MAX_PENDING_DEVICE_REQUESTS; i += 1) expect((await askAs(null, `Other ${i}`)).status).toBe(201);
      expect((await askAs(LOGIN)).status).toBe(429);
    });
  });

  describe('feature off', () => {
    it('without PORTLY_REMOTE_ORIGIN the list says so and asking answers 409 not_configured', async () => {
      setup({});
      const list = await json<DevicesResponse>('GET', '/api/devices');
      expect(list.body).toEqual({ remoteOrigin: null, tailscaleSignIn: false, devices: [], requests: [] });
      const res = await json<ErrorBody>('POST', '/api/devices/requests', { body: { label: 'x' } });
      expect(res.status).toBe(409);
      expect(res.body.error.code).toBe('not_configured');
      expect((await poll(null)).status).toBe(403); // the remote host itself is refused
    });
  });
});
