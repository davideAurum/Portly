/**
 * Settings → Devices: the setup steps without a remote origin, the requests with Approve and Deny
 * (on the main PC only: its own page or the paired Pages site), the connected PCs with Remove, and
 * the note on a page load whose data lives in this browser.
 */
import { screen, waitFor, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { describe, expect, it, vi } from 'vitest';
import type { DevicesResponse } from '@portly/shared';
import { DEVICES_POLL_MS } from '../../api/devices.ts';
import { qk } from '../../api/keys.ts';
import { capabilitiesFor, setCapabilitiesForTests } from '../../capabilities.ts';
import { mockError, mockResponse, renderWithProviders } from '../../test/render.tsx';
import DevicesSettings from './Devices.tsx';

const NOW = Date.now();

function devices(overrides: Partial<DevicesResponse> = {}): DevicesResponse {
  return {
    remoteOrigin: 'https://pc.tailnet.example',
    tailscaleSignIn: false,
    devices: [
      { id: 'd1', label: 'Laptop', browser: 'Edge on Windows', scope: 'full', approvedVia: 'main-pc', approvedBy: null, createdAt: new Date(NOW - 86_400_000).toISOString(), lastUsedAt: new Date(NOW - 60_000).toISOString(), current: false },
      { id: 'd2', label: 'Desk', browser: 'Chrome on Windows', scope: 'full', approvedVia: 'main-pc', approvedBy: null, createdAt: new Date(NOW - 3_600_000).toISOString(), lastUsedAt: null, current: true },
    ],
    requests: [
      { id: 'r1', code: 'K7Q-4MP', label: 'Tablet', browser: 'Safari on iOS', scope: 'full', createdAt: new Date(NOW - 30_000).toISOString(), expiresAt: new Date(NOW + 570_000).toISOString() },
    ],
    ...overrides,
  };
}

describe('Devices settings', () => {
  it('lists the address, the request with its code and the connected PCs; approves a request', async () => {
    const user = userEvent.setup();
    const t = renderWithProviders(<DevicesSettings />, {
      apiMocks: {
        'GET /api/devices': () => devices(),
        'POST /api/devices/requests/:id/approve': { approved: true },
      },
    });
    expect(await screen.findByText('https://pc.tailnet.example')).toBeInTheDocument();
    // Polled while the page is open, and only while the tab is visible; never persisted.
    const query = t.queryClient.getQueryCache().find({ queryKey: qk.devices(), exact: true });
    expect(query?.observers[0]?.options.refetchInterval).toBe(DEVICES_POLL_MS);
    expect(query?.observers[0]?.options.refetchIntervalInBackground).toBe(false);
    expect(query?.meta).toEqual({ persist: false });
    const requests = screen.getByRole('list', { name: 'Requests waiting for approval' });
    expect(within(requests).getByText('Tablet')).toBeInTheDocument();
    expect(within(requests).getByText('K7Q-4MP')).toBeInTheDocument();
    expect(within(requests).getByText('Safari on iOS')).toBeInTheDocument();
    const connected = screen.getByRole('list', { name: 'Connected PCs' });
    expect(within(connected).getAllByRole('listitem').map((li) => li.textContent?.slice(0, 4))).toEqual(['Lapt', 'Desk']);
    expect(within(connected).getByText('This PC')).toBeInTheDocument();

    await user.click(screen.getByRole('button', { name: 'Approve Tablet' }));
    await waitFor(() => expect(t.requestsTo('POST /api/devices/requests/r1/approve')).toHaveLength(1));
    expect((await screen.findAllByText('Tablet was approved. It connects by itself.')).length).toBeGreaterThan(0);
    // The list is asked again after the decision.
    await waitFor(() => expect(t.requestsTo('GET /api/devices').length).toBeGreaterThanOrEqual(2));
  });

  it('offers a link that hands the address to another PC', async () => {
    renderWithProviders(<DevicesSettings />, {
      apiMocks: {
        'GET /api/devices': () => devices({ remoteOrigin: 'https://desk.tail1234.ts.net' }),
        'GET /api/pairings': { pagesUrl: 'https://site.example/portly/', instanceId: 'instance-A', pairings: [] },
      },
    });
    expect(await screen.findByRole('textbox', { name: 'Link for another PC' })).toHaveValue(
      'https://site.example/portly/#/connect?hub=desk.tail1234.ts.net',
    );
  });

  it('builds the link from the Pages site showing it, on a connected PC too, without asking about pairings', async () => {
    setCapabilitiesForTests(capabilitiesFor(true, 'server', true));
    const t = renderWithProviders(<DevicesSettings />, {
      apiMocks: { 'GET /api/devices': () => devices({ remoteOrigin: 'https://desk.tail1234.ts.net' }) },
    });
    expect(await screen.findByRole('textbox', { name: 'Link for another PC' })).toHaveValue(
      `${window.location.origin}${window.location.pathname}#/connect?hub=desk.tail1234.ts.net`,
    );
    expect(t.requestsTo('GET /api/pairings')).toHaveLength(0);
  });

  it('offers no link without a Pages site', async () => {
    const t = renderWithProviders(<DevicesSettings />, {
      apiMocks: {
        'GET /api/devices': () => devices({ remoteOrigin: 'https://desk.tail1234.ts.net' }),
        'GET /api/pairings': { pagesUrl: null, instanceId: 'instance-A', pairings: [] },
      },
    });
    await waitFor(() => expect(t.requestsTo('GET /api/pairings')).toHaveLength(1));
    expect(screen.queryByRole('textbox', { name: 'Link for another PC' })).not.toBeInTheDocument();
  });

  it('says when Tailscale sign-in is on and marks the PCs that got in that way', async () => {
    const [laptop, desk] = devices().devices;
    if (laptop === undefined || desk === undefined) throw new Error('fixture');
    renderWithProviders(<DevicesSettings />, {
      apiMocks: { 'GET /api/devices': () => devices({ tailscaleSignIn: true, devices: [{ ...laptop, approvedVia: 'tailscale' }, desk] }) },
    });
    expect(await screen.findByText(/Tailscale sign-in is on/)).toBeInTheDocument();
    const connected = screen.getByRole('list', { name: 'Connected PCs' });
    const [first, second] = within(connected).getAllByRole('listitem');
    expect(within(first!).getByText('Signed in with Tailscale')).toBeInTheDocument();
    expect(within(second!).queryByText('Signed in with Tailscale')).not.toBeInTheDocument();
  });

  it('says nothing about Tailscale sign-in while it is off', async () => {
    renderWithProviders(<DevicesSettings />, { apiMocks: { 'GET /api/devices': () => devices() } });
    await screen.findByText('Tablet');
    expect(screen.queryByText(/Tailscale sign-in is on/)).not.toBeInTheDocument();
    expect(screen.queryByText('Signed in with Tailscale')).not.toBeInTheDocument();
  });

  describe('phones', () => {
    const phoneRequest = { id: 'r2', code: 'P4X-9TW', label: 'Test phone', browser: 'Unknown browser', scope: 'reporter' as const, createdAt: new Date(NOW - 30_000).toISOString(), expiresAt: new Date(NOW + 570_000).toISOString() };
    const phone = { id: 'd3', label: 'Test phone', browser: 'Unknown browser', scope: 'reporter' as const, approvedVia: 'main-pc' as const, approvedBy: null, createdAt: new Date(NOW - 86_400_000).toISOString(), lastUsedAt: new Date(NOW - 60_000).toISOString(), current: false };

    it('says plainly what a phone asking to connect could do, and approves it like any other', async () => {
      const user = userEvent.setup();
      const t = renderWithProviders(<DevicesSettings />, {
        apiMocks: { 'GET /api/devices': () => devices({ requests: [phoneRequest] }), 'POST /api/devices/requests/:id/approve': { approved: true } },
      });
      const requests = await screen.findByRole('list', { name: 'Requests waiting for approval' });
      expect(within(requests).getByText('Reports what is playing')).toBeInTheDocument();
      expect(within(requests).getByText(/can only report what is playing/)).toBeInTheDocument();
      expect(within(requests).queryByText('Unknown browser')).not.toBeInTheDocument();
      expect(within(requests).getByText('P4X-9TW')).toBeInTheDocument();
      await user.click(screen.getByRole('button', { name: 'Approve Test phone' }));
      await waitFor(() => expect(t.requestsTo('POST /api/devices/requests/r2/approve')).toHaveLength(1));
    });

    it('says nothing of the kind about a PC', async () => {
      renderWithProviders(<DevicesSettings />, { apiMocks: { 'GET /api/devices': () => devices() } });
      await screen.findByText('Tablet');
      expect(screen.queryByText(/can only report what is playing/)).not.toBeInTheDocument();
      expect(screen.queryByRole('list', { name: 'Connected phones' })).not.toBeInTheDocument();
    });

    it('lists a phone apart from the PCs, and removes it after saying what that does', async () => {
      const user = userEvent.setup();
      const t = renderWithProviders(<DevicesSettings />, {
        apiMocks: { 'GET /api/devices': () => devices({ devices: [...devices().devices, phone] }), 'DELETE /api/devices/:id': mockResponse(204) },
      });
      const phones = await screen.findByRole('list', { name: 'Connected phones' });
      expect(within(phones).getByText('Test phone')).toBeInTheDocument();
      expect(within(phones).getByText('Reports what is playing')).toBeInTheDocument();
      expect(within(screen.getByRole('list', { name: 'Connected PCs' })).queryByText('Test phone')).not.toBeInTheDocument();
      await user.click(screen.getByRole('button', { name: 'Remove Test phone' }));
      const dialog = await screen.findByRole('dialog', { name: 'Remove Test phone?' });
      expect(within(dialog).getByText(/stops reporting what is playing/)).toBeInTheDocument();
      await user.click(within(dialog).getByRole('button', { name: 'Remove' }));
      await waitFor(() => expect(t.requestsTo('DELETE /api/devices/d3')).toHaveLength(1));
    });

    it('still says no PC is connected when only a phone is', async () => {
      renderWithProviders(<DevicesSettings />, { apiMocks: { 'GET /api/devices': () => devices({ devices: [phone], requests: [] }) } });
      expect(await screen.findByRole('list', { name: 'Connected phones' })).toBeInTheDocument();
      expect(screen.getByText('No other PC is connected')).toBeInTheDocument();
    });

    it('on another PC lists a phone without a way to remove it', async () => {
      setCapabilitiesForTests(capabilitiesFor(false, 'server', true));
      renderWithProviders(<DevicesSettings />, { apiMocks: { 'GET /api/devices': () => devices({ devices: [...devices().devices, phone] }) } });
      expect(await screen.findByRole('list', { name: 'Connected phones' })).toBeInTheDocument();
      expect(screen.getByText(/They are managed on the main PC/)).toBeInTheDocument();
      expect(screen.queryByRole('button', { name: /Test phone/ })).not.toBeInTheDocument();
    });
  });

  it('shows an error with Retry when the list cannot be loaded', async () => {
    const user = userEvent.setup();
    let failing = true;
    renderWithProviders(<DevicesSettings />, { apiMocks: { 'GET /api/devices': () => (failing ? mockError(500, 'internal') : devices()) } });
    const retry = await screen.findByRole('button', { name: 'Retry' });
    failing = false;
    await user.click(retry);
    expect(await screen.findByText('https://pc.tailnet.example')).toBeInTheDocument();
  });

  it('takes a request already decided elsewhere (404) as denied, and a device already gone as removed', async () => {
    const user = userEvent.setup();
    renderWithProviders(<DevicesSettings />, {
      apiMocks: {
        'GET /api/devices': () => devices(),
        'POST /api/devices/requests/:id/deny': mockError(404, 'not_found'),
        'DELETE /api/devices/:id': mockError(404, 'not_found'),
      },
    });
    await user.click(await screen.findByRole('button', { name: 'Deny Tablet' }));
    expect((await screen.findAllByText('Tablet was denied.')).length).toBeGreaterThan(0);
    await user.click(screen.getByRole('button', { name: 'Remove Laptop' }));
    const dialog = await screen.findByRole('dialog', { name: 'Remove Laptop?' });
    await user.click(within(dialog).getByRole('button', { name: 'Remove' }));
    expect((await screen.findAllByText('Laptop was removed.')).length).toBeGreaterThan(0);
    expect(screen.queryByText(/could not be/)).not.toBeInTheDocument();
  });

  it('says so when a request cannot be approved', async () => {
    const user = userEvent.setup();
    renderWithProviders(<DevicesSettings />, {
      apiMocks: { 'GET /api/devices': () => devices(), 'POST /api/devices/requests/:id/approve': mockError(500, 'internal', '') },
    });
    await user.click(await screen.findByRole('button', { name: 'Approve Tablet' }));
    expect((await screen.findAllByText('The request could not be approved.')).length).toBeGreaterThan(0);
  });

  it('denies a request', async () => {
    const user = userEvent.setup();
    const t = renderWithProviders(<DevicesSettings />, {
      apiMocks: { 'GET /api/devices': () => devices(), 'POST /api/devices/requests/:id/deny': mockResponse(204) },
    });
    await user.click(await screen.findByRole('button', { name: 'Deny Tablet' }));
    await waitFor(() => expect(t.requestsTo('POST /api/devices/requests/r1/deny')).toHaveLength(1));
    expect((await screen.findAllByText('Tablet was denied.')).length).toBeGreaterThan(0);
  });

  it('removes a connected PC after confirming', async () => {
    const user = userEvent.setup();
    const t = renderWithProviders(<DevicesSettings />, {
      apiMocks: { 'GET /api/devices': () => devices(), 'DELETE /api/devices/:id': mockResponse(204) },
    });
    await user.click(await screen.findByRole('button', { name: 'Remove Laptop' }));
    const dialog = await screen.findByRole('dialog', { name: 'Remove Laptop?' });
    await user.click(within(dialog).getByRole('button', { name: 'Remove' }));
    await waitFor(() => expect(t.requestsTo('DELETE /api/devices/d1')).toHaveLength(1));
    expect((await screen.findAllByText('Laptop was removed.')).length).toBeGreaterThan(0);
  });

  it('shows the setup steps while other PCs are not set up', async () => {
    renderWithProviders(<DevicesSettings />, { apiMocks: { 'GET /api/devices': () => devices({ remoteOrigin: null, devices: [], requests: [] }) } });
    expect(await screen.findByText(/PORTLY_REMOTE_ORIGIN/)).toBeInTheDocument();
    expect(screen.getByText(/tailscale serve --bg 5758/)).toBeInTheDocument();
    expect(screen.getByText('No other PC is connected')).toBeInTheDocument();
  });

  it('on another PC (its own Portly page) approves and denies, but removes only itself', async () => {
    setCapabilitiesForTests(capabilitiesFor(false, 'server', true));
    const user = userEvent.setup();
    const t = renderWithProviders(<DevicesSettings />, {
      apiMocks: { 'GET /api/devices': () => devices(), 'POST /api/devices/requests/:id/approve': { approved: true } },
    });
    expect(await screen.findByText('Tablet')).toBeInTheDocument();
    expect(screen.getByText(/The main PC records that this PC approved it/)).toBeInTheDocument();
    expect(screen.getByRole('button', { name: 'Deny Tablet' })).toBeInTheDocument();
    expect(screen.queryByText('Approve on the main PC')).not.toBeInTheDocument();
    await user.click(screen.getByRole('button', { name: 'Approve Tablet' }));
    await waitFor(() => expect(t.requestsTo('POST /api/devices/requests/r1/approve')).toHaveLength(1));
    // Removing other PCs stays on the main PC; this PC may only disconnect itself.
    expect(screen.queryByRole('button', { name: 'Remove Laptop' })).not.toBeInTheDocument();
    expect(screen.getByRole('button', { name: 'Disconnect this PC' })).toBeInTheDocument();
  });

  it('a PC let in by Tailscale or approved by another PC sees the requests without the buttons', async () => {
    setCapabilitiesForTests(capabilitiesFor(false, 'server', true));
    const base = devices();
    for (const patch of [{ approvedVia: 'tailscale' as const }, { approvedBy: 'Laptop' }]) {
      const { unmount } = renderWithProviders(<DevicesSettings />, {
        apiMocks: { 'GET /api/devices': () => ({ ...base, devices: base.devices.map((d) => (d.current ? { ...d, ...patch } : d)) }) },
      });
      expect(await screen.findByText('Tablet')).toBeInTheDocument();
      expect(screen.queryByRole('button', { name: 'Approve Tablet' })).not.toBeInTheDocument();
      expect(screen.getByText('Approve on the main PC')).toBeInTheDocument();
      unmount();
    }
  });

  it('shows which PC approved a device', async () => {
    setCapabilitiesForTests(capabilitiesFor(false, 'server'));
    const base = devices();
    renderWithProviders(<DevicesSettings />, {
      apiMocks: { 'GET /api/devices': () => ({ ...base, devices: base.devices.map((d) => (d.label === 'Laptop' ? { ...d, approvedBy: 'Desk' } : d)) }) },
    });
    expect(await screen.findByText('Approved from Desk')).toBeInTheDocument();
  });

  it('on another PC, Disconnect this PC removes its own device and reloads', async () => {
    setCapabilitiesForTests(capabilitiesFor(false, 'server', true));
    const user = userEvent.setup();
    const reload = vi.fn();
    vi.spyOn(window, 'location', 'get').mockReturnValue({ ...window.location, reload } as Location);
    const t = renderWithProviders(<DevicesSettings />, { apiMocks: { 'GET /api/devices': () => devices(), 'DELETE /api/device': mockResponse(204) } });
    await user.click(await screen.findByRole('button', { name: 'Disconnect this PC' }));
    const dialog = await screen.findByRole('dialog', { name: 'Disconnect this PC?' });
    await user.click(within(dialog).getByRole('button', { name: 'Disconnect' }));
    await waitFor(() => expect(t.requestsTo('DELETE /api/device')).toHaveLength(1));
    await waitFor(() => expect(reload).toHaveBeenCalled());
    // The connect screen that follows must not sign this browser in again.
    expect(localStorage.getItem('portly:auto-connect-stopped')).toBe('1');
  });

  it('on the Pages site paired on the main PC approves and denies, and removes PCs, as Portly’s own page does', async () => {
    setCapabilitiesForTests(capabilitiesFor(true, 'server'));
    const user = userEvent.setup();
    const t = renderWithProviders(<DevicesSettings />, {
      apiMocks: { 'GET /api/devices': () => devices(), 'POST /api/devices/requests/:id/approve': { approved: true } },
    });
    await user.click(await screen.findByRole('button', { name: 'Approve Tablet' }));
    await waitFor(() => expect(t.requestsTo('POST /api/devices/requests/r1/approve')).toHaveLength(1));
    expect(screen.getByRole('button', { name: 'Deny Tablet' })).toBeInTheDocument();
    expect(screen.getByRole('button', { name: 'Remove Laptop' })).toBeInTheDocument();
    expect(screen.queryByText('Approve on the main PC')).not.toBeInTheDocument();
    expect(screen.queryByRole('link', { name: /on this PC/ })).not.toBeInTheDocument();
  });

  it('on the Pages site connected to another PC’s Portly leaves approving to the main PC', async () => {
    setCapabilitiesForTests(capabilitiesFor(true, 'server', true));
    renderWithProviders(<DevicesSettings />, { apiMocks: { 'GET /api/devices': () => devices() } });
    expect(await screen.findByText('Tablet')).toBeInTheDocument();
    expect(screen.queryByRole('button', { name: 'Approve Tablet' })).not.toBeInTheDocument();
    expect(screen.getByText('Approve on the main PC')).toBeInTheDocument();
    expect(screen.getByRole('button', { name: 'Disconnect this PC' })).toBeInTheDocument();
  });

  it('on a page whose data lives in this browser says to connect the site on the main PC first', () => {
    setCapabilitiesForTests(capabilitiesFor(true, 'browser'));
    const t = renderWithProviders(<DevicesSettings />);
    expect(screen.getByText(/nothing for another PC to connect to here/)).toBeInTheDocument();
    expect(screen.getByText(/Connect this site to Portly on this PC first/)).toBeInTheDocument();
    expect(screen.getByRole('link', { name: 'connect to Portly on your main PC' })).toHaveAttribute('href', '#/connect');
    expect(t.requests).toHaveLength(0);
  });
});
