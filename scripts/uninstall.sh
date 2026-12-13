#!/bin/bash
# Uninstall the KDE virtual-display + Sunshine orchestration.
# Reverses scripts/install.sh: tears down any active virtual display, removes the
# installed scripts, autostart entry, config hooks, UFW rules and the systemd
# unit. Safe to run when nothing is installed.
set -u
GREEN='\033[0;32m'; YELLOW='\033[1;33m'; RED='\033[0;31m'; NC='\033[0m'
info() { echo -e "${GREEN}[+]${NC} $1"; }
warn() { echo -e "${YELLOW}[!]${NC} $1"; }
err()  { echo -e "${RED}[x]${NC} $1"; exit 1; }

BIN="$HOME/.local/bin"
CONF="$HOME/.config/sunshine/sunshine.conf"
SHARE="$HOME/.local/share"
PHYS_FILE="$SHARE/sunshine-physical-outputs.list"
INHIBIT_PIDFILE="$SHARE/sunshine-inhibit.pid"
SCRIPTS="display-backend.sh sunshine-start.sh sunshine-connect.sh sunshine-disconnect.sh sunshine-after-sleep.sh"

# --- 0. Reconcile display state before removing the backend -----------------
# If a session is active (or was interrupted), restore the physical output and
# release the inhibitor so the machine is never left blind.
if [ -f "$BIN/display-backend.sh" ]; then
    # shellcheck source=display-backend.sh
    source "$BIN/display-backend.sh"
    destroy_virtual_display 2>/dev/null || true
fi
if [ -s "$PHYS_FILE" ]; then
    while read -r name; do
        [ -n "$name" ] && kscreen-doctor "output.$name.enable" >/dev/null 2>&1
    done < "$PHYS_FILE"
fi
[ -f "$INHIBIT_PIDFILE" ] && kill "$(cat "$INHIBIT_PIDFILE")" 2>/dev/null

# --- 1. Remove installed scripts ---------------------------------------------
info "Removing scripts from ~/.local/bin"
for s in $SCRIPTS; do
    rm -f "$BIN/$s"
done

# --- 2. Remove autostart entry ------------------------------------------------
info "Removing autostart entry"
rm -f "$HOME/.config/autostart/sunshine-headless.desktop"

# --- 3. Remove our hooks from sunshine.conf -----------------------------------
# Only lines that reference this project's scripts/values are removed; any
# other content of the file is left untouched.
if [ -f "$CONF" ]; then
    info "Cleaning sunshine.conf"
    if grep '^global_prep_cmd' "$CONF" 2>/dev/null | grep -q "$BIN/sunshine-connect.sh"; then
        sed -i '/^global_prep_cmd/d' "$CONF"
    else
        warn "global_prep_cmd does not reference these scripts — left untouched"
    fi
    sed -i '/^output_name *= *Virtual-SunshineHeadless$/d' "$CONF"
else
    warn "sunshine.conf not found — nothing to clean"
fi

# --- 4. Remove UFW rules (if UFW is active) ------------------------------------
if systemctl is-active --quiet ufw; then
    LAN="$(ip route | awk '/proto kernel/ && /src/ {print $1; exit}')"
    if [ -n "$LAN" ]; then
        info "Removing Sunshine ports from UFW"
        sudo -A ufw delete allow from "$LAN" to any port 47984:48010 proto tcp comment 'Sunshine TCP' 2>/dev/null || true
        sudo -A ufw delete allow from "$LAN" to any port 47998:48010 proto udp comment 'Sunshine UDP' 2>/dev/null || true
        sudo -A ufw delete allow from "$LAN" to any port 5353 proto udp comment 'mDNS discovery' 2>/dev/null || true
    else
        warn "Could not detect LAN CIDR — remove the 'Sunshine' UFW rules manually"
    fi
fi

# --- 5. Remove the post-resume systemd unit --------------------------------------
info "Removing post-resume unit"
sudo -A systemctl disable --now sunshine-after-sleep.service 2>/dev/null || true
sudo -A rm -f /etc/systemd/system/sunshine-after-sleep.service
sudo -A systemctl daemon-reload

# --- 6. Re-enable the packaged Sunshine service (install.sh disabled it) -------
systemctl --user enable --now app-dev.lizardbyte.app.Sunshine.service 2>/dev/null \
    && info "Re-enabled packaged Sunshine service" \
    || warn "Could not re-enable packaged Sunshine service (was it enabled before?)"

# --- 7. Remove state and log files ----------------------------------------------
info "Removing state files"
rm -f "$SHARE/sunshine-headless.log" "$SHARE/sunshine-vdisplay.pid" \
      "$SHARE/sunshine-vdisplay.name" "$PHYS_FILE" "$INHIBIT_PIDFILE"

info "Done. Sunshine config at $CONF (if present) keeps its other settings."
