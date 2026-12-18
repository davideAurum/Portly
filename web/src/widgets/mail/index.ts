import { lazy } from 'react';
import { Mail } from 'lucide-react';
import { z } from 'zod';
import { MAX_MAIL_MESSAGES, MIN_MAIL_MESSAGES, MailFolderSchema } from '@portly/shared';
import { lazyWithPreload } from '../lazyWidget.ts';
import type { WidgetDefinition } from '../types.ts';
import { MAIL_SIDEBAR_DEFAULT_WIDTH, MAIL_SIDEBAR_MAX_WIDTH, MAIL_SIDEBAR_MIN_WIDTH } from './sidebarSize.ts';

export const mailConfigSchema = z.object({
  accountIds: z.union([z.literal('all'), z.array(z.string().min(1).max(512)).max(50)]).default('all'),
  maxMessages: z.number().int().min(MIN_MAIL_MESSAGES).max(MAX_MAIL_MESSAGES).default(10),
  unreadOnly: z.boolean().default(false),
  grouping: z.enum(['merged', 'byAccount']).default('merged'),
  /** Accounts switched off in the sidebar: still fetched (so a switch is instant), not shown. */
  hiddenAccountIds: z.array(z.string().min(1).max(512)).max(50).default([]),
  /** Folders listed per account (at least one), toggled from the chips above the list. */
  folders: z.array(MailFolderSchema).min(1).max(5).default(['inbox']),
  /** The owner's own folders listed too (ticked in the sidebar's folder tree): folder ids by account id. */
  customFolders: z.record(z.string().min(1).max(64), z.array(z.string().min(1).max(512)).max(20)).default({}),
  /** The account sidebar is folded to a narrow rail of colored dots. */
  sidebarCollapsed: z.boolean().default(false),
  /** The open sidebar's width in px, set by dragging its border. */
  sidebarWidth: z.number().int().min(MAIL_SIDEBAR_MIN_WIDTH).max(MAIL_SIDEBAR_MAX_WIDTH).default(MAIL_SIDEBAR_DEFAULT_WIDTH),
});
export type MailConfig = z.output<typeof mailConfigSchema>;

export const definition: WidgetDefinition<MailConfig> = {
  type: 'mail',
  title: 'Mail',
  description: 'Unread counts and recent messages from Gmail, Outlook.com and IMAP.',
  icon: Mail,
  defaultSize: { w: 4, h: 7, minW: 3, minH: 4 },
  configSchema: mailConfigSchema,
  Component: lazyWithPreload(() => import('./Widget.tsx')),
  stackSizing: 'content',
  Settings: lazy(() => import('./Settings.tsx')),
};
