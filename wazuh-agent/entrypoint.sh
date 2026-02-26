#!/bin/bash

# Configure manager address
if [ -n "$WAZUH_MANAGER" ]; then
    sed -i "s|<address>.*</address>|<address>${WAZUH_MANAGER}</address>|" /var/ossec/etc/ossec.conf
fi

# Configure agent name
if [ -n "$WAZUH_AGENT_NAME" ]; then
    sed -i "s|<server-hostname>.*</server-hostname>|<server-hostname>${WAZUH_AGENT_NAME}</server-hostname>|" /var/ossec/etc/ossec.conf 2>/dev/null
    # Also set the agent name directly
    echo "${WAZUH_AGENT_NAME}" > /var/ossec/etc/agent-name
fi

# Enable SCA with all available policies for this OS
echo "Configuring SCA policies..."

# Enable sca_unix_audit policy (works on any Linux)
if [ -f /var/ossec/ruleset/sca/sca_unix_audit.yml.disabled ]; then
    cp /var/ossec/ruleset/sca/sca_unix_audit.yml.disabled /var/ossec/ruleset/sca/sca_unix_audit.yml
    echo "Enabled: sca_unix_audit.yml"
fi

# Enable Debian 12 policy (matches bookworm-slim base)
if [ -f /var/ossec/ruleset/sca/cis_debian12.yml.disabled ]; then
    cp /var/ossec/ruleset/sca/cis_debian12.yml.disabled /var/ossec/ruleset/sca/cis_debian12.yml
    echo "Enabled: cis_debian12.yml"
fi

# If host filesystem is mounted, scan it too
if [ -d /host/etc ]; then
    echo "Host filesystem detected at /host"
fi

echo "Starting Wazuh agent..."
echo "Manager: ${WAZUH_MANAGER:-localhost}"
echo "Agent name: ${WAZUH_AGENT_NAME:-default}"

# Start wazuh agent in foreground
/var/ossec/bin/wazuh-control start

# Keep container running and show logs
tail -f /var/ossec/logs/ossec.log
