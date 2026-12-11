/**
 * This browser's old copy (B.11 phase 2, ARCHITECTURE §16): a Pages page that uses Portly on the
 * main PC never runs the copy Portly keeps in the browser, so that copy is old. Shown only on such
 * a page, and only while the copy holds anything (`static/oldCopy.ts`). The user downloads it (the
 * usual export file, which imports like any other) and it is removed, or removes it without
 * downloading after a confirmation. Nothing is removed before one of the two, and a failed export
 * removes nothing.
 */
import { useState } from 'react';
import { useQuery, useQueryClient } from '@tanstack/react-query';
import { Download, Trash2 } from 'lucide-react';
import { getCapabilities } from '../../capabilities.ts';
import { saveBlob } from '../../lib/download.ts';
import { Button } from '../../ui/Button.tsx';
import { ConfirmDialog } from '../../ui/Dialog.tsx';
import { SettingsCard } from '../../ui/Section.tsx';
import { toast } from '../../ui/toast.ts';

/** The query that says whether this browser still holds its own copy. */
export const OLD_COPY_KEY = ['old-browser-copy'] as const;

/** `portly-browser-copy-2026-12-10.json` (local date). */
export function oldCopyFilename(date: Date = new Date()): string {
  const pad = (n: number) => String(n).padStart(2, '0');
  return `portly-browser-copy-${date.getFullYear()}-${pad(date.getMonth() + 1)}-${pad(date.getDate())}.json`;
}

type OldCopyModule = Pick<typeof import('../../static/oldCopy.ts'), 'findOldCopy' | 'exportOldCopy' | 'removeOldCopy'>;

let moduleForTests: OldCopyModule | null = null;

/** Tests (the web project builds without `__PORTLY_STATIC__`): what the card uses instead (null restores it). */
export function setOldCopyModuleForTests(module: OldCopyModule | null): void {
  moduleForTests = module;
}

/** Behind `__PORTLY_STATIC__`, so the server build's bundle never carries the in-browser backend. */
async function loadOldCopy(): Promise<OldCopyModule> {
  if (moduleForTests !== null) return moduleForTests;
  if (!__PORTLY_STATIC__) throw new Error('Only the Pages build keeps a copy in the browser');
  return import('../../static/oldCopy.ts');
}

/** True on a Pages page whose data comes from Portly on a PC: only there can the browser's copy be old. */
export function offersOldCopy(): boolean {
  const caps = getCapabilities();
  return caps.pagesBuild && caps.backend === 'server';
}

const REMOVED = "This browser's old copy is removed.";
const PENDING = "This browser's old copy is removed once its other Portly tabs are closed or reloaded.";

export function OldCopyCard() {
  const queryClient = useQueryClient();
  const present = useQuery({
    queryKey: OLD_COPY_KEY,
    queryFn: async () => (await loadOldCopy()).findOldCopy(),
    // Read straight from this browser's storage: nothing to persist or refetch on focus.
    staleTime: Infinity,
    gcTime: 0,
    meta: { persist: false },
  });
  const [busy, setBusy] = useState(false);
  const [confirming, setConfirming] = useState(false);

  if (present.data !== true) return null;

  const remove = async (): Promise<void> => {
    const result = await (await loadOldCopy()).removeOldCopy();
    queryClient.setQueryData(OLD_COPY_KEY, false);
    if (result === 'removed') toast.success(REMOVED);
    else toast.info(PENDING);
  };

  const downloadAndRemove = async () => {
    setBusy(true);
    try {
      const text = await (await loadOldCopy()).exportOldCopy();
      if (text !== null) saveBlob(new Blob([text], { type: 'application/json' }), oldCopyFilename());
    } catch {
      toast.error("The old copy couldn't be read, so nothing was removed. Try again, or remove it without downloading.");
      setBusy(false);
      return;
    }
    try {
      await remove();
    } catch {
      toast.error("The file was downloaded, but the browser didn't remove the old copy. Try again.");
    } finally {
      setBusy(false);
    }
  };

  return (
    <>
      <SettingsCard
        title="This browser's old copy"
        description="Before this browser used your main PC, Portly kept its settings, launch pad and images in the browser. That copy isn't used any more, and changes made in it never reached your main PC. Download it as a file you can import later, and it's removed from this browser. Your main PC's data isn't touched."
        actions={
          <>
            <Button icon={Download} variant="primary" onClick={() => void downloadAndRemove()} loading={busy}>
              Download and remove
            </Button>
            <Button icon={Trash2} onClick={() => setConfirming(true)} disabled={busy}>
              Remove without downloading
            </Button>
          </>
        }
      />
      <ConfirmDialog
        open={confirming}
        onOpenChange={setConfirming}
        title="Remove this browser's old copy?"
        description="Its settings, launch pad and images are deleted from this browser for good, and can't be downloaded afterwards. Your main PC's data isn't touched."
        confirmLabel="Remove"
        destructive
        onConfirm={async () => {
          try {
            await remove();
          } catch (error) {
            toast.error("The browser didn't remove the old copy. Try again.");
            throw error;
          }
        }}
      />
    </>
  );
}
