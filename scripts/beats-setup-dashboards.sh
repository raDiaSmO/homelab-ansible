#!/usr/bin/env bash
# Loads the stock Kibana dashboards of each installed beat. Run once per stack version, after
# install-beats.yml, on a host that can reach Kibana.
#
#   sudo ./scripts/beats-setup-dashboards.sh
#
# Each beat takes Kibana's address and credentials from its own /etc/<beat>/<beat>.yml, which
# only root can read.
set -euo pipefail

if [[ ${EUID} -ne 0 ]]; then
    echo "error: must run as root (try: sudo $0)" >&2
    exit 1
fi

# Only those installed: a host may run three of the four.
candidates=(filebeat metricbeat packetbeat auditbeat)

beats=()
for beat in "${candidates[@]}"; do
    if command -v "${beat}" >/dev/null 2>&1; then
        beats+=("${beat}")
    fi
done

if [[ ${#beats[@]} -eq 0 ]]; then
    echo "error: none of ${candidates[*]} are installed; run install-beats.yml first" >&2
    exit 1
fi

for beat in "${beats[@]}"; do
    # Stop at the first failure: Kibana unreachable or refusing the credentials fails them all.
    if ! "${beat}" setup --dashboards; then
        echo "error: ${beat} setup --dashboards failed" >&2
        exit 1
    fi
done

echo "Dashboards loaded for: ${beats[*]}"
