/**
 * Settings → Devices (ARCHITECTURE §4.2 remote branch, shared/src/devices.ts): the other PCs that
 * use this Portly through the reverse proxy on the main PC. Three cards:
 *
 * - *Other PCs*: the address they use (`PORTLY_REMOTE_ORIGIN`) and the port the proxy must point
 *   at, or how to set them up; with the Pages site's address also known, a link that fills the
 *   address into that site's connect page on a new PC;
 * - *Waiting for approval*: each request with the name the other PC gave itself, its browser, the
 *   code to compare with that PC's screen, and **Approve** / **Deny**. Approving works on the main
 *   PC (Portly's own page or the paired Pages site) and on a connected PC's own Portly page (the main
 *   PC may be headless; the new device then shows "Approved from <PC>"); the Pages site on another
 *   PC sees the list without the buttons and a line saying where to approve;
 * - *Connected PCs*: each device with its browser, when it connected and was last used, a "This
 *   PC" badge for the page's own device, "Signed in with Tailscale" for one that needed no approval
 *   (`PORTLY_REMOTE_LOGIN`; the Other PCs card then says Tailscale sign-in is on), and **Remove**, which stops its cookie at once. Other PCs
 *   are removed from the main PC (its own page or the paired Pages site): on another PC only
 *   **Disconnect this PC** is offered, which removes that PC's own device.
 * - *Connected phones*, once there is one: `reporter` devices, which can report what is playing and
 *   nothing else (docs/design/phone-now-playing.md). Their requests say so before they are approved.
 *
 * The list is polled every few seconds while the page is open, so a request shows up by itself.
 * On a page load whose data lives in this browser (the Pages build's browser backend) there is no
 * server to manage: a note says so, says to connect the site to Portly on the main PC first, and
 * links to the connect page (`#/connect`) for Portly on another PC.
 */
import { useState, type ReactNode } from 'react';
import { Check, Laptop, MonitorSmartphone, Smartphone, Trash2, X } from 'lucide-react';
import type { DeviceRequestSummary, DeviceSummary } from '@portly/shared';
import { usePairings } from '../../api/pairing.ts';
import { useApproveDevice, useDenyDevice, useDevices, useDisconnectDevice, useRevokeDevice } from '../../api/devices.ts';
import { getCapabilities } from '../../capabilities.ts';
import { hubLink } from '../../localServer/hubs.ts';
import { Badge } from '../../ui/Badge.tsx';
import { Banner } from '../../ui/Banner.tsx';
import { Button } from '../../ui/Button.tsx';
import { CopyField } from '../../ui/CopyField.tsx';
import { ConfirmDialog } from '../../ui/Dialog.tsx';
import { EmptyState } from '../../ui/EmptyState.tsx';
import { ErrorState } from '../../ui/ErrorState.tsx';
import { ExternalLink } from '../../ui/ExternalLink.tsx';
import { Field } from '../../ui/Field.tsx';
import { RelativeTime } from '../../ui/RelativeTime.tsx';
import { FactList, SettingsCard } from '../../ui/Section.tsx';
import { SkeletonList } from '../../ui/Skeleton.tsx';
import { toast } from '../../ui/toast.ts';
import { daysUntilIdleExpiry, expiryText } from './deviceExpiry.ts';
import pairStyles from '../../app/PairPage.module.css';
import styles from '../../styles/settings.module.css';

/** Stands where a PC's browser would: a helper app has none, and this is what matters about it. */
const REPORTER_BADGE = 'Reports what is playing';
/** A device approved by itself because Tailscale named the owner's login (PORTLY_REMOTE_LOGIN). */
const TAILSCALE_BADGE = 'Signed in with Tailscale';

/** Most recently active first (last use, else connection time). */
function byRecentUse(a: DeviceSummary, b: DeviceSummary): number {
  return Date.parse(b.lastUsedAt ?? b.createdAt) - Date.parse(a.lastUsedAt ?? a.createdAt);
}

