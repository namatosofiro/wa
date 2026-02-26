#!/bin/bash
#
# Wazuh Agent Installer - macOS
#
# Usage:
#   sudo ./install-agent-macos.sh
#   sudo ./install-agent-macos.sh --manager 192.168.1.68 --name "mac-design"
#

set -e

# --- Default Configuration ---
MANAGER_IP="192.168.1.68"
AGENT_NAME="$(hostname -s)"
WAZUH_VERSION="4.14.3"
OSSEC_DIR="/Library/Ossec"

# --- Parse Arguments ---
while [[ $# -gt 0 ]]; do
    case "$1" in
        --manager|-m)
            MANAGER_IP="$2"
            shift 2
            ;;
        --name|-n)
            AGENT_NAME="$2"
            shift 2
            ;;
        --version|-v)
            WAZUH_VERSION="$2"
            shift 2
            ;;
        --help|-h)
            echo "Usage: sudo $0 [OPTIONS]"
            echo ""
            echo "Options:"
            echo "  --manager, -m IP     Wazuh Manager IP (default: 192.168.1.68)"
            echo "  --name, -n NAME      Agent name (default: hostname)"
            echo "  --version, -v VER    Wazuh version (default: 4.8.0)"
            echo "  --help, -h           Show this help"
            echo ""
            echo "Examples:"
            echo "  sudo $0"
            echo "  sudo $0 --manager 192.168.1.68 --name mac-ceo"
            exit 0
            ;;
        *)
            echo "Unknown option: $1"
            exit 1
            ;;
    esac
done

# --- Check root ---
if [ "$EUID" -ne 0 ]; then
    echo "[ERROR] This script must be run as root (use sudo)"
    exit 1
fi

# --- Detect architecture ---
ARCH=$(uname -m)
if [ "$ARCH" = "arm64" ]; then
    PKG_ARCH="arm64"
    echo "Detected: Apple Silicon (arm64)"
elif [ "$ARCH" = "x86_64" ]; then
    PKG_ARCH="intel64"
    echo "Detected: Intel (x86_64)"
else
    echo "[ERROR] Unsupported architecture: $ARCH"
    exit 1
fi

PKG_URL="https://packages.wazuh.com/4.x/macos/wazuh-agent-${WAZUH_VERSION}-1.${PKG_ARCH}.pkg"
PKG_PATH="/tmp/wazuh-agent-${WAZUH_VERSION}.pkg"

echo ""
echo "============================================"
echo "  Wazuh Agent Installer - macOS"
echo "============================================"
echo ""
echo "  Manager:       $MANAGER_IP"
echo "  Agent Name:    $AGENT_NAME"
echo "  Version:       $WAZUH_VERSION"
echo "  Architecture:  $PKG_ARCH"
echo ""

# --- Step 1: Check if already installed ---
if [ -d "$OSSEC_DIR" ]; then
    echo "[!] Wazuh Agent already installed at $OSSEC_DIR"
    if "${OSSEC_DIR}/bin/wazuh-control" status &>/dev/null; then
        echo "    Status: running"
    else
        echo "    Status: stopped"
    fi
    read -p "    Reinstall? (y/N): " confirm
    if [ "$confirm" != "y" ]; then
        echo "Cancelled."
        exit 0
    fi
    echo "[*] Stopping existing agent..."
    "${OSSEC_DIR}/bin/wazuh-control" stop 2>/dev/null || true
    sleep 2
fi

# --- Step 2: Download PKG ---
echo "[1/5] Downloading Wazuh Agent ${WAZUH_VERSION} (${PKG_ARCH})..."
if [ -f "$PKG_PATH" ]; then
    echo "  -> Using cached PKG at $PKG_PATH"
else
    if curl -sSL -o "$PKG_PATH" "$PKG_URL"; then
        echo "  -> Downloaded to $PKG_PATH"
    else
        echo "[ERROR] Failed to download from $PKG_URL"
        exit 1
    fi
fi

