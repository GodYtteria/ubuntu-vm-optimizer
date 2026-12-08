# Ubuntu Server Optimizer

[![test](https://github.com/GodYtteria/ubuntu-vm-optimizer/actions/workflows/test.yml/badge.svg)](https://github.com/GodYtteria/ubuntu-vm-optimizer/actions/workflows/test.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)

One script that makes a fresh Ubuntu Server leaner and faster: it removes what a headless server does not need, tunes the kernel, caps the logs and adds small-VM helpers. It asks before every removal, shows what it is about to do, and can undo its settings with `--revert`.

Made for headless Ubuntu Server on a VM (Proxmox, KVM, VMware and others) or a physical machine. Tested on Ubuntu 26.04 LTS.

![Fresh Ubuntu 26.04 VM, median of 3 boots: boot time 6.98 s to 6.55 s, RAM in use 355 MB to 342 MB, disk used 2,750 MB to 2,407 MB, running services 20 to 16](docs/before-after.svg)

## Quick start

Look first. A dry run changes nothing:

```bash
curl -fsSLO https://raw.githubusercontent.com/GodYtteria/ubuntu-vm-optimizer/main/optimize-ubuntu-server.sh
sudo bash optimize-ubuntu-server.sh --dry-run
```

Then run it. It asks on your terminal before each removal:

```bash
sudo bash optimize-ubuntu-server.sh
```

Or in one line:

```bash
curl -fsSL https://raw.githubusercontent.com/GodYtteria/ubuntu-vm-optimizer/main/optimize-ubuntu-server.sh | sudo bash
```

To pin a reviewed release instead of `main`, replace `main` with a tag from [Releases](https://github.com/GodYtteria/ubuntu-vm-optimizer/releases), for example `v0.0.8`.

Back up or snapshot the machine before you change a production server.

## What it does

| Step | What happens | Asks first |
|---|---|---|
| 1. Boot target | Sets `multi-user.target` (no desktop session; desktop packages stay installed) | No |
| 2. Crash and news | Disables `apport.service` and `motd-news.timer` if present | No |
| 3. Packages | `apt-get update`, shows the upgrade plan, `apt-get upgrade` (phased updates stay phased), clears the APT cache, shows and runs `apt autoremove --purge` | Yes |
| 4. Unused services | Purges `modemmanager`, `packagekit`, `open-iscsi`, `multipath-tools` when installed. Each purge is simulated first; a package whose purge would also remove other packages (such as `ubuntu-server`) is kept unless you type `y` on a terminal | Yes |
| 5. Snap | Removes all Snap apps and `snapd` (only if that removes nothing else) | Yes |
| 6. Disk | Grows the root LVM volume into free space already in its volume group (`--expand-lvm` only) | Yes |
| 7. Tuning | Kernel memory and network settings, 500 MB journal cap, weekly TRIM, faster boot network wait, guest agent on KVM/QEMU, zram on machines with 4 GB RAM or less (details below) | Only for package installs and the boot wait |
| 8. CPU power | Physical machines only, with `--power` or `--power-save` | Yes |
| 9. DNS | AdGuard, then Cloudflare, Google as fallback | Only runs with `--dns` |
| 10. Report | RAM, disk, failed units, enabled services, boot time, slowest units | No |

Everything is written to `/var/log/ubuntu-server-optimizer.log`.

### Tuning details (step 7)

| Setting | File | Effect |
|---|---|---|
| `vm.swappiness = 10`, `vm.dirty_background_ratio = 5`, `vm.dirty_ratio = 10` | `/etc/sysctl.d/90-uvo-tuning.conf` | Keeps working memory in RAM and writes to disk in smaller, steadier batches |
| `net.core.default_qdisc = fq`, `net.ipv4.tcp_congestion_control = bbr` | same file, only when the kernel has BBR | Faster, steadier TCP on lossy or long links |
| `net.core.somaxconn = 4096`, `tcp_mtu_probing = 1`, `tcp_fastopen = 3` | same file | Larger connection backlog, fewer MTU stalls, quicker repeat connections |
| `SystemMaxUse=500M`, `MaxRetentionSec=1month` | `/etc/systemd/journald.conf.d/90-uvo-size.conf` | Logs can no longer fill the disk |
| `fstrim.timer` | enabled if it is not | Freed blocks go back to the SSD or thin-provisioned VM disk every week |
| `systemd-networkd-wait-online --any` | `/etc/systemd/system/systemd-networkd-wait-online.service.d/90-uvo-any.conf` | Boot continues once one network link is up instead of waiting for all of them |
| `qemu-guest-agent` | package, KVM/QEMU guests only | Clean shutdowns, consistent backups and IP reporting to the hypervisor |
| zram, half of RAM up to 4 GB, zstd | `systemd-zram-generator` + `/etc/systemd/zram-generator.conf.d/90-uvo-zram.conf`, 4 GB RAM or less only | Compressed swap in RAM, far less swapping to disk |

The kernel settings are checked when applied; if applying fails, the previous file is restored. Files are only rewritten when their content changes, so running the script again is safe.

### CPU power (step 8, physical machines)

| Flag | Energy preference | Use it for |
|---|---|---|
| `--power` | `balance_performance` | Lower idle power with almost full speed |
| `--power-save` | `balance_power` | Lowest idle power, for home labs and quiet machines |

It needs the `amd-pstate` or `intel_pstate` driver in active mode, sets the `powersave` governor (which follows the energy preference), and keeps the setting across reboots with `uvo-power.service`. Virtual machines skip it: CPU power belongs to the host.

### DNS (step 9, opt-in)

`--dns` writes `/etc/systemd/resolved.conf.d/90-uvo-dns.conf`: AdGuard DNS (blocks ad and tracker domains), Cloudflare, and Google as fallback, with opportunistic DNS over TLS. After the change an uncached lookup must work, or the old file is restored. Per-link DNS (for example Tailscale or a VPN), `/etc/resolv.conf` and netplan are not touched. `--dns-only` runs only this step.

## Undo

```bash
sudo bash optimize-ubuntu-server.sh --revert
```

`--revert` removes every settings file the optimizer wrote (all named `90-uvo-*`, plus `uvo-power.service`) and reloads the affected services. Kernel values go back to the defaults at the next reboot. Packages it installed (`qemu-guest-agent`, `systemd-zram-generator`) and packages it removed are left as they are; reinstall removed ones with `sudo apt install <package>`.

## Options

```text
--dry-run         Print the plan without changing anything
-y, --yes         Answer yes to the normal questions (start, upgrade, autoremove, tuning installs)
--yes-removals    Also answer yes to the removals: optional packages, snapd, LVM extend.
                  A purge that would remove other packages still needs a y on a terminal.
--no-upgrade      Do not offer package upgrades
--include-phased  Include phased updates in the upgrade
--no-optional     Do not offer the optional package removals
--no-snap         Do not offer Snap removal
--expand-lvm      Offer to grow the root LVM volume into free volume group space
--no-tuning       Skip step 7
--power           Physical machines: CPU energy preference balance_performance
--power-save      Physical machines: CPU energy preference balance_power
--dns             Set DNS resolvers (off by default)
--dns-only        Run only the DNS step
--revert          Remove the settings files this optimizer wrote, then exit
-h, --help        Show help
```

Unattended runs (cloud-init, provisioning scripts): `curl -fsSL .../optimize-ubuntu-server.sh | sudo bash -s -- --yes --yes-removals`. Without a terminal every other question is answered No, and the script prints each one it skipped. Questions are always read from your terminal, never from the downloaded text, and a cut-off download runs nothing.

## Safety

- Nothing is removed without a question, and a removal that would take other packages with it always needs a `y` typed on a terminal.
- SSH, firewalls (UFW), Tailscale and other VPNs, core networking and cloud-init are never changed.
- No Docker, no application or database tuning, no VM CPU/RAM or disk size changes.
- Keep `modemmanager` with a cellular modem, `open-iscsi` with iSCSI storage, `multipath-tools` with multipath storage, and Snap if your services use Snap apps. Use `--no-optional` or `--no-snap` in those cases.

## Benchmark

Measured on a fresh Ubuntu 26.04 cloud image VM (2 vCPU, 2 GB RAM, KVM), before and after `--yes --yes-removals`, median of 3 reboots each, RAM read 60 seconds after boot:

| Metric | Before | After | Change |
|---|---|---|---|
| Boot time | 6.98 s | 6.55 s | −6.2% |
| RAM in use | 355 MB | 342 MB | −3.7% |
| Disk used | 2,750 MB | 2,407 MB | −12.5% |
| Running services | 20 | 16 | −4 |

A cloud image is already lean. A full installer (ISO) install ships more services and Snap, so it gains more: an earlier measurement on a small ISO-installed VM went from 17.3 s to 5.8 s boot time with 20% less RAM in use. Your numbers depend on the release, the hypervisor and what is installed; run `systemd-analyze` and `free -m` before and after to see yours.

## Tests

Every push and pull request runs ShellCheck and three test suites on GitHub Actions:

| Suite | Covers |
|---|---|
| `test-install.sh` | Piped install, prompts from the terminal, unattended defaults, apt flags, removal consent, the metapackage guard |
| `test-dns.sh` | DNS file write, backup, rollback after a failed lookup |
| `test-tuning.sh` | Kernel settings and rollback, journal cap, zram, guest agent, boot wait, CPU power, `--revert`, DNS and power off by default |

Run them locally with `bash test-install.sh && bash test-dns.sh && bash test-tuning.sh`.

## What's new

**0.0.8**
- New tuning step: kernel memory and network settings (BBR when available), 500 MB journal cap, weekly TRIM, faster boot network wait, guest agent on KVM/QEMU, zram on small machines.
- `--power` and `--power-save` for physical machines.
- `--revert` removes the settings files the optimizer wrote.
- DNS is now opt-in with `--dns`; nothing changes your resolvers unless you ask.

**0.0.7**
- Each optional purge and the snapd purge is simulated first; a purge that would also remove other packages, such as `ubuntu-server`, needs a `y` on a terminal and is never covered by `--yes-removals`.

## Contributing

Bug reports and pull requests are welcome. See [CONTRIBUTING.md](CONTRIBUTING.md). Report security problems privately under the Security tab.

## License

[MIT](LICENSE). Use it, change it and share it.
