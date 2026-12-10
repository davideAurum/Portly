/**
 * Where the Pages build's API calls go (`api/client.ts` imports this module dynamically, so none
 * of it reaches the server build's bundle). This page load's backend decides:
 *
 * - `browser`: the in-browser backend (`static/backend.ts`), as in the browser-only build;
 * - `server` (hybrid mode): the Portly server on this PC, or on another PC when this browser is
 *   connected to one (the controller's `link()`). A request first waits until the controller is
 *   connected (`whenServerReady`: through a reconnect, or until the permission prompt is
 *   answered), then goes to `<origin><path>` as a CORS request without credentials that carries
 *   `X-Portly` and the pairing token (another PC: the device secret). It has no timeout of its own
 *   (the server has its upstream ones). Every response tells the controller the server is alive;
 *   a network `TypeError` makes it probe; a 401 `pairing_required` (another PC: `login_required`)
 *   means the server no longer takes this browser. The in-browser pre-import
 *   backups (`/api/backups*`) do not exist on this backend: they answer 404 without a request.
 *
 * While the server is away (the controller's `away`, past the grace) a change (any method but GET
 * or HEAD) fails at once with `ServerAwayError`: the page is read-only until it is back. Reads keep
 * waiting, so the last view stays on screen and refreshes when it returns.
 *
 * `api()` maps a failure to `network_error` like any other; aborts, `ServerModeEndedError` (the
 * page is switching to the browser) and `ServerAwayError` are never reported to the controller.
 */
import { getCapabilities } from '../capabilities.ts';
import { ServerAwayError, ServerModeEndedError, getAppLocalServerController, type HybridController } from './controller.ts';
import { deviceHeaders, isPairingRequired, pairedHeaders, requestInitFor, type FetchLike, type LoopbackRequestInit } from './probe.ts';

/** `/api/backups`, `/api/backups/<id>` (with any query): the browser backend's own backups. */
const BACKUPS_PATH = /^\/api\/backups(?:[/?]|$)/;

function notFound(): Response {
  return new Response(JSON.stringify({ error: { code: 'not_found', message: 'Not found' } }), {
    status: 404,
    headers: { 'Content-Type': 'application/json' },
  });
}

function isAbortError(err: unknown): boolean {
  return err instanceof DOMException && err.name === 'AbortError';
}

export interface ServerTransportDeps {
  fetch: FetchLike;
  /** The page's controller (null: hybrid mode is not running, so there is no server to call). */
  controller(): HybridController | null;
}

/** `fetch` for a server-backend page: `path` is an app API path such as `/api/settings`. */
export function createServerFetch(deps: ServerTransportDeps): (path: string, init?: RequestInit) => Promise<Response> {
  return async (path, init = {}) => {
    if (BACKUPS_PATH.test(path)) return notFound();
    const controller = deps.controller();
    if (controller === null) throw new ServerModeEndedError('Portly on this PC is not set up for this page');
    const method = (init.method ?? 'GET').toUpperCase();
    await controller.whenServerReady(init.signal, { write: method !== 'GET' && method !== 'HEAD' });
    const link = controller.link();
    if (link === null) throw new ServerModeEndedError();
    const { token } = link;
    // `X-Portly` as on every API call (the image cache calls this directly), plus the token (this
    // PC's pairing token, or another PC's device secret).
    const headers = link.remote ? deviceHeaders(token, init.headers) : pairedHeaders(token, init.headers);
    const request: LoopbackRequestInit = { ...init, ...requestInitFor(link.remote), headers };
    let res: Response;
    try {
      res = await deps.fetch(`${link.origin}${path}`, request);
    } catch (err) {
      // Only a failed fetch says something about the server; a cancelled request does not.
      if (err instanceof TypeError && !(err instanceof ServerModeEndedError) && !(err instanceof ServerAwayError) && !isAbortError(err)) controller.reportNetworkFailure();
      throw err;
    }
    controller.reportResponse();
    if (await isPairingRequired(res)) controller.reportUnpaired(token);
    return res;
  };
}

const serverFetch = createServerFetch({
  fetch: (input, init) => fetch(input, init),
  controller: getAppLocalServerController,
});

/** The server backend's `fetch` (the server image cache uses it too). */
export function localServerFetch(path: string, init?: RequestInit): Promise<Response> {
  return serverFetch(path, init);
}

/** What `api()` calls in the Pages build: this page load's backend answers `path`. */
export async function pagesFetch(path: string, init: RequestInit = {}): Promise<Response> {
  if (getCapabilities().backend === 'server') return serverFetch(path, init);
  // Dynamic: a server-backend page never loads (or opens) the in-browser backend.
  return (await import('../static/backend.ts')).staticFetch(path, init);
}
