/**
 * Outlook.com mail via Microsoft Graph (§8 Microsoft): `/me/mailFolders/inbox` → `unreadItemCount`;
 * `/me/mailFolders/inbox/messages?$top=N&$orderby=receivedDateTime desc&$select=…`; `PATCH isRead`;
 * `POST /me/messages/{id}/move {destinationId: 'archive'|'deleteditems'}`. Every request carries
 * `Prefer: IdType="ImmutableId"` so ids survive moves (§4.10); `bodyPreview` is already plain text.
 * Outbound purposes: `graph.mail.folder`, `graph.mail.list`, `graph.mail.update`, `graph.mail.move`.
 * The folder tree is `/me/mailFolders` and, for a folder with `childFolderCount`, its `/childFolders`
 * (level by level, at most 300 folders and 6 levels deep); the system folders are the well-known
 * ones, found by their ids. Listing one of the owner's folders is `/me/mailFolders/{id}/messages`.
 */
import { z } from 'zod';
import type { Account, MailFolder, MailFolderNode, MailMessage } from '@portly/shared';
import { HttpError } from '../../../lib/errors.ts';
import { cleanPreview, cleanSubject, mailAddress, toIsoDate } from '../text.ts';
import { allowlistedWebUrl } from '../weburl.ts';
import { mapLimit, restCall, type RestDeps } from './http.ts';
import { orderFolders } from './folders.ts';
import type { MailAction, MailProvider } from './types.ts';

export const GRAPH_API = 'https://graph.microsoft.com/v1.0';
export const GRAPH_PREFER = 'IdType="ImmutableId"';
const NAME = 'Outlook.com';

/** Graph ids are URL-safe base64-like strings. */
export const GRAPH_ID = /^[A-Za-z0-9_=+/-]{1,512}$/;

const FolderSchema = z.looseObject({ unreadItemCount: z.number().int().nonnegative().optional() });

const RecipientSchema = z.looseObject({
  emailAddress: z.looseObject({ name: z.string().nullish(), address: z.string().nullish() }).nullish(),
});

const MessageSchema = z.looseObject({
  id: z.string().regex(GRAPH_ID),
  subject: z.string().nullish(),
  from: RecipientSchema.nullish(),
  receivedDateTime: z.string().nullish(),
  isRead: z.boolean().nullish(),
  bodyPreview: z.string().nullish(),
  webLink: z.string().nullish(),
});

const FolderListSchema = z.looseObject({
  value: z
    .array(
      z.looseObject({
        id: z.string().regex(GRAPH_ID),
        displayName: z.string().nullish(),
        childFolderCount: z.number().int().nonnegative().nullish(),
        isHidden: z.boolean().nullish(),
      }),
    )
    .optional(),
});
const FolderIdSchema = z.looseObject({ id: z.string().regex(GRAPH_ID) });

export const GRAPH_MAX_FOLDERS = 300;
export const GRAPH_MAX_FOLDER_DEPTH = 6;
const GRAPH_FOLDER_FIELDS = '$select=id,displayName,childFolderCount,isHidden&$top=100';

const ListSchema = z.looseObject({ value: z.array(z.unknown()).optional() });

/** Maps a Graph `message` resource; null when it is not a usable message. */
export function mapGraphMessage(raw: unknown, account: Pick<Account, 'id'>, now: () => number = Date.now): MailMessage | null {
  const parsed = MessageSchema.safeParse(raw);
  if (!parsed.success) return null;
  const m = parsed.data;
  return {
    id: m.id,
    accountId: account.id,
    from: mailAddress(m.from?.emailAddress?.name, m.from?.emailAddress?.address),
    subject: cleanSubject(m.subject),
    snippet: cleanPreview(m.bodyPreview),
    date: toIsoDate(m.receivedDateTime) ?? new Date(now()).toISOString(),
    unread: m.isRead === false,
    webUrl: allowlistedWebUrl(m.webLink),
  };
}

/** OData query string: `$` keys kept literal, values percent-encoded (spaces as %20, not '+'). */
function odataQuery(params: readonly (readonly [string, string])[]): string {
  return params.map(([key, value]) => `${key}=${encodeURIComponent(value)}`).join('&');
}

/** The Graph well-known folder name of each folder. */
export const GRAPH_FOLDER_NAMES: Readonly<Record<MailFolder, string>> = Object.freeze({
  inbox: 'inbox',
  sent: 'sentitems',
  drafts: 'drafts',
  spam: 'junkemail',
  trash: 'deleteditems',
});

export function graphListUrl(maxMessages: number, unreadOnly: boolean, folder: MailFolder = 'inbox', folderId?: string): string {
  const params: [string, string][] = [
    ['$top', String(maxMessages)],
    ['$orderby', 'receivedDateTime desc'],
    ['$select', 'id,subject,from,receivedDateTime,isRead,bodyPreview,webLink'],
  ];
  // Graph requires $orderby properties to appear first in $filter ("InefficientFilter" otherwise).
  if (unreadOnly) params.push(['$filter', 'receivedDateTime ge 1900-01-01T00:00:00Z and isRead eq false']);
  return `${GRAPH_API}/me/mailFolders/${folderId === undefined ? GRAPH_FOLDER_NAMES[folder] : encodeURIComponent(folderId)}/messages?${odataQuery(params)}`;
}

