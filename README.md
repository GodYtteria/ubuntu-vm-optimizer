# Ubuntu Server Optimizer

Interactive, reusable cleanup script based on the steps tested on a small Ubuntu Server VM under Proxmox/KVM. It is intended for headless Ubuntu Server machines, including small 1-vCPU / 2-GB RAM VMs. It checks Ubuntu but does not claim every Ubuntu release or server role has been tested.

![Boot time 17.348 s to 5.847 s (66.3% faster) and 20% less RAM in use](docs/before-after.svg)

## One-line install (Ubuntu Server)

Run on the Ubuntu server:

```bash
curl -fsSL https://raw.githubusercontent.com/GodYtteria/ubuntu-vm-optimizer/HEAD/optimize-ubuntu-server.sh | sudo bash
```

To run only the DNS step, pass the flag after `-s --`:

```bash
curl -fsSL https://raw.githubusercontent.com/GodYtteria/ubuntu-vm-optimizer/HEAD/optimize-ubuntu-server.sh | sudo bash -s -- --dns-only
```

If you prefer a fixed, reviewed version instead of the newest one, pin the tag:

```bash
curl -fsSL https://raw.githubusercontent.com/GodYtteria/ubuntu-vm-optimizer/v0.0.7/optimize-ubuntu-server.sh | sudo bash
```

When the script is piped, questions are asked on your terminal (`/dev/tty`), never from the downloaded text. With no terminal (cron, cloud-init) every question gets the safe answer No and the script prints that it did so. Nothing runs until the last line of the script is reached, so a cut-off download does nothing.

Unattended runs use two flags (put them after `-s --`):
- `--yes` answers yes to the normal questions: start, `apt-get upgrade`, `apt autoremove`.
- `--yes-removals` also answers yes to the removals: the optional packages (modemmanager, packagekit, open-iscsi, multipath-tools), the snapd purge and the LVM extend. Without it, unattended runs skip them and print "[AUTO] skipped (use --yes-removals)". A purge that would also remove other packages (for example `ubuntu-server`) is never covered by `--yes-removals`: it needs a `y` typed on a terminal, and unattended runs keep that package.

Example: `curl -fsSL .../optimize-ubuntu-server.sh | sudo bash -s -- --yes`

To read it first, or to run a dry run:

```bash
curl -fsSLO https://raw.githubusercontent.com/GodYtteria/ubuntu-vm-optimizer/v0.0.7/optimize-ubuntu-server.sh
sudo bash optimize-ubuntu-server.sh --dry-run
```

The dry run only prints the plan. A normal run asks before each removal. `--expand-lvm` adds the optional LVM question; leave it off to skip it.

## What's new

**0.0.7 (LTS)**
- Each optional purge (and the snapd purge) is simulated first. Packages that remove nothing else are purged as before; a package whose purge would also remove other packages, such as `ubuntu-server` or `ubuntu-server-minimal`, is listed and kept unless you answer `y` on a terminal. `--yes-removals` no longer removes Ubuntu metapackages.

**0.0.6**
- One-line install: `curl … | sudo bash`; questions are asked on your terminal, never read from the download.
- DNS step: AdGuard first, Cloudflare next, Google as fallback, DNS over TLS when available; checked with a live lookup and rolled back on failure.
- `--dns-only` and `--no-dns`.
- `--yes` for the normal questions; `--yes-removals` is needed for package removals, the snapd purge and the LVM extend.
- A cut-off download runs nothing.
- apt runs non-interactively when piped and keeps your config files.

**0.0.2**
- Guided `apt-get upgrade` (phased updates respected), `--no-upgrade` and `--include-phased`.

**Do not use**
- 0.0.4: apt prompts abort when piped.
- 0.0.5: test overrides are honoured when piped.
- 0.0.6: `--yes-removals` can purge `ubuntu-server` and `ubuntu-server-minimal` together with packagekit, open-iscsi or multipath-tools.
- 0.0.3: superseded by 0.0.7.

## What it removes or changes

Nothing is removed without a prompt, except the settings below.

