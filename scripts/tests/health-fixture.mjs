/**
 * Loopback HTTP fixture for scripts/check-scripts.ps1: four listeners on 127.0.0.1 (random free
 * ports) that answer GET /api/health as Portly, with non-JSON, with HTTP 503, or never, and a fifth
 * that also plays the device routes `portly devices` calls (list, approve, deny). Three more play
 * what `portly` on another PC meets (scripts/lib/Remote.ps1): the main PC's remote address, its main
 * port, and a proxy whose Portly is down.
 * Prints the ports as one JSON line and exits when stdin closes, which check-scripts.ps1 does at
 * its end. The 15-minute cap only stops a fixture whose parent died; it must outlast both child-run
 * passes (Windows PowerShell 5.1 and PowerShell 7), or their port checks find nothing listening.
 */
import http from 'node:http';

function listen(handler) {
  return new Promise((resolve, reject) => {
    const server = http.createServer(handler);
    server.once('error', reject);
    server.listen(0, '127.0.0.1', () => resolve(server));
  });
}

const servers = {
  ok: await listen((_req, res) => {
    res.writeHead(200, { 'content-type': 'application/json' });
    res.end(JSON.stringify({ ok: true, app: 'portly', version: '9.9.9-fixture', vault: 'locked' }));
  }),
  notJson: await listen((_req, res) => {
    res.writeHead(200, { 'content-type': 'text/html' });
    res.end('<!doctype html><title>Some other app</title>');
  }),
  error: await listen((_req, res) => {
    res.writeHead(503, { 'content-type': 'application/json' });
    res.end('{"ok":false}');
  }),
  devices: await listen((req, res) => {
    const json = (status, body) => {
      res.writeHead(status, { 'content-type': 'application/json' });
      res.end(body === undefined ? '' : JSON.stringify(body));
    };
    // As the gate asks of Portly's own page: X-Portly: 1, and a JSON Content-Type on a POST.
    if (req.headers['x-portly'] !== '1') return json(403, { error: 'x-portly missing' });
    const url = req.url ?? '';
    if (req.method === 'GET' && url === '/api/devices') {
      const soon = new Date(Date.now() + 7 * 60_000).toISOString();
      return json(200, {
        remoteOrigin: 'https://fixture.example.ts.net',
        tailscaleSignIn: false,
        devices: [{ id: 'dev-1', label: 'Fixture laptop', browser: 'Chrome on Windows', scope: 'full', approvedVia: 'main-pc', createdAt: soon, lastUsedAt: null, current: false }],
        requests: [{ id: 'req-1', code: 'K7Q-4MP', label: 'Fixture desktop', browser: 'Edge on Windows', scope: 'full', createdAt: soon, expiresAt: soon }],
      });
    }
    const action = /^\/api\/devices\/requests\/([^/]+)\/(approve|deny)$/.exec(url);
    if (req.method === 'POST' && action) {
      if (!String(req.headers['content-type'] ?? '').startsWith('application/json')) return json(400, { error: 'content type' });
      if (action[1] !== 'req-1') return json(404, { error: 'not found' });
      return action[2] === 'approve' ? json(200, { approved: true }) : json(204);
    }
    return json(404, { error: 'not found' });
  }),
  hang: await listen(() => {
    // Never answer.
  }),
};

// The main PC as `portly` on another PC sees it (scripts/lib/Remote.ps1): its remote address. The
// request and response shapes follow shared/src/devices.ts and shared/src/update.ts.
const DEVICE_VALUE = 'not-a-real-cookie';
// Two more devices: one the main PC lets list but not decide (Tailscale sign-in), and one whose
// update is rolled back.
const SIGN_IN_VALUE = 'not-a-real-sign-in';
const ROLLBACK_VALUE = 'not-a-real-rollback';
// Update endings: a refused start, GitHub out of reach, one stray 401, and removed mid-update.
const BUSY_VALUE = 'not-a-real-busy';
const OFFLINE_VALUE = 'not-a-real-offline';
const FLAKY_VALUE = 'not-a-real-flaky';
const REVOKED_VALUE = 'not-a-real-revoked';
const KNOWN_VALUES = [DEVICE_VALUE, SIGN_IN_VALUE, ROLLBACK_VALUE, BUSY_VALUE, OFFLINE_VALUE, FLAKY_VALUE, REVOKED_VALUE];
let revoked = false;
let updateRun = null;
let dropNextUpdate = false;