/** How to let other PCs in: the server reads the variables at start-up. */
export function RemoteSetupSteps() {
  return (
    <>
      <ol className={pairStyles.steps}>
        <li>
          Put an HTTPS reverse proxy in front of Portly on this PC. Tailscale Serve is the documented one: it is reachable only from your own
          devices, with a real certificate and no firewall change. Never use Tailscale Funnel, which would put Portly on the public internet.
        </li>
        <li>
          Point the proxy at Portly’s port for other PCs: the main port plus one, <code className={pairStyles.code}>5758</code> by default
          (for example <code className={pairStyles.code}>tailscale serve --bg 5758</code>).
        </li>
        <li>
          From your Portly folder run <code className={pairStyles.code}>scripts\setup.ps1 -RemoteOrigin &lt;address&gt;</code> with the
          address the proxy gives you, for example <code className={pairStyles.code}>https://&lt;pc&gt;.&lt;tailnet&gt;.ts.net</code> (add{' '}
          <code className={pairStyles.code}>-Trigger Logon</code> if you use Logon mode). It saves <code className={pairStyles.code}>PORTLY_REMOTE_ORIGIN</code>{' '}
          and restarts Portly with it. Setting the variable by hand and re-running{' '}
          <code className={pairStyles.code}>scripts\install-autostart.ps1</code> does the same.
        </li>
        <li>
          On the other PC, open your Pages site (it offers <strong>Use Portly on another PC</strong>) or that address directly, and choose a
          name; then approve the request here.
        </li>
      </ol>
      <p className={pairStyles.text}>
        The step-by-step guide is <code className={pairStyles.code}>docs/setup/other-pcs.md</code> in the Portly folder.
      </p>
    </>
  );
}

export default function DevicesSettings() {
  const caps = getCapabilities();
  if (caps.backend === 'browser') {
    return (
      <div className={styles.stack}>
        <SettingsCard title="Other PCs" description="Other PCs connect to Portly running on the main PC, not to the copy in this browser.">
          <p className={styles.intro}>
            This page’s data lives in this browser, so there is nothing for another PC to connect to here. Other PCs are set up and approved on
            the main PC, in Settings → Devices.
          </p>
          {caps.pagesBuild ? (
            <>
              <p className={styles.intro}>
                Is this the main PC? Connect this site to Portly on this PC first (<strong>Pair this browser</strong> in the Portly status at the
                bottom of the page); this section then shows the PCs waiting for approval.
              </p>
              <p className={styles.intro}>
                Is Portly running on another PC of yours? This browser can use it through this same site:{' '}
                <a href="#/connect">connect to Portly on your main PC</a>.
              </p>
            </>
          ) : null}
        </SettingsCard>
      </div>
    );
  }
  return <DevicesOnServer />;
}

