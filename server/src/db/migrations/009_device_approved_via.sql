-- 009_device_approved_via: how a device got in (security/devices.ts, shared/src/devices.ts).
-- 'main-pc' is how every device got in until now (approved on the main PC), so each existing one
-- stays as it is. 'tailscale' is approved by itself because Tailscale Serve named the owner's login
-- (PORTLY_REMOTE_LOGIN, ARCHITECTURE section 20).

ALTER TABLE devices ADD COLUMN approved_via TEXT NOT NULL DEFAULT 'main-pc' CHECK (approved_via IN ('main-pc', 'tailscale'));
ALTER TABLE device_requests ADD COLUMN approved_via TEXT NOT NULL DEFAULT 'main-pc' CHECK (approved_via IN ('main-pc', 'tailscale'));
