/**
 * Route metadata for the request gate (§4.2 step 3/4/5).
 *
 * `/api/*` routes are non-exempt, JSON-bodied by default. A route opts out by adding a
 * metadata middleware *where it is registered*:
 *
 *   app.get('/api/health', exempt('health'), handler);
 *   app.get('/api/icons/:id', exempt('image'), paired(), handler);
 *   app.get('/api/oauth/:provider/callback', exempt('oauth-callback'), handler);
 *   app.post('/api/uploads', multipart('upload'), paired(), handler);      // multipart, 10 MB
 *   app.post('/api/import/preview', multipart('import'), paired(), handler); // multipart, 25 MB
 *
 * Access from the Pages site (hybrid mode) is default-deny: only routes tagged {@link paired} may
 * be called by a paired browser on the configured Pages origin. Untagged routes (approving a new
 * pairing) stay with Portly's own page on this PC.
 *
 * After all modules are registered, {@link RouteTable.collect} records `{method, pattern, ...meta}`
 * for every tagged handler into a Hono router instance; the gate matches requests against that
 * router (never with string-prefix checks).
 */
import type { MiddlewareHandler } from 'hono';
import { TrieRouter } from 'hono/router/trie-router';
import type { DeviceScope } from '@portly/shared';

/** Gate exemption kinds (§4.2 step 3). */
export type ExemptKind = 'health' | 'image' | 'oauth-callback';
/** Body kinds: JSON (default, 1 MB), multipart upload (10 MB), multipart import (25 MB). */
export type BodyKind = 'json' | 'upload' | 'import';
/**
 * Who may call a route besides Portly's own page on this PC:
 * - `paired`: the paired Pages site (hybrid mode, §16) and connected devices (other PCs, §4.2);
 * - `same-pc`: the paired Pages site only, which runs on this PC, never another PC (approving
 *   devices, the vault reset, reading this PC's browser files, starting an OAuth sign-in);
 * - `approver`: the paired Pages site on this PC and a connected full device on Portly's own page (its
 *   device cookie), but not the Pages site on another PC (approving a device request);
 * - `enrollment`: anyone on the remote origin, device cookie or not (asking for and polling a
 *   device request); the Pages site on this PC may not call these;
 * - `own-page`: a connected device on Portly's own page (its device cookie, on the remote origin),
 *   and never the Pages site on any PC, so the code asking is code this server served, not code
 *   GitHub Pages served (starting an update, §18);
 * - `reporter`: a device of scope `reporter` (a phone helper reporting what is playing), and never
 *   a full device or the Pages site. Such a route keeps Portly's own page out by itself, by wanting
 *   the device the gate verified;
 * - `any-device`: everyone `paired` lets in, and reporters too (a device disconnecting itself).
 * Untagged routes are local-only. {@link RouteTable.match} fails closed to the most restrictive.
 * A reporter is refused from every level but the last two, `enrollment` included.
 */
export type RouteAccess = 'paired' | 'same-pc' | 'approver' | 'enrollment' | 'own-page' | 'reporter' | 'any-device';

/**
 * Who, besides Portly's own page on this PC, each access level lets in: `pages` the paired Pages
 * site on this PC, `pages-device` the Pages site on another PC (its device secret), `device`
 * another PC on Portly's own page (its device cookie), `anon` anyone on the remote origin,
 * `reporter` a device of that scope (its device cookie).
 */
type Caller = 'pages' | 'pages-device' | 'device' | 'anon' | 'reporter';
const CALLERS: Readonly<Record<RouteAccess, readonly Caller[]>> = Object.freeze({
  paired: ['pages', 'pages-device', 'device'],
  'same-pc': ['pages'],
  approver: ['device', 'pages'],
  enrollment: ['pages-device', 'device', 'anon'],
  'own-page': ['device'],
  reporter: ['reporter'],
  'any-device': ['pages', 'pages-device', 'device', 'reporter'],
});

function intersect(a: ReadonlySet<Caller>, b: ReadonlySet<Caller>): Set<Caller> {
  const out = new Set<Caller>();
  for (const caller of a) if (b.has(caller)) out.add(caller);
  return out;
}

