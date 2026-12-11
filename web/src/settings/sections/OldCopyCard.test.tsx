/**
 * This browser's old copy in Settings -> Import & export: offered only on a Pages page that uses
 * Portly on a PC and only while the copy holds anything; Download and remove saves the export
 * file first and removes the copy after it; a copy that can't be read is not removed; Remove
 * without downloading asks first.
 */
import { afterEach, describe, expect, it, vi } from 'vitest';
import { screen, waitFor, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { capabilitiesFor, setCapabilitiesForTests } from '../../capabilities.ts';
import { renderWithProviders } from '../../test/render.tsx';
import ImportExportSettings from './ImportExport.tsx';
import { oldCopyFilename, setOldCopyModuleForTests } from './OldCopyCard.tsx';

const captured = vi.hoisted(() => ({ files: [] as { blob: Blob; name: string }[] }));

vi.mock('../../lib/download.ts', () => ({
  saveBlob: (blob: Blob, name: string) => {
    captured.files.push({ blob, name });
  },
}));

const EXPORT_TEXT = '{"format":"portly-export"}';

function fakeOldCopy(options: { present?: boolean; exportFails?: boolean } = {}) {
  const calls: string[] = [];
  const module = {
    findOldCopy: vi.fn(async () => options.present ?? true),
    exportOldCopy: vi.fn(async () => {
      calls.push('export');
      if (options.exportFails) throw new DOMException('broken', 'UnknownError');
      return EXPORT_TEXT;
    }),
    removeOldCopy: vi.fn(async () => {
      calls.push('remove');
      return 'removed' as const;
    }),
  };
  setOldCopyModuleForTests(module);
  return { module, calls };
}

const pagesServer = () => setCapabilitiesForTests(capabilitiesFor(true, 'server'));

afterEach(() => {
  setOldCopyModuleForTests(null);
  captured.files.length = 0;
});

async function card(): Promise<HTMLElement> {
  const heading = await screen.findByRole('heading', { name: "This browser's old copy" });
  return heading.closest('section') as HTMLElement;
}

describe("this browser's old copy", () => {
  it('is not offered on Portly’s own page or on a page that runs on the browser copy', async () => {
    const { module } = fakeOldCopy();
    for (const caps of [capabilitiesFor(false, 'server'), capabilitiesFor(true, 'browser')]) {
      setCapabilitiesForTests(caps);
      const view = renderWithProviders(<ImportExportSettings />, { toaster: false });
      expect(await screen.findByRole('heading', { name: 'Export' })).toBeInTheDocument();
      expect(screen.queryByRole('heading', { name: "This browser's old copy" })).not.toBeInTheDocument();
      view.unmount();
    }
    expect(module.findOldCopy).not.toHaveBeenCalled();
  });

  it('is not offered when there is no copy', async () => {
    pagesServer();
    const { module } = fakeOldCopy({ present: false });
    renderWithProviders(<ImportExportSettings />, { toaster: false });
    await waitFor(() => expect(module.findOldCopy).toHaveBeenCalled());
    expect(screen.queryByRole('heading', { name: "This browser's old copy" })).not.toBeInTheDocument();
  });

  it('Download and remove saves the export file, then removes the copy, and the card goes', async () => {
    pagesServer();
    const { calls } = fakeOldCopy();
    renderWithProviders(<ImportExportSettings />);
    const section = await card();
    expect(section).toHaveTextContent("Your main PC's data isn't touched.");
    await userEvent.setup().click(within(section).getByRole('button', { name: 'Download and remove' }));
    expect(await screen.findByText("This browser's old copy is removed.")).toBeInTheDocument();
    expect(calls).toEqual(['export', 'remove']);
    expect(captured.files).toHaveLength(1);
    expect(captured.files[0]?.name).toBe(oldCopyFilename());
    expect(await captured.files[0]?.blob.text()).toBe(EXPORT_TEXT);
    expect(screen.queryByRole('heading', { name: "This browser's old copy" })).not.toBeInTheDocument();
  });

  it('a copy that cannot be read is not removed', async () => {
    pagesServer();
    const { module } = fakeOldCopy({ exportFails: true });
    renderWithProviders(<ImportExportSettings />);
    const section = await card();
    await userEvent.setup().click(within(section).getByRole('button', { name: 'Download and remove' }));
    expect(await screen.findByText(/couldn't be read, so nothing was removed/)).toBeInTheDocument();
    expect(module.removeOldCopy).not.toHaveBeenCalled();
    expect(captured.files).toHaveLength(0);
    expect(screen.getByRole('heading', { name: "This browser's old copy" })).toBeInTheDocument();
  });

  it('Remove without downloading asks first; Cancel keeps it, Remove removes it', async () => {
    pagesServer();
    const { module } = fakeOldCopy();
    const user = userEvent.setup();
    renderWithProviders(<ImportExportSettings />);
    await user.click(within(await card()).getByRole('button', { name: 'Remove without downloading' }));
    let dialog = await screen.findByRole('dialog', { name: "Remove this browser's old copy?" });
    expect(dialog).toHaveTextContent("Remove this browser's old copy?");
    await user.click(within(dialog).getByRole('button', { name: 'Cancel' }));
    expect(module.removeOldCopy).not.toHaveBeenCalled();

    await user.click(within(await card()).getByRole('button', { name: 'Remove without downloading' }));
    dialog = await screen.findByRole('dialog', { name: "Remove this browser's old copy?" });
    await user.click(within(dialog).getByRole('button', { name: 'Remove' }));
    expect(await screen.findByText("This browser's old copy is removed.")).toBeInTheDocument();
    expect(module.exportOldCopy).not.toHaveBeenCalled();
    expect(captured.files).toHaveLength(0);
  });
});