function DevicesOnServer() {
  const caps = getCapabilities();
  // The main PC and a connected PC on Portly's own page may approve (a headless main PC has no desktop to do it
  // on); the Pages site on another PC may not (the server refuses it).
  const fromOtherPc = caps.remoteClient;
  const devices = useDevices({ poll: true });
  const data = devices.data;
  // A PC let in by Tailscale sign-in, or approved by another PC, may not approve others (the server refuses it).
  const me = data?.devices.find((d) => d.current);
  const canDecide = !caps.remoteClient || (!caps.pagesBuild && me !== undefined && me.approvedVia === 'main-pc' && me.approvedBy === null);

  if (data === undefined) {
    return (
      <div className={styles.stack}>
        <SettingsCard title="Other PCs">
          {devices.isError ? <ErrorState error={devices.error} onRetry={() => void devices.refetch()} compact /> : <SkeletonList rows={2} />}
        </SettingsCard>
      </div>
    );
  }

  const list = [...data.devices].sort(byRecentUse);
  const pcs = list.filter((device) => device.scope !== 'reporter');
  const phones = list.filter((device) => device.scope === 'reporter');
  return (
    <div className={styles.stack}>
      <SettingsCard
        id="remote-access"
        title="Other PCs"
        description={
          data.remoteOrigin === null
            ? 'Other PCs can’t connect yet: Portly on this PC does not know the address they would use.'
            : 'Other PCs open this address, ask to connect, and use Portly here once you approve them.'
        }
      >
        {data.remoteOrigin === null ? (
          <RemoteSetupSteps />
        ) : (
          <>
            <FactList items={[{ label: 'Address for other PCs', value: <ExternalLink href={data.remoteOrigin}>{data.remoteOrigin}</ExternalLink> }]} />
            {/* The Pages site is the one showing this; Portly's own page has to ask which it is (the main PC only). */}
            {caps.pagesBuild ? (
              <HubLink pagesUrl={`${window.location.origin}${window.location.pathname}`} remoteOrigin={data.remoteOrigin} />
            ) : !caps.remoteClient ? (
              <OwnPageHubLink remoteOrigin={data.remoteOrigin} />
            ) : null}
            {data.tailscaleSignIn ? (
              <p className={styles.intro}>
                Tailscale sign-in is on: a device signed in to Tailscale as you connects without approval and shows up under Connected PCs
                as <strong>{TAILSCALE_BADGE}</strong>. Remove any you don’t recognize.
              </p>
            ) : null}
          </>
        )}
      </SettingsCard>

      <SettingsCard
        id="device-requests"
        title="Waiting for approval"
        description={
          canDecide
            ? fromOtherPc
              ? 'Approve a request only when the code here matches the one on that device’s screen. The main PC records that this PC approved it.'
              : 'Approve a request only when the code here matches the one on that device’s screen.'
            : 'Requests are approved on the main PC, or on a PC that is already connected.'
        }
      >
        {data.requests.length === 0 ? (
          <p className={styles.intro}>No PC is asking to connect right now. A request shows up here by itself while this page is open.</p>
        ) : (
          <ul className={styles.list} aria-label="Requests waiting for approval">
            {data.requests.map((request) => (
              <RequestRow key={request.id} request={request} canDecide={canDecide} fromOtherPc={fromOtherPc} />
            ))}
          </ul>
        )}
        {!canDecide && data.requests.length > 0 ? (
          <Banner tone="info" title="Approve on the main PC">
            Open Portly on the main PC, or on a PC that was approved there (Settings → Devices), to approve or deny these requests.
          </Banner>
        ) : null}
      </SettingsCard>

      <SettingsCard
        id="connected-devices"
        title="Connected PCs"
        description={caps.remoteClient ? 'PCs that may use Portly on the main PC. They are managed there.' : 'PCs that may use Portly here. Removing one stops it at once.'}
      >
        {pcs.length === 0 ? (
          <EmptyState icon={Laptop} title="No other PC is connected" body="Once you approve a request, that PC shows up here." />
        ) : (
          <ul className={styles.list} aria-label="Connected PCs">
            {pcs.map((device) => (
              <DeviceRow key={device.id} device={device} />
            ))}
          </ul>
        )}
      </SettingsCard>

      {phones.length > 0 ? (
        <SettingsCard
          id="connected-phones"
          title="Connected phones"
          description={
            caps.remoteClient
              ? 'Phones that report what is playing, and can do nothing else. They are managed on the main PC.'
              : 'Phones that report what is playing, and can do nothing else. Removing one stops it at once.'
          }
        >
          <ul className={styles.list} aria-label="Connected phones">
            {phones.map((device) => (
              <DeviceRow key={device.id} device={device} />
            ))}
          </ul>
        </SettingsCard>
      ) : null}
    </div>
  );
}

/** A link that opens the Pages site's connect page with this address listed. */
function HubLink({ pagesUrl, remoteOrigin }: { pagesUrl: string | null; remoteOrigin: string }) {
  const link = hubLink(pagesUrl, remoteOrigin);
  if (link === null) return null;
  return (
    <Field label="Link for another PC" help="Open it on the other PC: the Pages site then lists this address. You still approve that PC here.">
      <CopyField value={link} label="Link" />
    </Field>
  );
}

function OwnPageHubLink({ remoteOrigin }: { remoteOrigin: string }) {
  const pairings = usePairings();
  return <HubLink pagesUrl={pairings.data?.pagesUrl ?? null} remoteOrigin={remoteOrigin} />;
}

