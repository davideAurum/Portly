import { afterEach, describe, expect, it } from 'vitest';
import type { MailAccountSummary, MailFolderNode, MailFoldersResponse } from '@portly/shared';
import { createApp } from '../../app.ts';
import type { FakeAccountSeed } from '../../testing/fake-accounts.ts';
import type { FakeFetchRoute } from '../../testing/fake-fetch.ts';
import { createTestContext, type TestContext } from '../../testing/test-context.ts';
import { testRequest } from '../../testing/test-request.ts';
import { FakeImapServer, listEntry, message } from './__fixtures__/fake-imap.ts';
import { createMailModule, prefixes } from './index.ts';
import { GMAIL_API, mapGmailLabels } from './providers/gmail.ts';
import { GRAPH_API } from './providers/graph.ts';
import { orderFolders } from './providers/folders.ts';
import { folderEntriesOf } from './providers/imap-session.ts';
import { customFoldersOf } from './routes.ts';

const node = (id: string, parentId: string | null, name = id, role: MailFolderNode['role'] = null): MailFolderNode => ({ id, name, parentId, role, selectable: true });

describe('orderFolders', () => {
  it('puts parents before children, system folders first, then names', () => {
    const out = orderFolders([node('c', 'b'), node('z', null, 'Zed'), node('b', 'a'), node('a', null, 'Alpha'), node('in', null, 'Inbox', 'inbox')]);
    expect(out.map((n) => n.id)).toEqual(['in', 'a', 'b', 'c', 'z']);
  });

  it('keeps a node whose parent is missing or that loops at the top', () => {
    const out = orderFolders([node('x', 'gone'), node('p', 'q'), node('q', 'p'), node('self', 'self')]);
    expect(out.map((n) => n.id).sort()).toEqual(['p', 'q', 'self', 'x']);
    expect(out.find((n) => n.id === 'x')?.parentId).toBeNull();
    expect(out.find((n) => n.id === 'self')?.parentId).toBeNull();
  });
});

describe('mapGmailLabels', () => {
  it('nests Work/Projects under Work and leaves the other system labels out', () => {
    const out = mapGmailLabels({
      labels: [
        { id: 'INBOX', name: 'INBOX', type: 'system' },
        { id: 'CATEGORY_SOCIAL', name: 'CATEGORY_SOCIAL', type: 'system' },
        { id: 'Label_2', name: 'Work/Projects', type: 'user' },
        { id: 'Label_1', name: 'Work', type: 'user' },
        { id: 'Label_3', name: 'Lone/Child', type: 'user' },
        { id: 'bad id', name: 'x', type: 'user' },
      ],
    });
    expect(out.map((n) => [n.id, n.name, n.parentId])).toEqual([
      ['INBOX', 'INBOX', null],
      ['Label_3', 'Lone/Child', null],
      ['Label_1', 'Work', null],
      ['Label_2', 'Projects', 'Label_1'],
    ]);
    expect(out[0]?.role).toBe('inbox');
  });
});

describe('folderEntriesOf', () => {
  it('maps mailboxes with roles, drops unusable paths', () => {
    const out = folderEntriesOf([
      listEntry('INBOX'),
      listEntry('Sent', { flags: ['\\Sent'], specialUse: '\\Sent', specialUseSource: 'extension' }),
      listEntry('Clients', { flags: ['\\Noselect'] }),
      listEntry('Clients/Acme'),
      listEntry('Bad\u0001path'),
    ]);
    expect(out.map((e) => [e.path, e.parentPath, e.selectable, e.role])).toEqual([
      ['INBOX', null, true, 'inbox'],
      ['Sent', null, true, 'sent'],
      ['Clients', null, false, null],
      ['Clients/Acme', 'Clients', true, null],
    ]);
  });
});

describe('customFoldersOf', () => {
  it('groups account:folder pairs and drops malformed ones', () => {
    expect(customFoldersOf(['a1:Label_1', 'a1:Clients/Acme', 'a2:x:y', 'nocolon', ':x', 'a3:\u0001'])).toEqual({
      a1: ['Label_1', 'Clients/Acme'],
      a2: ['x:y'],
    });
  });
});