function remoteHandler(req, res) {
  const json = (status, body, headers = {}) => {
    res.writeHead(status, { 'content-type': 'application/json', ...headers });
    res.end(body === undefined ? '' : JSON.stringify(body));
  };
  const fail = (status, code) => json(status, { error: { code, message: code } });
  if (req.headers['x-portly'] !== '1' || req.headers.origin !== undefined) return fail(403, 'forbidden');
  const url = (req.url ?? '').split('?')[0];
  const cookies = Object.fromEntries(
    String(req.headers.cookie ?? '').split(';').filter(Boolean).map((part) => part.trim().split('=')),
  );
  const now = new Date().toISOString();
  const soon = new Date(Date.now() + 7 * 60_000).toISOString();
  const route = `${req.method} ${url}`;

  if (route === 'GET /api/health') {
    return json(200, { ok: true, app: 'portly', version: '9.9.9-fixture', vault: 'ready', remote: true });
  }
  if (route === 'POST /api/devices/requests') {
    let body = '';
    req.on('data', (chunk) => (body += chunk));
    req.on('end', () => {
      const label = encodeURIComponent(JSON.parse(body).label);
      json(201, { id: 'req-9', code: 'ABC-234', expiresAt: soon },
        { 'set-cookie': `__Host-portly_enroll=enroll-${label}; Secure; HttpOnly; Path=/` });
    });
    return undefined;
  }
  if (route === 'GET /api/devices/requests/current') {
    const enroll = cookies['__Host-portly_enroll'];
    if (!enroll) return fail(404, 'not_found');
    const answer = { id: 'req-9', code: 'ABC-234', expiresAt: soon, device: null };
    if (enroll.includes('deny')) return json(200, { ...answer, status: 'denied' });
    if (enroll.includes('expire')) return json(200, { ...answer, status: 'expired' });
    return json(200, { ...answer, status: 'approved', device: { id: 'dev-9', label: 'Fixture command line', createdAt: now } },
      { 'set-cookie': `__Host-portly_device=${DEVICE_VALUE}; Secure; HttpOnly; Path=/` });
  }

  const device = cookies['__Host-portly_device'];
  if (!KNOWN_VALUES.includes(device) || (device === REVOKED_VALUE && revoked)) return fail(401, 'login_required');
  if (route === 'GET /api/device') return json(200, { device: { id: 'dev-9', label: 'Fixture command line', createdAt: now } });
  if (route === 'DELETE /api/device') return json(204);
  if (route === 'GET /api/devices') {
    return json(200, {
      remoteOrigin: 'https://fixture.example.ts.net',
      tailscaleSignIn: false,
      devices: [{ id: 'dev-9', label: 'Fixture command line', browser: 'A browser on Windows', scope: 'full', approvedVia: 'main-pc', approvedBy: null, createdAt: now, lastUsedAt: null, current: true }],
      requests: [{ id: 'req-1', code: 'K7Q-4MP', label: 'Fixture desktop', browser: 'Edge on Windows', scope: 'full', createdAt: now, expiresAt: soon }],
    });
  }
  if (/^\/api\/devices\/requests\/req-1\/(approve|deny)$/.test(url) && req.method === 'POST') {
    if (device === SIGN_IN_VALUE) return fail(403, 'local_only');
    return url.endsWith('approve') ? json(200, { approved: true }) : json(204);
  }
  const status = (run) => ({ availability: 'ready', installed: '1.0.0', latest: '1.1.0', updateAvailable: true, notesUrl: null, checkedAt: now, checkFailed: false, run });
  if (route === 'GET /api/update') {
    if (dropNextUpdate) {
      // As while the server restarts: the connection drops, and the next answer has the outcome.
      dropNextUpdate = false;
      const outcome = device === ROLLBACK_VALUE ? { state: 'rolled-back', code: 'did_not_start' } : { state: 'done' };
      updateRun = { ...updateRun, ...outcome, finishedAt: now };
      if (device === FLAKY_VALUE) return fail(401, 'login_required');
      return req.socket.destroy();
    }
    return json(200, status(updateRun));
  }
  if (route === 'POST /api/update') {
    const refuse = (code, error, message) => json(code, { error: { code: error, message } });
    if (device === BUSY_VALUE) return refuse(409, 'conflict', 'Windows would not start the Portly Updater task.');
    if (device === OFFLINE_VALUE) return refuse(502, 'provider_error', 'Could not reach GitHub to check the newest release.');
    if (device === REVOKED_VALUE) revoked = true;
    updateRun = { id: 'run-1', state: 'requested', from: '1.0.0', to: '1.1.0', startedAt: now, finishedAt: null, code: null, extensionChanged: false };
    dropNextUpdate = true;
    return json(202, { run: updateRun });
  }
  return fail(404, 'not_found');
}

servers.remote = await listen(remoteHandler);
// Also on ::1, so http://localhost:<port> connects at once.
const remoteV6 = http.createServer(remoteHandler);
remoteV6.on('error', () => {});
remoteV6.listen(servers.remote.address().port, '::1');
servers.mainPort = await listen((_req, res) => {
  res.writeHead(200, { 'content-type': 'application/json' });
  res.end(JSON.stringify({ ok: true, app: 'portly', version: '9.9.9-fixture', vault: 'ready', remote: false }));
});
servers.badGateway = await listen((_req, res) => {
  res.writeHead(502, { 'content-type': 'text/plain' });
  res.end('bad gateway');
});

// What the real gate answers through a proxy pointed at the main port (server/src/security/gate.ts).
servers.gateRefused = await listen((_req, res) => {
  res.writeHead(403, { 'content-type': 'application/json' });
  res.end(JSON.stringify({ error: { code: 'proxied_local_host', message: 'proxied_local_host' } }));
});

// The main PC with its vault locked.
servers.lockedVault = await listen((req, res) => {
  if (req.url !== '/api/health') return remoteHandler(req, res);
  res.writeHead(200, { 'content-type': 'application/json' });
  return res.end(JSON.stringify({ ok: true, app: 'portly', version: '9.9.9-fixture', vault: 'locked', remote: true }));
});

const ports = Object.fromEntries(Object.entries(servers).map(([name, server]) => [name, server.address().port]));
process.stdout.write(`${JSON.stringify(ports)}\n`);

function shutdown() {
  for (const server of Object.values(servers)) server.closeAllConnections?.();
  process.exit(0);
}
process.stdin.on('end', shutdown);
process.stdin.on('close', shutdown);
process.stdin.resume();
setTimeout(shutdown, 15 * 60_000).unref?.();
