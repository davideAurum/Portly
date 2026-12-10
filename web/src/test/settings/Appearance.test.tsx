import { act, screen, waitFor } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { afterEach, describe, expect, it } from 'vitest';
import { uploadUrl } from '@portly/shared';
import { capabilitiesFor, setCapabilitiesForTests } from '../../capabilities.ts';
import { setServerAssetSource } from '../../static/assets.ts';
import { useApplyTheme } from '../../theme/useTheme.ts';
import AppearanceSettings, { replacementPatch } from '../../settings/sections/Appearance.tsx';
import { createFakeServer } from '../fakeServer.ts';
import { manualAssetSource } from '../hybrid.ts';
import { renderWithProviders } from '../render.tsx';

function WithTheme() {
  useApplyTheme();
  return <AppearanceSettings />;
}

describe('Appearance settings', () => {
  it('applies changes to the page immediately and saves them with a debounced merge patch', async () => {
    const server = createFakeServer([]);
    const { requestsTo } = renderWithProviders(<WithTheme />, { apiMocks: server.mocks });
    const user = userEvent.setup();

    await user.click(await screen.findByRole('radio', { name: 'Dark' }));
    // Live preview: the theme is applied before the server has seen anything.
    await waitFor(() => expect(document.documentElement.getAttribute('data-theme')).toBe('dark'));
    await user.click(screen.getByRole('radio', { name: 'Compact' }));
    await user.click(screen.getByRole('radio', { name: 'Red' }));
    await waitFor(() => expect(document.documentElement.style.getPropertyValue('--pt-accent')).toBe('#ef4444'));
    expect(document.documentElement.getAttribute('data-density')).toBe('compact');

    await waitFor(() => expect(server.settings.appearance).toMatchObject({ mode: 'dark', density: 'compact', accent: '#ef4444' }));
    // Rapid edits are combined into as few requests as the debounce allows.
    expect(requestsTo('PATCH /api/settings').length).toBeLessThanOrEqual(3);
    // Server responses never undo edits that are still pending.
    expect(document.documentElement.style.getPropertyValue('--pt-accent')).toBe('#ef4444');
  });

  it('switching background type replaces the whole background object', async () => {
    const server = createFakeServer([]);
    const { requestsTo } = renderWithProviders(<WithTheme />, { apiMocks: server.mocks });
    const user = userEvent.setup();
    await user.click(await screen.findByRole('radio', { name: 'Color' }));
    await waitFor(() => expect(requestsTo('PATCH /api/settings')).toHaveLength(1));
    expect(requestsTo('PATCH /api/settings')[0]!.body).toEqual({
      appearance: { background: { type: 'color', color: '#0b4f63', angle: null, stops: null } },
    });
    expect(server.settings.appearance.background).toEqual({ type: 'color', color: '#0b4f63' });
    expect(document.documentElement.style.getPropertyValue('--pt-backdrop')).toBe('#0b4f63');
  });

  it('switching Image → Gradient → Image brings the uploaded photo back (UX-11)', async () => {
    const server = createFakeServer([]);
    const uploadId = '8f654906-1111-4111-8111-111111111111';
    server.settings.appearance.background = { type: 'image', uploadId, blur: 4, dim: 0.3 };
    renderWithProviders(<WithTheme />, { apiMocks: server.mocks });
    const user = userEvent.setup();
    await user.click(await screen.findByRole('radio', { name: 'Gradient' }));
    await waitFor(() => expect(server.settings.appearance.background).toMatchObject({ type: 'gradient' }));
    await user.click(screen.getByRole('radio', { name: 'Image' }));
    await waitFor(() => expect(server.settings.appearance.background).toEqual({ type: 'image', uploadId, blur: 4, dim: 0.3 }));
    expect(screen.queryByText('Choose an image or drop it here')).toBeNull();
  });

  it('frosted glass is one setting for every PC, outside the synced theme, and this PC may override it', async () => {
    const server = createFakeServer([]);
    server.settings.appearance.background = { type: 'image', uploadId: '8f654906-1111-4111-8111-111111111111', blur: 0, dim: 0.2 };
    renderWithProviders(<WithTheme />, { apiMocks: server.mocks });
    const user = userEvent.setup();
    const toggle = await screen.findByRole('switch', { name: /Frosted glass/ });
    expect(toggle).not.toBeChecked();
    await waitFor(() => expect(document.documentElement.getAttribute('data-glass')).toBe('clear'));

    // Every PC: saved in general settings, never in the theme.
    await user.click(toggle);
    await waitFor(() => expect(document.documentElement.getAttribute('data-glass')).toBe('frosted'));
    await waitFor(() => expect(server.settings.general.frostedGlass).toBe(true));
    expect(server.settings.appearance).not.toHaveProperty('frostedGlass');
    expect(window.localStorage.getItem('portly:frosted-glass')).toBeNull();

    // This PC turns it off for itself only.
    await user.click(screen.getByRole('radio', { name: 'Off' }));
    await waitFor(() => expect(document.documentElement.getAttribute('data-glass')).toBe('clear'));
    expect(window.localStorage.getItem('portly:frosted-glass')).toBe('0');
    expect(server.settings.general.frostedGlass).toBe(true);
    expect(screen.getByText(/Now off here\./)).toBeInTheDocument();

    // Reset appearance turns it off everywhere and drops this PC's override.
    await user.click(screen.getByRole('button', { name: 'Reset appearance to defaults' }));
    expect(window.localStorage.getItem('portly:frosted-glass')).toBeNull();
    expect(screen.getByRole('radio', { name: 'Same as every PC' })).toBeChecked();
    await waitFor(() => expect(server.settings.general.frostedGlass).toBe(false));
    expect(toggle).not.toBeChecked();
  });

  it('edits gradient stops within the 2–5 bounds', async () => {
    const server = createFakeServer([]);
    renderWithProviders(<WithTheme />, { apiMocks: server.mocks });
    const user = userEvent.setup();
    const add = await screen.findByRole('button', { name: 'Add color stop' });
    expect(screen.getByRole('button', { name: 'Remove stop 1' })).toBeDisabled();
    for (let i = 0; i < 3; i++) await user.click(add);
    expect(add).toBeDisabled();
    expect(screen.getAllByRole('slider', { name: /Stop \d position/ })).toHaveLength(5);
    await waitFor(() => expect(server.settings.appearance.background).toMatchObject({ type: 'gradient' }));
    await waitFor(() => expect((server.settings.appearance.background as { stops: unknown[] }).stops).toHaveLength(5));
  });

  it('resets appearance to the defaults with a null patch, and frosted glass off', async () => {
    const server = createFakeServer([]);
    server.settings.appearance = { ...server.settings.appearance, mode: 'dark', radius: 3 };
    const { requestsTo } = renderWithProviders(<WithTheme />, { apiMocks: server.mocks });
    const user = userEvent.setup();
    await user.click(await screen.findByRole('button', { name: 'Reset appearance to defaults' }));
    await waitFor(() => expect(requestsTo('PATCH /api/settings')).toHaveLength(1));
    expect(requestsTo('PATCH /api/settings')[0]!.body).toEqual({ appearance: null, general: { frostedGlass: false } });
    await waitFor(() => expect(server.settings.appearance.mode).toBe('system'));
  });

  it('replacementPatch nulls stale keys', () => {
    expect(replacementPatch({ type: 'gradient', angle: 1, stops: [] }, { type: 'color', color: '#000000' })).toEqual({
      type: 'color',
      color: '#000000',
      angle: null,
      stops: null,
    });
  });
});