const GMAIL: FakeAccountSeed = { id: 'g1', kind: 'google', label: 'Gmail', email: 'me@gmail.com', capabilities: ['mail'], token: 'tok-g' };
const OUTLOOK: FakeAccountSeed = { id: 'm1', kind: 'microsoft', label: 'Outlook', email: 'me@outlook.com', capabilities: ['mail'], token: 'tok-m' };
const YAHOO: FakeAccountSeed = {
  id: 'y1',
  kind: 'yahoo',
  label: 'Yahoo',
  email: 'me@yahoo.com',
  capabilities: ['mail'],
  password: 'app-password',
  config: { username: 'me@yahoo.com', imap: { host: 'imap.mail.yahoo.com', port: 993, security: 'tls' } },
};

let ctx: TestContext | undefined;
afterEach(() => ctx?.close());

function bed(seeds: FakeAccountSeed[], routes: FakeFetchRoute[], imap = new FakeImapServer({ mailboxes: [{ path: 'INBOX', uidValidity: 1n, messages: [message(1)] }] })) {
  ctx = createTestContext({ accounts: seeds, fetchRoutes: routes });
  const register = createMailModule({ imapConnect: imap.factory() });
  const { app } = createApp(ctx, { modules: [{ name: 'mail', prefixes, register }], webDist: null });
  return { imap, get: (path: string) => testRequest(app, 'GET', path) };
}

describe('GET /api/mail/:accountId/folders', () => {
  it('Gmail: the owner labels as a tree', async () => {
    const t = bed([GMAIL], [
      {
        match: `${GMAIL_API}/labels`,
        respond: { json: { labels: [{ id: 'Label_1', name: 'Work', type: 'user' }, { id: 'Label_2', name: 'Work/Q1', type: 'user' }] } },
      },
    ]);
    const res = await t.get('/api/mail/g1/folders');
    expect(res.status).toBe(200);
    const body = (await res.json()) as MailFoldersResponse;
    expect(body.folders.map((f) => [f.id, f.parentId])).toEqual([['Label_1', null], ['Label_2', 'Label_1']]);
  });

  it('Outlook: walks child folders', async () => {
    const t = bed([OUTLOOK], [
      { match: /mailFolders\/(inbox|sentitems|drafts|junkemail|deleteditems)\?\$select=id$/, respond: (req) => ({ json: { id: `id-${/mailFolders\/(\w+)\?/.exec(req.url)?.[1]}` } }) },
      { match: `${GRAPH_API}/me/mailFolders?`, respond: { json: { value: [{ id: 'id-inbox', displayName: 'Inbox', childFolderCount: 1 }, { id: 'F2', displayName: 'Clients', childFolderCount: 0 }] } } },
      { match: `${GRAPH_API}/me/mailFolders/id-inbox/childFolders?`, respond: { json: { value: [{ id: 'F3', displayName: 'Receipts', childFolderCount: 0 }] } } },
    ]);
    const res = await t.get('/api/mail/m1/folders');
    expect(res.status).toBe(200);
    const body = (await res.json()) as MailFoldersResponse;
    expect(body.folders.map((f) => [f.id, f.parentId, f.role])).toEqual([
      ['id-inbox', null, 'inbox'],
      ['F3', 'id-inbox', null],
      ['F2', null, null],
    ]);
  });

  it('IMAP: mailboxes as a tree, and a custom folder is listed in the summary', async () => {
    const imap = new FakeImapServer({
      list: [listEntry('INBOX'), listEntry('Clients'), listEntry('Clients/Acme')],
      mailboxes: [
        { path: 'INBOX', uidValidity: 1n, messages: [message(1)] },
        { path: 'Clients/Acme', uidValidity: 7n, messages: [message(5, { subject: 'Acme invoice' })] },
      ],
    });
    const t = bed([YAHOO], [], imap);
    const r0 = await t.get('/api/mail/y1/folders');
    const tree = (await r0.json()) as MailFoldersResponse;
    expect(tree.folders.map((f) => [f.id, f.parentId])).toEqual([['INBOX', null], ['Clients', null], ['Clients/Acme', 'Clients']]);

    const res = await t.get(`/api/mail/summary?folder=${encodeURIComponent('y1:Clients/Acme')}&folder=${encodeURIComponent('y1:Nope')}`);
    const [summary] = (await res.json()) as MailAccountSummary[];
    expect(summary?.messages.map((m) => [m.subject, m.folderName])).toEqual([['Acme invoice', 'Acme'], ['Message 1', undefined]]);
  });

  it('404 for an unknown account', async () => {
    const t = bed([GMAIL], []);
    expect((await t.get('/api/mail/nope/folders')).status).toBe(404);
  });
});