/** The access level that lets in exactly `callers`, or undefined (local-only) when no level does. */
function accessFor(callers: ReadonlySet<Caller>): RouteAccess | undefined {
  const key = [...callers].sort().join(',');
  if (key === 'device,pages,pages-device') return 'paired';
  if (key === 'pages') return 'same-pc';
  if (key === 'device,pages') return 'approver';
  if (key === 'anon,device,pages-device') return 'enrollment';
  if (key === 'device') return 'own-page';
  if (key === 'reporter') return 'reporter';
  if (key === 'device,pages,pages-device,reporter') return 'any-device';
  return undefined;
}

/** True when the paired Pages site may call a route with this access. */
export function pagesMayCall(meta: RouteMeta): boolean {
  return meta.access === 'paired' || meta.access === 'same-pc' || meta.access === 'approver' || meta.access === 'any-device';
}

/** True when a device of this scope, with its device cookie, may call a route with this access. */
export function deviceMayCall(meta: RouteMeta, scope: DeviceScope): boolean {
  if (scope === 'full') return meta.access === 'paired' || meta.access === 'approver' || meta.access === 'enrollment' || meta.access === 'own-page' || meta.access === 'any-device';
  return meta.access === 'reporter' || meta.access === 'any-device';
}

/**
 * True when the Pages site on another PC, with this device's secret, may call a route with this
 * access. Never for a reporter: its secret stays in the helper app, and no page has a use for it.
 */
export function pagesDeviceMayCall(meta: RouteMeta, scope: DeviceScope): boolean {
  if (scope !== 'full') return false;
  return meta.access === 'paired' || meta.access === 'enrollment' || meta.access === 'any-device';
}

export interface RouteMeta {
  exempt?: ExemptKind;
  body?: BodyKind;
  access?: RouteAccess;
}

export interface RecordedRoute extends RouteMeta {
  method: string;
  pattern: string;
}

export const BODY_LIMITS: Readonly<Record<BodyKind, number>> = Object.freeze({
  json: 1024 * 1024,
  upload: 10 * 1024 * 1024,
  import: 25 * 1024 * 1024,
});

const META_KEY = Symbol.for('portly.routeMeta');
// Hono wraps sub-app handlers that have a custom error handler and keeps the original here.
const COMPOSED_HANDLER_KEY = '__COMPOSED_HANDLER';

type TaggedHandler = MiddlewareHandler & { [META_KEY]?: RouteMeta };

function tag(meta: RouteMeta): MiddlewareHandler {
  const handler: TaggedHandler = async (_c, next) => {
    await next();
  };
  Object.defineProperty(handler, META_KEY, { value: Object.freeze({ ...meta }), enumerable: false });
  return handler;
}

/** Declares the route as exempt from the header checks of §4.2 step 4 (see {@link ExemptKind}). */
export function exempt(kind: ExemptKind): MiddlewareHandler {
  return tag({ exempt: kind });
}

/** Declares the route as accepting `multipart/form-data` with the upload (10 MB) or import (25 MB) limit. */
export function multipart(kind: 'upload' | 'import'): MiddlewareHandler {
  return tag({ body: kind });
}

/**
 * Declares the route as callable by a paired browser on the configured Pages site (hybrid mode)
 * and by a connected device (another PC). Combine it with {@link exempt}/{@link multipart} by
 * listing both before the handler.
 */
export function paired(): MiddlewareHandler {
  return tag({ access: 'paired' });
}

/** Declares the route as callable by the paired Pages site (on this PC), but never by another PC. */
export function samePc(): MiddlewareHandler {
  return tag({ access: 'same-pc' });
}

/** Declares the route as callable by the paired Pages site on this PC and by a connected full device on Portly's own page. */
export function approver(): MiddlewareHandler {
  return tag({ access: 'approver' });
}

/** Declares the route as callable from the remote origin without a device cookie (device requests). */
export function enrollment(): MiddlewareHandler {
  return tag({ access: 'enrollment' });
}

/** Declares the route as callable from Portly's own page only, on this PC or another, never the Pages site. */
export function ownPage(): MiddlewareHandler {
  return tag({ access: 'own-page' });
}

/** Declares the route as callable by a device of scope `reporter`, and never a full device or the Pages site. */
export function reporter(): MiddlewareHandler {
  return tag({ access: 'reporter' });
}

