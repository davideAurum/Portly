-- 010_device_approved_by: which connected device approved a request (security/devices.ts).
-- NULL is every device until now (approved on the main PC) and any approved by the main PC or by
-- Tailscale sign-in; a device id means an already-connected PC approved it (ARCHITECTURE section 20).

ALTER TABLE devices ADD COLUMN approved_by TEXT;
ALTER TABLE device_requests ADD COLUMN approved_by TEXT;
