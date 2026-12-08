# Roadmap

## Done

- [x] DNS step: AdGuard, Cloudflare, Google fallback via a systemd-resolved drop-in, with `--no-dns` and `--dns-only`. Evidence: `bash test-dns.sh` rc=0, 10 checks pass (write, no rewrite, backup, rollback, skip when inactive); with the idempotence check removed 2 checks fail.
- [x] One-line install: `curl ... | sudo bash` and `| sudo bash -s -- --dns-only`; prompts read `/dev/tty`, safe default and `--yes` without one; body wrapped in `main` so a truncated download runs nothing. Evidence: `bash test-install.sh` rc=0, 16 checks pass; against the v0.0.3 script 10 checks fail (truncation at 60% and 90% printed usage, prompts read stdin).
- [x] Safe piped apt and separate removal consent: mutating apt-get runs with `-y`, `DEBIAN_FRONTEND=noninteractive` and `--force-confold`; removals need `--yes-removals`. Evidence: `bash test-install.sh` rc=0, 25 checks pass; with `-y` stripped from the script 4 checks fail (fake apt aborts on closed stdin).
- [x] Piped override guard: test overrides and `UVO_LIB` are honoured only when the script is sourced; the last line is one `if` statement so any cut runs nothing; os-release values strip one matching quote pair. Evidence: `bash test-install.sh` rc=0, 31 checks pass; against the v0.0.5 script the piped-override check and the last-line cut check fail.
- [x] Metapackage guard: each optional purge and the snapd purge is simulated with `apt-get -s purge`; packages that remove nothing else are purged as before, and a purge that would remove other packages (such as `ubuntu-server-minimal`) is listed and needs a terminal `y`, never `--yes-removals`. Evidence: `bash test-install.sh` rc=0, 34 checks pass; against the v0.0.6 script the 3 metapackage checks fail (packagekit purged unattended with `--yes-removals`).
- [x] Tuning step, CPU power, revert, opt-in DNS: kernel memory and network settings with rollback on a failed apply, 500 MB journal cap, weekly TRIM, boot wait `--any`, guest agent on KVM/QEMU, zram on 4 GB RAM or less; `--power` and `--power-save` on physical machines only; `--revert` removes only `90-uvo-*` files and `uvo-power.service`; DNS runs only with `--dns`. Evidence: `bash test-tuning.sh` rc=0, 27 checks pass (none exist before 0.0.8; the 3 checks for a failed apply, dry-run wording and DNS-only resolver restart fail on the first 0.0.8 draft); `bash test-install.sh` 34 and `bash test-dns.sh` pass; an unattended run on a fresh Ubuntu 26.04 cloud VM finished rc=0, kept `ubuntu-server`, and left BBR, swappiness 10 and a 981 MB zram swap active with no failed units.

## Next

- [ ] Measure more Ubuntu releases (24.04 LTS) and hypervisors (VMware, Hyper-V) and publish the numbers.
- [ ] Optional `tuned` profile for physical machines that already run it.
