#!/usr/bin/env bash
# Installs Docker CE on the homelab VM. Idempotent; safe to re-run.
#
#   sudo ./scripts/install-docker.sh
#
# If apt 404s on a brand new Ubuntu release, use the previous LTS codename:
#
#   sudo DOCKER_CODENAME=noble ./scripts/install-docker.sh
set -euo pipefail

KEYRING=/etc/apt/keyrings/docker.asc
SOURCES=/etc/apt/sources.list.d/docker.sources
# Pinned, like the playbooks' keys: a key that changes stops the install instead of being
# trusted. On a rotation, check the new key's fingerprint, then update this.
DOCKER_KEY_SHA256=1500c1f56fa9e26b9b8f42452a553675796ade0807cdce11975eb98170b3a570

require_root() {
    if [[ ${EUID} -ne 0 ]]; then
        echo "error: must run as root (try: sudo $0)" >&2
        exit 1
    fi
}

install_prerequisites() {
    apt-get update
    apt-get install -y --no-install-recommends ca-certificates curl
}

add_docker_repository() {
    local codename key
    codename=${DOCKER_CODENAME:-$(. /etc/os-release && echo "${UBUNTU_CODENAME:-${VERSION_CODENAME}}")}

    key=$(mktemp)
    trap "rm -f '${key}'" EXIT
    curl -fsSL https://download.docker.com/linux/ubuntu/gpg -o "${key}"
    if ! echo "${DOCKER_KEY_SHA256}  ${key}" | sha256sum --check --status; then
        echo "error: Docker's signing key changed: check it, then update DOCKER_KEY_SHA256" >&2
        exit 1
    fi
    install -m 0755 -d /etc/apt/keyrings
    install -m 0644 "${key}" "${KEYRING}"

    # deb822, like the playbooks; a leftover docker.list would declare the repository twice.
    rm -f /etc/apt/sources.list.d/docker.list
    cat >"${SOURCES}" <<EOF
Types: deb
URIs: https://download.docker.com/linux/ubuntu
Suites: ${codename}
Components: stable
Architectures: $(dpkg --print-architecture)
Signed-By: ${KEYRING}
EOF
}

install_docker() {
    apt-get update
    apt-get install -y \
        docker-ce \
        docker-ce-cli \
        containerd.io \
        docker-buildx-plugin \
        docker-compose-plugin
    systemctl enable --now docker
}

main() {
    require_root
    install_prerequisites
    add_docker_repository
    install_docker
    echo "Docker installed. Next: sudo ./scripts/create-ansible-user.sh"
}

main "$@"