Changed without asking:
- Default boot target set to `multi-user.target` (desktop packages stay installed).
- `apport.service` and `motd-news.timer` disabled, if present.
- APT package cache cleared.
- DNS resolvers set through `/etc/systemd/resolved.conf.d/90-uvo-dns.conf`: AdGuard first, Cloudflare next, Google as fallback, with opportunistic DNS over TLS. Skipped when `systemd-resolved` is not running. The file is only rewritten when its content differs, and an existing file is saved as `90-uvo-dns.conf.bak` first. AdGuard DNS blocks ad and tracker domains on purpose; if you want no filtering, use the non-filtering AdGuard addresses `94.140.14.140` and `94.140.14.141` instead of `94.140.14.14` and `94.140.15.15` in the script (and in the global check). An older `dns.conf` with exactly the same content (from earlier manual runs) is removed only after the new file is written and verified. After the restart an uncached lookup of `example.com` must work and `resolvectl dns` must list `94.140.14.14` on its Global line (exact address, not a prefix); if it fails, the old file is restored (or the new one removed) and the script exits with an error; `--dns-only` cannot be combined with `--no-dns`. Per-link DNS (for example Tailscale's `100.100.100.100`), `/etc/resolv.conf` and netplan are not touched. Skip with `--no-dns`, or run only this step with `--dns-only`.

Asked before each action (answer `y` to run):
- `apt-get upgrade` after `apt-get update` and a simulated upgrade plan (phased updates stay phased; skip with `--no-upgrade`, include them with `--include-phased`).
- `apt autoremove --purge` of unused packages (the plan is shown first).
- Purge of optional packages if installed: `modemmanager`, `packagekit`, `open-iscsi`, `multipath-tools`. Each purge is simulated first; a package whose purge would also remove other packages (on a standard Ubuntu Server, packagekit, open-iscsi and multipath-tools take `ubuntu-server-minimal` with them) is listed and asked separately, and only a `y` typed on a terminal removes it.
- Removal of all Snap apps and `snapd` (skip with `--no-snap`).
- Root LVM expansion into existing free VG space (off unless `--expand-lvm` is given).

Never touched: SSH, Tailscale, UFW, core networking, cloud-init. Docker is not installed. CPU and RAM are not changed.

Flags: `--dry-run`, `--no-snap`, `--no-upgrade`, `--include-phased`, `--no-optional`, `--expand-lvm`, `--no-lvm`, `--no-dns`, `--dns-only`, `-y` (skips only the first prompt; removals still ask).

## Features

- Sets `multi-user.target` as default (does not uninstall desktop packages).
- Disables `apport.service` and `motd-news.timer` if present.
- Runs `apt update`, shows a simulated upgrade plan, and asks before `apt upgrade` (phased updates stay phased unless `--include-phased`).
- Cleans APT cache and simulates `apt autoremove --purge` before asking.
- Offers removal of `modemmanager`, `packagekit`, `open-iscsi`, and `multipath-tools`.
- Offers removal of Snap and all installed Snap applications.
- Can offer to extend the root LVM logical volume if the root is on LVM and the VG already has free space. It does not resize the virtual disk, partition, or physical volume.
- Sets DNS to AdGuard, then Cloudflare, with Google as fallback, and checks that lookups still work.
- Reports RAM, disk, failed units, enabled services, boot time, and top 20 slow units.
- Logs to `/var/log/ubuntu-server-optimizer.log`.

## Options

```text
--dry-run       Print plans without making changes
-y, --yes       Answer yes to the normal questions (start, upgrade, autoremove)
--yes-removals  Also answer yes to removals: optional packages (modemmanager, packagekit, open-iscsi, multipath-tools), snapd purge, LVM extend; a purge that also removes other packages still needs a terminal answer
--no-snap       Do not offer Snap removal
--no-upgrade    Do not offer package upgrades
--include-phased Include phased updates (explicit opt-in)
--no-optional   Do not offer optional package removal
--expand-lvm    Offer root LVM expansion if free VG space exists
--no-lvm        Do not offer LVM expansion
--no-dns        Do not set DNS resolvers
--dns-only      Run only the DNS step
-h, --help      Show help
```

## Tests

`bash test-dns.sh` runs the DNS step against a temporary directory with a fake restart command. It checks the first write, no write on a second run, the backup, and the rollback after a failed lookup.

## Safety

- Create a Proxmox snapshot or backup before production changes.
- Do not remove `modemmanager` if using cellular modem hardware.
- Do not remove `open-iscsi` if using iSCSI storage.
- Do not remove `multipath-tools` if using multipath storage.
- Do not remove Snap if required applications/services use Snap.
- Review every APT removal list. `apt autoremove` may remove Ubuntu metapackages (such as `ubuntu-server`) if dependencies are no longer considered required. Optional purges that would remove other packages are asked separately and are never answered by `--yes-removals`.
- Cloud-init units are deliberately left alone. They can be important on cloud images and VM templates even if cloud-init currently reports disabled.
- SSH, Tailscale, UFW, core networking are never disabled. The DNS step leaves Tailscale DNS alone.
- This does not install Docker, tune application/database configuration, change VM CPU/RAM allocation, resize the virtual disk/partition, or guarantee a specific performance gain.
- The script is interactive by design; it is not intended for blind unattended deployment.

## License

MIT. Copyright (c) GodYtteria. See [LICENSE](LICENSE).
