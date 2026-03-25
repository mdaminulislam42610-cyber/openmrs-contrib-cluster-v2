#!/usr/bin/env bash
set -euo pipefail

# Usage:
#   sudo bash setup-lxc-openmrs.sh <CTID>
# Example:
#   sudo bash setup-lxc-openmrs.sh 120
#
# This runs on Proxmox host and applies base LXC settings
# recommended for k3s/OpenMRS.

if [[ "${EUID}" -ne 0 ]]; then
  echo "Run as root on Proxmox host."
  exit 1
fi

if [[ $# -ne 1 ]]; then
  echo "Usage: $0 <CTID>"
  exit 1
fi

CTID="$1"
CONF_FILE="/etc/pve/lxc/${CTID}.conf"

if [[ ! -f "${CONF_FILE}" ]]; then
  echo "Container config not found: ${CONF_FILE}"
  exit 1
fi

echo "[1/5] Applying pct settings to CT ${CTID}..."
pct set "${CTID}" -features nesting=1,keyctl=1
pct set "${CTID}" -cores 4
pct set "${CTID}" -memory 8192
pct set "${CTID}" -swap 2048
pct set "${CTID}" -onboot 1

ensure_line() {
  local line="$1"
  if ! grep -Fqx "${line}" "${CONF_FILE}"; then
    echo "${line}" >> "${CONF_FILE}"
  fi
}

echo "[2/5] Ensuring required LXC config lines..."
ensure_line "lxc.apparmor.profile: unconfined"
ensure_line "lxc.cgroup2.devices.allow: a"
ensure_line "lxc.cap.drop:"
ensure_line "lxc.mount.auto: proc:rw sys:rw"

echo "[3/5] Restarting container..."
pct restart "${CTID}"

echo "[4/5] Waiting for container to boot..."
sleep 5

echo "[5/5] Done."
echo "Now enter the container and continue with DEPLOYMENT_LXC.md:"
echo "  pct enter ${CTID}"
