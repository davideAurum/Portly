/**
 * "Stay on the site": a browser with this set is not sent to the main PC the site was published
 * with (app/hubRedirect.ts). Set by `?stay` and by disconnecting; cleared by "Go to the main PC".
 */
export function stayKey(base: string): string {
  return `portly:stay-on-site:${base}`;
}
