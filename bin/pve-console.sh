#!/usr/bin/env bash
# Opens a console for a guest and returns immediately (fire-and-forget).
#   LXC -> terminal window running `ssh -t ... pct enter <vmid>`
#   VM, spice=1 -> SPICE console: .vv ticket generated via `pvesh` over SSH,
#                  opened with remote-viewer in its own native window
#   VM, spice=0 -> noVNC console opened as a borderless browser "app" window
#
# Contract: always exits 0, always emits exactly one JSON object on stdout.
#   success -> {"ok":true}
#   failure -> {"error":"..."}
#
# Usage: pve-console.sh <endpoint> <sshUser> <type:lxc|qemu> <vmid> <name> <node> <spice:0|1> <terminal> <browser>
set -uo pipefail

ENDPOINT="${1:-}"
SSH_USER="${2:-root}"
TYPE="${3:-}"
VMID="${4:-}"
NAME="${5:-}"
NODE="${6:-}"
SPICE="${7:-0}"
TERMINAL="${8:-xdg-terminal-exec}"
BROWSER="${9:-chromium}"

emit_error() {
  printf '{"error":%s}\n' "$(printf '%s' "$1" | jq -Rs . 2>/dev/null || echo '"internal"')"
  exit 0
}

command -v jq >/dev/null 2>&1 || { printf '{"error":"jq is not installed"}\n'; exit 0; }

[[ "$ENDPOINT" =~ ^https://([A-Za-z0-9._-]+)(:([0-9]{1,5}))?/?$ ]] \
  || emit_error "invalid endpoint: expected https://host[:port]"
HOST="${BASH_REMATCH[1]}"
PORT="${BASH_REMATCH[3]:-8006}"

[[ "$TYPE"     =~ ^(lxc|qemu)$ ]]         || emit_error "invalid type: $TYPE"
[[ "$VMID"     =~ ^[0-9]+$ ]]             || emit_error "invalid vmid: $VMID"
[[ "$NODE"     =~ ^[A-Za-z0-9._-]+$ ]]    || emit_error "invalid node: $NODE"
[[ "$SSH_USER" =~ ^[A-Za-z0-9_-]+$ ]]     || emit_error "invalid ssh user"
[[ "$TERMINAL" =~ ^[A-Za-z0-9._/-]+$ ]]   || emit_error "invalid terminal command"
[[ "$BROWSER"  =~ ^[A-Za-z0-9._/-]+$ ]]   || emit_error "invalid browser command"

if [[ "$TYPE" == "lxc" ]]; then
  setsid "$TERMINAL" -- ssh -t "${SSH_USER}@${HOST}" "pct enter $VMID" \
    </dev/null >/dev/null 2>&1 &
  disown
  printf '{"ok":true}\n'
  exit 0
fi

# --- VM: SPICE -------------------------------------------------------------
if [[ "$SPICE" == "1" ]]; then
  command -v remote-viewer >/dev/null 2>&1 \
    || emit_error "remote-viewer not installed (pacman -S virt-viewer)"

  json=$(ssh -o BatchMode=yes -o ConnectTimeout=5 -o StrictHostKeyChecking=accept-new \
    "${SSH_USER}@${HOST}" "pvesh create /nodes/${NODE}/qemu/${VMID}/spiceproxy --output-format=json" 2>&1)
  [[ $? -eq 0 ]] || emit_error "spiceproxy failed: ${json:0:200}"

  vv=$(printf '%s' "$json" | jq -r '["[virt-viewer]"] + (to_entries | map("\(.key)=\(.value)")) | .[]' 2>/dev/null)
  [[ -n "$vv" ]] || emit_error "unexpected spiceproxy payload"
  # `pvesh` runs locally on the node and has no HTTP Host header to infer
  # the public-facing hostname from, so it fills `proxy=` with the node's
  # internal name (e.g. pve.local) instead of the address we actually
  # connect to. Force it back to the endpoint's host, which is always
  # reachable since we just SSHed into it.
  vv=$(printf '%s\n' "$vv" | sed -E "s#^proxy=http://[^:]+:#proxy=http://${HOST}:#")

  tmp=$(mktemp --suffix=.vv)
  printf '%s\n' "$vv" > "$tmp"

  setsid remote-viewer "$tmp" </dev/null >/dev/null 2>&1 &
  disown
  ( sleep 60; rm -f "$tmp" ) &
  disown

  printf '{"ok":true}\n'
  exit 0
fi

# --- VM: noVNC fallback ------------------------------------------------------
vmname_enc=$(printf '%s' "$NAME" | jq -sRr '@uri')
url="https://${HOST}:${PORT}/?console=kvm&novnc=1&vmid=${VMID}&vmname=${vmname_enc}&node=${NODE}&resize=off&cmd="

setsid "$BROWSER" --app="$url" </dev/null >/dev/null 2>&1 &
disown

printf '{"ok":true}\n'