function RequestRow({ request, canDecide, fromOtherPc }: { request: DeviceRequestSummary; canDecide: boolean; fromOtherPc: boolean }) {
  const approve = useApproveDevice();
  const deny = useDenyDevice();
  const busy = approve.isPending || deny.isPending;
  const reporter = request.scope === 'reporter';
  const Icon = reporter ? Smartphone : MonitorSmartphone;
  return (
    <li className={styles.listItem}>
      <Icon aria-hidden="true" width={18} height={18} />
      <div className={styles.grow}>
        <div className={styles.inlineRow}>
          <span className={styles.itemTitle}>{request.label}</span>
          <Badge tone="neutral">{reporter ? REPORTER_BADGE : request.browser}</Badge>
        </div>
        <span className={styles.itemMeta}>
          Code <span className={styles.mono}>{request.code}</span>
          {' · '}
          asked <RelativeTime date={request.createdAt} />
          {' · '}
          expires <RelativeTime date={request.expiresAt} />
        </span>
        {reporter ? <div className={styles.itemMeta}>This device can only report what is playing. It can’t see or change anything else in Portly.</div> : null}
      </div>
      {canDecide ? (
        <div className={styles.itemActions}>
          <Button
            size="sm"
            variant="ghost"
            icon={X}
            loading={deny.isPending}
            disabled={busy}
            // The hook's onError shows the toast; the handler only keeps the rejection from going unhandled.
            onClick={() => void deny.mutateAsync(request.id).then(() => toast.success(`${request.label} was denied.`), () => undefined)}
            aria-label={`Deny ${request.label}`}
          >
            Deny
          </Button>
          <Button
            size="sm"
            variant="primary"
            icon={Check}
            loading={approve.isPending}
            disabled={busy}
            onClick={() => void approve.mutateAsync(request.id).then(() => toast.success(`${request.label} was approved${fromOtherPc ? ' from this PC' : ''}. It connects by itself.`), () => undefined)}
            aria-label={`Approve ${request.label}`}
          >
            Approve
          </Button>
        </div>
      ) : null}
    </li>
  );
}

function DeviceRow({ device }: { device: DeviceSummary }) {
  const revoke = useRevokeDevice();
  const disconnect = useDisconnectDevice();
  const [confirming, setConfirming] = useState(false);
  // On another PC the server refuses removing other devices; that PC may only disconnect itself.
  const remote = getCapabilities().remoteClient;
  const offered = remote ? device.current : true;
  const label = remote ? 'Disconnect this PC' : `Remove ${device.label}`;
  const reporter = device.scope === 'reporter';
  const Icon = reporter ? Smartphone : Laptop;
  const expiresInDays = daysUntilIdleExpiry(device, Date.now());
  let meta: ReactNode;
  if (device.lastUsedAt === null) meta = 'never used';
  else
    meta = (
      <>
        last used <RelativeTime date={device.lastUsedAt} />
      </>
    );
  return (
    <li className={styles.listItem}>
      <Icon aria-hidden="true" width={18} height={18} />
      <div className={styles.grow}>
        <div className={styles.inlineRow}>
          <span className={styles.itemTitle}>{device.label}</span>
          <Badge tone="neutral">{reporter ? REPORTER_BADGE : device.browser}</Badge>
          {device.current ? <Badge tone="success">This PC</Badge> : null}
          {device.approvedVia === 'tailscale' ? <Badge tone="accent">{TAILSCALE_BADGE}</Badge> : null}
          {expiresInDays !== null ? (
            <Badge tone="warning" title="A device that is not used for 30 days is disconnected. Open Portly on it to keep it.">
              {expiryText(expiresInDays)}
            </Badge>
          ) : null}
          {device.approvedBy !== null ? <Badge tone="accent">Approved from {device.approvedBy}</Badge> : null}
        </div>
        <span className={styles.itemMeta}>
          Connected <RelativeTime date={device.createdAt} />
          {' · '}
          {meta}
        </span>
      </div>
      {offered ? (
        <div className={styles.itemActions}>
          <Button size="sm" variant="ghost" icon={Trash2} onClick={() => setConfirming(true)} aria-label={label}>
            {remote ? 'Disconnect' : 'Remove'}
          </Button>
        </div>
      ) : null}
      <ConfirmDialog
        open={confirming}
        onOpenChange={setConfirming}
        title={remote ? 'Disconnect this PC?' : `Remove ${device.label}?`}
        description={
          device.current
            ? 'This PC stops using Portly at once and sees the connect screen again. To use Portly here again, ask to connect and approve the request on the main PC.'
            : reporter
              ? 'That phone stops reporting what is playing. To let it in again, it asks to connect and you approve the new request here.'
              : 'That PC can no longer use Portly. To let it in again, it asks to connect and you approve the new request here.'
        }
        confirmLabel={remote ? 'Disconnect' : 'Remove'}
        destructive
        onConfirm={async () => {
          if (remote) await disconnect.mutateAsync();
          else await revoke.mutateAsync(device.id);
          toast.success(remote ? 'This PC was disconnected.' : `${device.label} was removed.`);
          if (device.current) window.location.reload();
        }}
      />
    </li>
  );
}
