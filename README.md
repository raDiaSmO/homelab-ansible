# homelab-ansible

Ansible control node, running as a container on the `homelab` VM and used to push
configuration to other machines on the network.

No secrets live in this repository. Inventory and the config files pushed by `copy`
tasks are kept in a separate private repo, `homelab-base-configs`, cloned alongside
this one. SSH keys live on the VM and are bind-mounted read-only into the container.
The beats configs carry Elasticsearch credentials, and a private repo is not a vault:
they are encrypted with ansible-vault, and `install-beats.yml` refuses one in plaintext.

```
homelab-ansible/
├── ansible/
│   ├── ansible.cfg              # inventory path + always prompt for sudo
│   └── playbooks/
│       ├── ubuntu-baseline.yml  # desktop baseline (Ubuntu 24.04)
│       └── install-beats.yml    # elastic beats agents
├── docker/ansible/              # Dockerfile + compose.yaml for the control node
└── scripts/                     # one-time VM setup, plus beats dashboard loading
```

Both repos sit side by side under `/home/ansible` on the VM. `compose.yaml` finds
the private one by relative path and by name, so they must stay siblings: Docker
does not fail on a missing bind source, it creates an empty directory, so the
container starts normally and playbooks only fail later on an inventory that isn't
there.

## VM setup

One time, on a fresh Ubuntu Server VM. Both scripts are idempotent.

```bash
git clone <homelab-ansible> /tmp/homelab-ansible
sudo /tmp/homelab-ansible/scripts/install-docker.sh
sudo /tmp/homelab-ansible/scripts/create-ansible-user.sh <managed-host> ...
```

`create-ansible-user.sh` creates the `ansible` account (uid 1001, in the `docker`
group), generates its ed25519 automation key with a passphrase it asks for, and
records the host keys of the hosts passed to it. Re-run on a VM whose key has no
passphrase, it asks for one. Pass each host exactly as the inventory addresses it —
`ssh-keyscan` files a key under the name it was given, and the container cannot
fix a mismatch later because `known_hosts` is mounted read-only.

Then follow the steps the script prints, which carry the exact commands: authorise
the automation key on each managed host, add your own public key to the `ansible`
account, move this clone into it and clone the private repo beside it, then build.
Keep the `from="<vm-ip>"` prefix on the automation key: a stolen copy then needs
both its passphrase and this VM.

```bash
cd /home/ansible/homelab-ansible/docker/ansible
docker compose up -d --build
```

## Running a playbook

```bash
ssh ansible@homelab
docker exec -it ansible ssh-agent bash
ssh-add                    # the key's passphrase, once per session
ansible-playbook playbooks/ubuntu-baseline.yml
ansible-playbook playbooks/install-beats.yml --ask-vault-pass
```

`ansible.cfg` supplies the inventory path and always prompts for the sudo password,
so neither `-i` nor `-K` is needed; SSH authentication uses the mounted key, which
`ssh-add` unlocks. The agent lives only as long as that shell: leaving it unloads
the key. `--ask-vault-pass` decrypts the beats configs; nothing stores that password.
Playbooks and inventory are mounted live, so only a Dockerfile change needs a
rebuild (`docker compose up -d --build`).

## Notes

A host added after setup needs its key recorded on the VM, since the container's
`known_hosts` is read-only. `ssh-keyscan` trusts whatever answers, so compare the
fingerprint it prints with `ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub` run
on the host's own console:

```bash
ssh-keyscan -H <host> | tee -a /home/ansible/.ssh/known_hosts | ssh-keygen -lf -
```

The beats configs are encrypted once, from the VM, with the image's ansible-vault
(the container mounts them read-only). Then rotate the Elasticsearch credentials:
the plaintext copies stay in the private repo's history. `ansible-vault edit` changes
one later, the same way.

```bash
cd ~/homelab-base-configs/ansible
docker run --rm -it --network none --cap-drop ALL -v "$PWD:/w" -w /w homelab-ansible:local \
  ansible-vault encrypt filebeat.yml metricbeat.yml packetbeat.yml auditbeat.yml
```

Two overrides for `ubuntu-baseline.yml` — skip the GNOME tasks on a host without a
graphical session, or pin the VirtualBox repo when Oracle has not published one for
the host's release yet:

```bash
ansible-playbook playbooks/ubuntu-baseline.yml --skip-tags desktop
ansible-playbook playbooks/ubuntu-baseline.yml -e virtualbox_codename=noble
```

VirtualBox refuses to upgrade while it runs, and it always runs on the host of the `homelab`
VM, so `ubuntu-baseline.yml` holds it there instead of failing. Upgrade it by hand on that host,
with every VM off. For the next series, install it the same way (`sudo apt install
virtualbox-7.3`) before bumping `virtualbox_package`.

```bash
sudo apt-mark unhold virtualbox-7.2 && sudo apt upgrade
```

`beats_version` in `install-beats.yml` must match your Elastic stack.

APT signing keys are pinned by checksum, like the AppImages. When a vendor rotates its key,
the download fails: check the new key's fingerprint, then update its URL and checksum (or
`DOCKER_KEY_SHA256` in `install-docker.sh`).

Each of these is explained where it is defined; the playbooks carry the reasoning.

## License

MIT — see [LICENSE](LICENSE). These playbooks change system state: they purge
packages, disable services, and rewrite config. Read one before pointing it at a
machine you care about.