export function createGraphProvider(deps: RestDeps & { now?: () => number }): MailProvider {
  const now = deps.now ?? Date.now;
  const headers = { Prefer: GRAPH_PREFER };

  return {
    async folders(account, signal, onStage) {
      const get = (url: string) => restCall(deps, NAME, account.id, url, { kind: 'list', purpose: 'graph.mail.folder', signal, onStage, headers });
      const wellKnown = await Promise.all(
        (Object.entries(GRAPH_FOLDER_NAMES) as [MailFolder, string][]).map(async ([role, name]) => {
          try {
            return [FolderIdSchema.safeParse(await get(`${GRAPH_API}/me/mailFolders/${name}?$select=id`)).data?.id, role] as const;
          } catch (err) {
            // An account without that folder (Outlook.com always has them; others may not).
            if (err instanceof HttpError && err.code === 'not_found') return [undefined, role] as const;
            throw err;
          }
        }),
      );
      const roleById = new Map(wellKnown.flatMap(([id, role]) => (id === undefined ? [] : [[id, role] as const])));
      const nodes: MailFolderNode[] = [];
      let level: { id: string | null }[] = [{ id: null }];
      for (let depth = 0; depth < GRAPH_MAX_FOLDER_DEPTH && level.length > 0 && nodes.length < GRAPH_MAX_FOLDERS; depth++) {
        const answers = await mapLimit(level, 5, async (parent) => {
          const url = parent.id === null ? `${GRAPH_API}/me/mailFolders?${GRAPH_FOLDER_FIELDS}` : `${GRAPH_API}/me/mailFolders/${encodeURIComponent(parent.id)}/childFolders?${GRAPH_FOLDER_FIELDS}`;
          return { parent: parent.id, list: FolderListSchema.safeParse(await get(url)).data?.value ?? [] };
        });
        const next: { id: string | null }[] = [];
        for (const { parent, list } of answers) {
          for (const f of list) {
            if (f.isHidden === true || nodes.length >= GRAPH_MAX_FOLDERS) continue;
            nodes.push({ id: f.id, name: (f.displayName ?? '').trim() || 'Folder', parentId: parent, role: roleById.get(f.id) ?? null, selectable: true });
            if ((f.childFolderCount ?? 0) > 0) next.push({ id: f.id });
          }
        }
        level = next;
      }
      return orderFolders(nodes);
    },

    async list(account, { maxMessages, unreadOnly, folder = 'inbox', folderId, signal, onStage }) {
      if (folderId !== undefined && !GRAPH_ID.test(folderId)) return { unread: 0, messages: [], canArchive: true };
      const folderRef = folderId === undefined ? GRAPH_FOLDER_NAMES[folder] : encodeURIComponent(folderId);
      const get = (url: string, purpose: string) => restCall(deps, NAME, account.id, url, { kind: 'list', purpose, signal, onStage, headers });
      const [folderData, listData] = await Promise.all([
        get(`${GRAPH_API}/me/mailFolders/${folderRef}?$select=unreadItemCount`, 'graph.mail.folder'),
        get(graphListUrl(maxMessages, unreadOnly, folder, folderId), 'graph.mail.list'),
      ]);
      const messages = (ListSchema.safeParse(listData).data?.value ?? [])
        .map((raw) => mapGraphMessage(raw, account, now))
        .filter((m): m is MailMessage => m !== null)
        .slice(0, maxMessages)
        .map((m) => (folderId !== undefined || folder === 'inbox' ? m : { ...m, folder }));
      const counted = FolderSchema.safeParse(folderData).data?.unreadItemCount;
      return { unread: counted ?? messages.filter((m) => m.unread).length, messages, canArchive: true };
    },

    async act(account, messageId, action: MailAction, signal, onStage) {
      if (!GRAPH_ID.test(messageId)) throw new HttpError(404, 'not_found', { message: 'Unknown message', accountId: account.id });
      const url = `${GRAPH_API}/me/messages/${encodeURIComponent(messageId)}`;
      const call = (target: string, method: 'PATCH' | 'POST', body: unknown) =>
        restCall(deps, NAME, account.id, target, {
          method,
          body,
          kind: 'action',
          purpose: method === 'PATCH' ? 'graph.mail.update' : 'graph.mail.move',
          signal,
          onStage,
          headers,
        });
      switch (action.type) {
        case 'read':
          await call(url, 'PATCH', { isRead: action.read });
          return;
        case 'archive':
          await call(`${url}/move`, 'POST', { destinationId: 'archive' });
          return;
        case 'trash':
          await call(`${url}/move`, 'POST', { destinationId: 'deleteditems' });
          return;
      }
    },
  };
}