/** Like {@link paired}, and callable by a device of scope `reporter` too. */
export function anyDevice(): MiddlewareHandler {
  return tag({ access: 'any-device' });
}

/** Metadata attached to a handler by {@link exempt}/{@link multipart} or an access tag, if any. */
export function routeMetaOf(handler: unknown): RouteMeta | undefined {
  if (typeof handler !== 'function') return undefined;
  const direct = (handler as TaggedHandler)[META_KEY];
  if (direct) return direct;
  const inner = (handler as unknown as Record<string, unknown>)[COMPOSED_HANDLER_KEY];
  return typeof inner === 'function' ? (inner as TaggedHandler)[META_KEY] : undefined;
}

/** Anything exposing Hono's `routes` list (a Hono app). */
export interface RouteSource {
  readonly routes: readonly { method: string; path: string; handler: unknown }[];
}

/** One router entry: a recorded declaration, or an untagged `/api` route (access only). */
interface RouterEntry {
  route: RecordedRoute;
  /** Key of the registration the entry belongs to (`METHOD pattern`). */
  key: string;
}

function isApiPattern(pattern: string): boolean {
  return pattern === '/api' || pattern.startsWith('/api/');
}

export class RouteTable {
  #router = new TrieRouter<RouterEntry>();
  #routes: RecordedRoute[] = [];
  #collectedFrom = new WeakSet<object>();

  /** Records one route's metadata. */
  record(route: RecordedRoute): void {
    const method = route.method.toUpperCase();
    const entry: RecordedRoute = Object.freeze({ ...route, method });
    this.#routes.push(entry);
    this.#router.add(method, route.pattern, { route: entry, key: `${method} ${route.pattern}` });
  }

  /**
   * Records the metadata of every tagged handler registered on `app` (call once, after
   * registration). Untagged `/api` handlers with a concrete method are added to the router as
   * well (not to {@link list}), so a route nobody marked {@link paired} keeps an overlapping
   * paired pattern from opening it to the Pages site or another PC.
   */
  collect(app: RouteSource): void {
    if (this.#collectedFrom.has(app)) return;
    this.#collectedFrom.add(app);
    for (const r of app.routes) {
      const meta = routeMetaOf(r.handler);
      if (meta) {
        this.record({ method: r.method, pattern: r.path, ...meta });
      } else if (r.method.toUpperCase() !== 'ALL' && isApiPattern(r.path)) {
        const method = r.method.toUpperCase();
        const route: RecordedRoute = Object.freeze({ method, pattern: r.path });
        this.#router.add(method, r.path, { route, key: `${method} ${r.path}` });
      }
    }
  }

  /**
   * Metadata for a request (merged over all matching declarations). HEAD is matched as GET,
   * like Hono's own routing.
   *
   * Access fails closed: each matching registration (method + pattern) lets in the callers its
   * own tags name, the request's route lets in only the callers every registration agrees on, and
   * that set must be exactly one level's (else local-only). So `/api/x/:id` [paired] never opens an
   * overlapping `/api/x/special` that is untagged, and a paired pattern over an enrollment route
   * closes it (the Pages site and anonymous callers do not both pass).
   */
  match(method: string, path: string): RouteMeta {
    const m = method.toUpperCase() === 'HEAD' ? 'GET' : method.toUpperCase();
    const [matches] = this.#router.match(m, path);
    const meta: RouteMeta = {};
    const byKey = new Map<string, Set<Caller>>();
    for (const match of matches) {
      const { route, key } = match[0];
      if (route.exempt && !meta.exempt) meta.exempt = route.exempt;
      if (route.body && !meta.body) meta.body = route.body;
      let callers = byKey.get(key);
      if (!callers) {
        callers = new Set();
        byKey.set(key, callers);
      }
      if (route.access !== undefined) for (const caller of CALLERS[route.access]) callers.add(caller);
    }
    let agreed: Set<Caller> | null = null;
    for (const callers of byKey.values()) {
      if (callers.size === 0) return meta;
      agreed = agreed === null ? new Set<Caller>(callers) : intersect(agreed, callers);
    }
    if (agreed !== null) {
      const access = accessFor(agreed);
      if (access !== undefined) meta.access = access;
    }
    return meta;
  }

  list(): readonly RecordedRoute[] {
    return this.#routes;
  }
}
