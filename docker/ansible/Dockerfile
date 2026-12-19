# Ansible control node. Nothing is copied in: playbooks and ansible.cfg are bind-mounted.
FROM ubuntu:26.04

# Must match the `ansible` user on the VM, whose SSH key is bind-mounted in.
ARG UID=1001
ARG GID=1001

# Pins the minor series and allows patches. The series must support the image's Python (3.14
# on 26.04 needs 2.20 or newer), and pip does not check that: verify it when bumping FROM.
ARG ANSIBLE_CORE_VERSION="~=2.21.0"

ENV DEBIAN_FRONTEND=noninteractive \
    PATH=/opt/ansible/bin:$PATH \
    ANSIBLE_CONFIG=/home/ansible/ansible/ansible.cfg

# ansible-core from pip: the distro `ansible` package is frozen at release and pulls in every
# collection, while the playbooks use only ansible.builtin.
RUN apt-get update \
    && apt-get install -y --no-install-recommends \
        ca-certificates \
        openssh-client \
        python3 \
        python3-venv \
    && rm -rf /var/lib/apt/lists/* \
    && python3 -m venv /opt/ansible \
    && /opt/ansible/bin/pip install --no-cache-dir "ansible-core${ANSIBLE_CORE_VERSION}" \
    && groupadd -g "${GID}" ansible \
    && useradd -m -u "${UID}" -g "${GID}" -s /bin/bash ansible

USER ansible

# ~/.ssh made here, owned by ansible. Otherwise Docker creates it as root to hold the two files
# compose mounts into it, and ssh-agent (OpenSSH 10.1+) cannot create its sockets in ~/.ssh/agent.
RUN mkdir -m 0700 /home/ansible/.ssh

WORKDIR /home/ansible/ansible

CMD ["sleep", "infinity"]