# --- Step 3: Install ---
echo "[2/5] Installing Wazuh Agent..."
WAZUH_MANAGER="$MANAGER_IP" WAZUH_AGENT_NAME="$AGENT_NAME" installer -pkg "$PKG_PATH" -target / 2>/dev/null
echo "  -> Installed successfully"

# --- Step 4: Verify and fix config ---
echo "[3/5] Verifying configuration..."
OSSEC_CONF="${OSSEC_DIR}/etc/ossec.conf"

if [ -f "$OSSEC_CONF" ]; then
    # Ensure manager IP is set
    if grep -q "<address>${MANAGER_IP}</address>" "$OSSEC_CONF"; then
        echo "  -> Manager IP configured correctly"
    else
        sed -i.bak "s|<address>.*</address>|<address>${MANAGER_IP}</address>|g" "$OSSEC_CONF"
        echo "  -> Manager IP updated to ${MANAGER_IP}"
    fi
else
    echo "[ERROR] ossec.conf not found"
    exit 1
fi

# --- Step 5: Enable SCA policies ---
echo "[4/5] Enabling SCA policies..."
SCA_DIR="${OSSEC_DIR}/ruleset/sca"
ENABLED=0

if [ -d "$SCA_DIR" ]; then
    # Detect macOS version for matching policy
    MACOS_VERSION=$(sw_vers -productVersion 2>/dev/null | cut -d. -f1)
    echo "  -> macOS major version: ${MACOS_VERSION:-unknown}"

    # Enable matching CIS policy
    for policy_file in "$SCA_DIR"/cis_apple_macOS_*.yml.disabled; do
        [ -f "$policy_file" ] || continue
        enabled_name="${policy_file%.disabled}"
        cp "$policy_file" "$enabled_name"
        echo "  -> Enabled: $(basename "$enabled_name")"
        ENABLED=$((ENABLED + 1))
    done

    # Also enable generic unix audit
    if [ -f "$SCA_DIR/sca_unix_audit.yml.disabled" ]; then
        cp "$SCA_DIR/sca_unix_audit.yml.disabled" "$SCA_DIR/sca_unix_audit.yml"
        echo "  -> Enabled: sca_unix_audit.yml"
        ENABLED=$((ENABLED + 1))
    fi

    if [ "$ENABLED" -eq 0 ]; then
        echo "  -> SCA policies already enabled or none found"
    fi
else
    echo "  -> SCA directory not found, using defaults"
fi

# --- Step 6: Start agent ---
echo "[5/5] Starting Wazuh Agent..."
"${OSSEC_DIR}/bin/wazuh-control" start

sleep 3

if "${OSSEC_DIR}/bin/wazuh-control" status | grep -q "running"; then
    echo "  -> Agent running"
else
    echo "[WARN] Agent may not be running, check logs"
fi

# --- macOS specific: Grant Full Disk Access ---
echo ""
echo "============================================"
echo "  Installation Complete!"
echo "============================================"
echo ""
echo "  Agent Name:    $AGENT_NAME"
echo "  Manager:       $MANAGER_IP"
echo "  Install Dir:   $OSSEC_DIR"
echo "  Logs:          $OSSEC_DIR/logs/ossec.log"
echo ""
echo "  IMPORTANT - macOS Full Disk Access:"
echo "  For complete SCA scanning, grant Full Disk Access to:"
echo "    System Settings > Privacy & Security > Full Disk Access"
echo "    Add: /Library/Ossec/bin/wazuh-modulesd"
echo ""
echo "  The agent will appear in the Wazuh dashboard"
echo "  and SCA Bot at http://${MANAGER_IP}:3000 within"
echo "  a few minutes."
echo ""

# --- Verify connection ---
echo "Checking connection to manager..."
sleep 5
LOG_FILE="${OSSEC_DIR}/logs/ossec.log"
if [ -f "$LOG_FILE" ]; then
    if tail -20 "$LOG_FILE" | grep -q "Connected to the server"; then
        echo "  -> Connected to manager successfully!"
    elif tail -20 "$LOG_FILE" | grep -q "Trying to connect"; then
        echo "  -> Connecting... check logs in a few seconds"
    else
        echo "  -> Check logs at: $LOG_FILE"
    fi
fi
