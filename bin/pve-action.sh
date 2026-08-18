#!/usr/bin/env bash
# Start/stop/shutdown/reboot a guest via the Proxmox API (VM.PowerMgmt),
# not SSH — narrows what a bug in this script could do to "start/stop a
# guest" instead of "run arbitrary commands as root on the host".
#
# Contract: always exits 0, always emits exactly one JSON object on stdout.
#   success -> {"ok":true}
#   failure -> {"error":"..."}
#
# Usage: pve-action.sh <endpoint> <credentialsFile> <caBundle> <type:lxc|qemu> <node> <vmid> <action:start|stop|shutdown|reboot>
set -uo pipefail

ENDPOINT="${1:-}"
CRED_FILE="${2:-}"
CA_BUNDLE="${3:-}"
TYPE="${4:-}"
NODE="${5:-}"
VMID="${6:-}"
ACTION="${7:-}"

[[ -z "$CRED_FILE" ]] && CRED_FILE="$HOME/.config/omarchy/proxmox/actions-credentials"

emit_error() {
  printf '{"error":%s}\n' "$(printf '%s' "$1" | jq -Rs . 2>/dev/null || echo '"internal"')"
  exit 0
}

command -v jq   >/dev/null 2>&1 || { printf '{"error":"jq is not installed"}\n'; exit 0; }
command -v curl >/dev/null 2>&1 || emit_error "curl is not installed"

# Same discipline as pve-status.sh: every field that ends up in the request
# URL or the config stream is constrained to a fixed shape or a fixed set of
# values before use, so nothing here can be turned into a second command or
# a second curl directive.
[[ "$ENDPOINT" =~ ^https://[A-Za-z0-9._-]+(:[0-9]{1,5})?/?$ ]] \
  || emit_error "invalid endpoint: expected https://host[:port]"
[[ "$TYPE"   =~ ^(lxc|qemu)$ ]]                   || emit_error "invalid type: $TYPE"
[[ "$NODE"   =~ ^[A-Za-z0-9._-]+$ ]]              || emit_error "invalid node: $NODE"
[[ "$VMID"   =~ ^[0-9]+$ ]]                       || emit_error "invalid vmid: $VMID"
[[ "$ACTION" =~ ^(start|stop|shutdown|reboot)$ ]] || emit_error "invalid action: $ACTION"

[[ -r "$CRED_FILE" ]] || emit_error "credentials file not readable: $CRED_FILE"

# shellcheck source=/dev/null
source "$CRED_FILE"
[[ -n "${PVE_TOKEN_ID:-}" && -n "${PVE_TOKEN_SECRET:-}" ]] \
  || emit_error "PVE_TOKEN_ID / PVE_TOKEN_SECRET missing in $CRED_FILE"

curl_args=(--silent --show-error --fail-with-body --config -)
[[ -n "$CA_BUNDLE" ]] && curl_args+=(--cacert "$CA_BUNDLE")

# Token and URL go to curl over stdin, never argv, so neither shows up in
# /proc/<pid>/cmdline for another process on the box to read.
pve_curl_post() {
  printf 'header = "Authorization: PVEAPIToken=%s=%s"\nrequest = "POST"\nmax-time = %s\nurl = "%s"\n' \
    "$PVE_TOKEN_ID" "$PVE_TOKEN_SECRET" "$2" "$1" \
  | curl "${curl_args[@]}"
}

redact() { printf '%s' "${1//"$PVE_TOKEN_SECRET"/REDACTED}"; }

kind="qemu"
[[ "$TYPE" == "lxc" ]] && kind="lxc"

url="${ENDPOINT%/}/api2/json/nodes/${NODE}/${kind}/${VMID}/status/${ACTION}"
if ! out=$(pve_curl_post "$url" 8 2>&1); then
  emit_error "${ACTION} failed: $(redact "${out:0:200}")"
fi

printf '{"ok":true}\n'
