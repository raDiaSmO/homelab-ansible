#!/usr/bin/env bash
# Creates the dedicated `ansible` account on the homelab VM and its automation SSH
# key, protected by a passphrase it asks for: run it from a terminal. Idempotent;
# safe to re-run.
#
#   sudo ./scripts/create-ansible-user.sh [managed-host ...]
#
# The hosts given are added to known_hosts, which the container mounts read-only.
# Name each exactly as the inventory does: ssh-keyscan files a key under the name
# it was given, so `desktop` does nothing for an inventory entry of `192.168.1.20`.
set -euo pipefail

# Must match the UID/GID build args in docker/ansible/compose.yaml, or the
# bind-mounted key is unreadable in the container.
ANSIBLE_USER=ansible
ANSIBLE_UID=1001
ANSIBLE_GID=1001
ANSIBLE_HOME=/home/${ANSIBLE_USER}
SSH_DIR=${ANSIBLE_HOME}/.ssh
KEY=${SSH_DIR}/id_ed25519

require_root() {
    if [[ ${EUID} -ne 0 ]]; then
        echo "error: must run as root (try: sudo $0)" >&2
        exit 1
    fi
}

# Checks the numeric IDs, not only the name: a wrong UID would surface much later,
# as an unreadable key inside the container.
create_account() {
    local existing_gid existing_uid

    existing_gid=$(getent group "${ANSIBLE_USER}" | cut -d: -f3 || true)
    if [[ -z ${existing_gid} ]]; then
        groupadd -g "${ANSIBLE_GID}" "${ANSIBLE_USER}"
    elif [[ ${existing_gid} -ne ${ANSIBLE_GID} ]]; then
        echo "error: group ${ANSIBLE_USER} has gid ${existing_gid}, expected ${ANSIBLE_GID}" >&2
        echo "       fix the group, or change ANSIBLE_GID here and the GID build" >&2
        echo "       arg in docker/ansible/compose.yaml together" >&2
        exit 1
    fi

    existing_uid=$(id -u "${ANSIBLE_USER}" 2>/dev/null || true)
    if [[ -z ${existing_uid} ]]; then
        useradd -m -u "${ANSIBLE_UID}" -g "${ANSIBLE_GID}" \
            -s /bin/bash "${ANSIBLE_USER}"
    elif [[ ${existing_uid} -ne ${ANSIBLE_UID} ]]; then
        echo "error: user ${ANSIBLE_USER} has uid ${existing_uid}, expected ${ANSIBLE_UID}" >&2
        echo "       fix the account, or change ANSIBLE_UID here and the UID build" >&2
        echo "       arg in docker/ansible/compose.yaml together" >&2
        exit 1
    fi

    # Root-equivalent on this host: the Docker socket can mount the filesystem.
    if getent group docker >/dev/null; then
        usermod -aG docker "${ANSIBLE_USER}"
    else
        echo "warning: no docker group; run scripts/install-docker.sh first" >&2
    fi
}

# True when the automation key opens without a passphrase.
key_unprotected() {
    runuser -u "${ANSIBLE_USER}" -- ssh-keygen -y -P '' -f "${KEY}" >/dev/null 2>&1
}

# A passphrase, so that a copy of the key file opens nothing. It costs no automation:
# every playbook run already prompts for the sudo password, and ssh-add asks for the
# passphrase once per session. A key made without one, as earlier versions of this
# script did, gets one here.
create_ssh_key() {
    install -d -m 0700 -o "${ANSIBLE_USER}" -g "${ANSIBLE_USER}" "${SSH_DIR}"

    if [[ -f ${KEY} ]] && ! key_unprotected; then
        return
    fi
    if [[ ! -t 0 ]]; then
        echo "error: run this from a terminal: ssh-keygen asks for the key's passphrase" >&2
        exit 1
    fi
    if [[ -f ${KEY} ]]; then
        # Rewritten in place, so the container's bind mount of this file sees it.
        echo "The automation key has no passphrase: set one now."
        runuser -u "${ANSIBLE_USER}" -- ssh-keygen -p -f "${KEY}"
    else
        runuser -u "${ANSIBLE_USER}" -- \
            ssh-keygen -t ed25519 -C "${ANSIBLE_USER}@$(hostname)" -f "${KEY}"
    fi
    if key_unprotected; then
        echo "error: the key still has no passphrase; re-run and enter one" >&2
        exit 1
    fi
}

