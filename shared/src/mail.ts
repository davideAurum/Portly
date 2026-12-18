/**
 * Mail contracts (§7a mail.ts, §4.10, §7 Mail routes). Mail content is never persisted server-side.
 */
import { z } from 'zod';
import type { ItemError } from './errors.ts';

export const MAIL_TEXT_LIMITS = {
  subject: 500,
  snippet: 500,
} as const;

export const MIN_MAIL_MESSAGES = 5;
export const MAX_MAIL_MESSAGES = 20;

/** The folders the widget can list, per account (each provider maps them to its own folder/label). */
export const MAIL_FOLDERS = ['inbox', 'sent', 'drafts', 'spam', 'trash'] as const;
export type MailFolder = (typeof MAIL_FOLDERS)[number];
export const MailFolderSchema = z.enum(MAIL_FOLDERS);

/**
 * A folder of one account, as the provider names it: a Gmail label, an Outlook.com folder or an IMAP
 * mailbox. `id` is opaque to the browser (the label id, the folder id, the mailbox path); the server
 * lists a custom folder only when its id is in the account's own folder tree.
 */
export const MAIL_FOLDER_ID_MAX = 512;
/** Ids come from providers and go back to them: no control characters, ever. */
export const MailFolderIdSchema = z.string().min(1).max(MAIL_FOLDER_ID_MAX).regex(/^[^\u0000-\u001f\u007f]+$/);

export interface MailFolderNode {
  id: string;
  /** The folder's own name (not its path). */
  name: string;
  /** The folder it sits in, or null at the top. */
  parentId: string | null;
  /** The system folder this is (the widget's chips list those), or null for a folder of the owner's. */
  role: MailFolder | null;
  /** False for a folder that only holds other folders (an IMAP mailbox that cannot be opened). */
  selectable: boolean;
}

/** `GET /api/mail/:accountId/folders`: the account's folders, parents before children. */
export interface MailFoldersResponse {
  accountId: string;
  folders: MailFolderNode[];
}

/** The custom folders the widget lists, per account id (`customFolders` of `GET /api/mail/summary`). */
export const MailCustomFoldersSchema = z.record(z.string().min(1).max(64), z.array(MailFolderIdSchema).max(20)).refine((v) => Object.keys(v).length <= 50);
export type MailCustomFolders = z.output<typeof MailCustomFoldersSchema>;

export interface MailAddress {
  name: string;
  address: string;
}

export interface MailMessage {
  /** Opaque id; for IMAP base64url(`${mailbox}\n${uidValidity}\n${uid}`). */
  id: string;
  accountId: string;
  from: MailAddress;
  subject: string;
  /** Plain text (decoded server-side), or null when the provider has none (IMAP). */
  snippet: string | null;
  /** ISO date-time. */
  date: string;
  unread: boolean;
  /** The folder it was listed from; absent means the inbox (older answers). */
  folder?: MailFolder;
  /** The owner's own folder it was listed from (instead of `folder`), with its name for the row. */
  folderId?: string;
  folderName?: string;
  /** Host-allowlisted webmail link, or null. */
  webUrl: string | null;
}

/** `GET /api/mail/summary` item (one per mail-enabled account). */
export interface MailAccountSummary {
  accountId: string;
  label: string;
  email: string | null;
  color: string | null;
  /** Unread messages in the inbox (0 when the inbox was not requested). */
  unread: number;
  messages: MailMessage[];
  webmailUrl: string | null;
  canArchive: boolean;
  /** False when the account has no resolvable trash target (§4.10); the UI hides the action. */
  canTrash?: boolean;
  /** Per-account failure; other accounts still return data (HTTP 200). */
  error?: ItemError;
}

/** `POST /api/mail/:accountId/messages/:id/read {read}` */
export const MailReadSchema = z
  .object({
    read: z.boolean(),
  })
  .strict();
export type MailRead = z.output<typeof MailReadSchema>;
