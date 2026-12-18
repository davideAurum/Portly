/**
 * HTTP routes of the mail module (§7 Mail). All are non-exempt JSON routes (§4.2), declared
 * `paired()` (the paired Pages site may use them too).
 *
 * - `GET /api/mail/summary?maxMessages=5..20&unreadOnly=true|false&accountIds=a,b&folders=inbox,sent`
 *   → `MailAccountSummary[]` (200 with per-account `error`s; 409 `not_configured` when no account
 *   has mail enabled). `accountIds` is optional and only narrows the result; `folders` (inbox, sent,
 *   drafts, spam, trash; default inbox) picks the folders listed per account, merged newest first. Each item carries
 *   `canTrash` (false when the account has no resolvable trash target, §4.10).
 *   `folder=<accountId>:<folderId>` (repeatable, at most 50) adds one of the owner's own folders of an
 *   account (an id from the folder tree); ids not in that account's tree are ignored.
 * - `GET /api/mail/:accountId/folders` → `MailFoldersResponse`: the account's folder tree (labels, folders,
 *   mailboxes), parents before children; 422 when the account's provider has no folders.
 * - `POST /api/mail/:accountId/messages/:id/read {read}` · `…/archive` · `…/trash` → 204.
 */
import type { Context, Hono } from 'hono';
import { z } from 'zod';
import {
  EntityId,
  MAX_MAIL_MESSAGES,
  MIN_MAIL_MESSAGES,
  MailFolderIdSchema,
  MailFolderSchema,
  MailReadSchema,
  type MailFoldersResponse,
} from '@portly/shared';
import type { AppEnv } from '../../context.ts';
import { HttpError } from '../../lib/errors.ts';
import { paired } from '../../lib/routes.ts';
import { parseBody, parseQuery } from '../../lib/validate.ts';
import type { MailAction } from './providers/types.ts';
import { DEFAULT_MAX_MESSAGES, type MailService } from './service.ts';

const BooleanParam = z
  .enum(['true', 'false', '1', '0'])
  .optional()
  .transform((v) => v === 'true' || v === '1');

export const SummaryQuerySchema = z.object({
  maxMessages: z.coerce.number().int().min(MIN_MAIL_MESSAGES).max(MAX_MAIL_MESSAGES).default(DEFAULT_MAX_MESSAGES),
  unreadOnly: BooleanParam,
  accountIds: z
    .string()
    .max(20_000)
    .optional()
    .transform((v) =>
      v === undefined
        ? undefined
        : v
            .split(',')
            .map((s) => s.trim())
            .filter((s) => s.length > 0),
    )
    .pipe(z.array(EntityId).max(50).optional()),
  folders: z
    .string()
    .max(200)
    .optional()
    .transform((v) =>
      v === undefined
        ? undefined
        : v
            .split(',')
            .map((s) => s.trim())
            .filter((s) => s.length > 0),
    )
    .pipe(z.array(MailFolderSchema).max(5).optional()),
});

export const MAX_FOLDER_PARAMS = 50;

/** `folder=<accountId>:<folderId>` pairs of the query, grouped by account; malformed pairs are dropped. */
export function customFoldersOf(values: readonly string[]): Record<string, string[]> {
  const out: Record<string, string[]> = {};
  for (const value of values.slice(0, MAX_FOLDER_PARAMS)) {
    const at = value.indexOf(':');
    if (at <= 0) continue;
    const account = EntityId.safeParse(value.slice(0, at));
    const folder = MailFolderIdSchema.safeParse(value.slice(at + 1));
    if (!account.success || !folder.success) continue;
    (out[account.data] ??= []).push(folder.data);
  }
  return out;
}

function params(c: Context<AppEnv>): { accountId: string; messageId: string } {
  const accountId = EntityId.safeParse(c.req.param('accountId'));
  const messageId = EntityId.safeParse(c.req.param('id'));
  if (!accountId.success || !messageId.success) throw new HttpError(404, 'not_found', 'Message not found');
  return { accountId: accountId.data, messageId: messageId.data };
}

export function registerMailRoutes(app: Hono<AppEnv>, service: MailService): void {
  app.get('/api/mail/summary', paired(), async (c) => {
    const query = parseQuery(c, SummaryQuerySchema);
    const customFolders = customFoldersOf(c.req.queries('folder') ?? []);
    return c.json(await service.summary(Object.keys(customFolders).length === 0 ? query : { ...query, customFolders }));
  });

  app.get('/api/mail/:accountId/folders', paired(), async (c) => {
    const accountId = EntityId.safeParse(c.req.param('accountId'));
    if (!accountId.success) throw new HttpError(404, 'not_found', 'Mail account not found');
    const body: MailFoldersResponse = { accountId: accountId.data, folders: await service.folders(accountId.data) };
    return c.json(body);
  });

  const act = async (c: Context<AppEnv>, action: MailAction): Promise<Response> => {
    const { accountId, messageId } = params(c);
    await service.act(accountId, messageId, action);
    return c.body(null, 204);
  };

  app.post('/api/mail/:accountId/messages/:id/read', paired(), async (c) => {
    const { read } = await parseBody(c, MailReadSchema);
    return act(c, { type: 'read', read });
  });
  app.post('/api/mail/:accountId/messages/:id/archive', paired(), (c) => act(c, { type: 'archive' }));
  app.post('/api/mail/:accountId/messages/:id/trash', paired(), (c) => act(c, { type: 'trash' }));
}
