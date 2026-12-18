/**
 * Loopback HTTP fixture for scripts/check-scripts.ps1: four listeners on 127.0.0.1 (random free
 * ports) that answer GET /api/health as Portly, with non-JSON, with HTTP 503, or never, and a fifth
 * that also plays the device routes `portly devices` calls (list, approve, deny).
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