describe('Appearance on the Portly server on this PC (Pages build, hybrid mode)', () => {
  afterEach(() => setServerAssetSource(null));

  it('shows the background image (page backdrop and preview) once the server has delivered it, never the raw /api URL', async () => {
    setCapabilitiesForTests(capabilitiesFor(true, 'server'));
    const fake = manualAssetSource();
    setServerAssetSource(fake.source);
    const server = createFakeServer([]);
    const uploadId = '8f654906-1111-4111-8111-111111111111';
    server.settings.appearance.background = { type: 'image', uploadId, blur: 4, dim: 0.3 };
    const { container } = renderWithProviders(<WithTheme />, { apiMocks: server.mocks });

    await waitFor(() => expect(document.documentElement.getAttribute('data-backdrop')).toBe('image'));
    // Not loaded yet: no image anywhere (the page color shows), and the load has started.
    expect(document.documentElement.style.getPropertyValue('--pt-backdrop')).toBe('none');
    expect(document.documentElement.style.getPropertyValue('--pt-backdrop-blur')).toBe('4px');
    expect(container.querySelector('img')).toBeNull();
    await waitFor(() => expect(fake.load).toHaveBeenCalledWith(uploadUrl(uploadId)));

    act(() => fake.finish(uploadUrl(uploadId), 'blob:http://pages.example/photo'));
    // The dim (0.3) is a dark layer over the photo.
    await waitFor(() =>
      expect(document.documentElement.style.getPropertyValue('--pt-backdrop')).toBe(
        'linear-gradient(rgb(0 0 0 / 0.3), rgb(0 0 0 / 0.3)), url("blob:http://pages.example/photo")',
      ),
    );
    expect(container.querySelector('img')).toHaveAttribute('src', 'blob:http://pages.example/photo');
    expect(document.documentElement.style.cssText).not.toContain('/api/uploads/');
  });
});