# ssh-keyscan trusts whatever answers, so each new key's fingerprint is printed for a check on
# the host's own console.
scan_host_keys() {
    local known_hosts=${SSH_DIR}/known_hosts
    local host scanned added=0

    [[ -f ${known_hosts} ]] || : >"${known_hosts}"

    for host in "$@"; do
        if ssh-keygen -F "${host}" -f "${known_hosts}" >/dev/null 2>&1; then
            echo "known_hosts: ${host} already present"
            continue
        fi
        # An unreachable host must not abort the run under `set -e`.
        if ! scanned=$(ssh-keyscan -H "${host}" 2>/dev/null) || [[ -z ${scanned} ]]; then
            echo "warning: ${host} unreachable; add it to known_hosts later" >&2
            continue
        fi
        printf '%s\n' "${scanned}" >>"${known_hosts}"
        echo "known_hosts: added ${host}"
        ssh-keygen -lf - <<<"${scanned}" | awk '{print "  " $2 " " $NF}'
        added=$((added + 1))
    done
    if ((added)); then
        echo "Check each fingerprint above on that host's console, where this prints it:"
        echo "  ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub"
        echo "If one differs, remove the host and find out why:"
        echo "  ssh-keygen -R <host> -f ${known_hosts}"
    fi

    chown "${ANSIBLE_USER}:${ANSIBLE_USER}" "${known_hosts}"
    chmod 0644 "${known_hosts}"
}

print_next_steps() {
    # The address the VM connects from, for the key's from= below. From the default
    # route, not `hostname -I`, which also lists docker0's 172.17.0.1.
    local ip repo move
    ip=$(ip -4 route get 1.1.1.1 2>/dev/null \
        | awk '{for (i = 1; i < NF; i++) if ($i == "src") {print $(i + 1); exit}}' || true)
    ip=${ip:-<this-vm-ip>}

    # This checkout becomes the account's copy; on a re-run it is already in place.
    repo=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
    move=""
    if [[ ${repo} != "${ANSIBLE_HOME}/homelab-ansible" ]]; then
        move="
       sudo mv ${repo} ${ANSIBLE_HOME}/homelab-ansible
       sudo chown -R ${ANSIBLE_USER}:${ANSIBLE_USER} ${ANSIBLE_HOME}/homelab-ansible"
    fi

    cat <<EOF

Account ${ANSIBLE_USER} ready (uid ${ANSIBLE_UID}).

Automation public key -- add this whole line to the managed host's
authorized_keys. The prefix limits where it works: sshd on the managed host
refuses it from any source but this VM, and the three no-* options strip
forwarding that Ansible never uses. Widen the from= to a CIDR if the VM's
address is not reserved, or the first DHCP lease breaks it.

from="${ip}",no-agent-forwarding,no-port-forwarding,no-X11-forwarding $(cat "${KEY}.pub")

Remaining manual steps:
  1. Put this checkout in the account, then clone the private repo beside it:${move}
       sudo -u ${ANSIBLE_USER} -i
       git clone <homelab-base-configs>
  2. cd ${ANSIBLE_HOME}/homelab-ansible/docker/ansible && docker compose up -d --build

Optional, only to save typing: adding your desktop's public key to
${SSH_DIR}/authorized_keys gets you 'ssh ${ANSIBLE_USER}@$(hostname)' in one hop
rather than 'sudo -u ${ANSIBLE_USER} -i' each time. Nothing above needs it.
sudo needs a terminal, so copy the key across first and place it from here:
piping into 'ssh -t' fails with "no tty present", and 'ssh -tt' mangles the key
through the pty.

  # on your desktop
  scp ~/.ssh/id_ed25519.pub ${SUDO_USER:-<you>}@$(hostname):/tmp/pc.pub

  # back here
  sudo tee -a ${SSH_DIR}/authorized_keys < /tmp/pc.pub
  sudo chown ${ANSIBLE_USER}:${ANSIBLE_USER} ${SSH_DIR}/authorized_keys
  sudo chmod 0600 ${SSH_DIR}/authorized_keys
  rm /tmp/pc.pub
EOF
}

main() {
    require_root
    create_account
    create_ssh_key
    scan_host_keys "$@"
    print_next_steps
}

main "$@"
