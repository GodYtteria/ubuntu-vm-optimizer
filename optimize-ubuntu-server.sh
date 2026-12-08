#!/usr/bin/env bash
set -Eeuo pipefail
IFS=$'\n\t'
VERSION="0.0.8"
DRY_RUN=false
ASSUME_YES=false
ASSUME_REMOVALS=false
OS_RELEASE_FILE="/etc/os-release"
TTY_PATH="/dev/tty"
APT_Y=(env DEBIAN_FRONTEND=noninteractive apt-get -y -o Dpkg::Options::=--force-confold)
PROMPT_SRC=none
DO_LVM=false
DO_OPTIONAL=true
DO_SNAP=true
DO_UPGRADE=true
DO_DNS=false
DNS_OFF=false
DNS_ONLY=false
DO_TUNING=true
DO_POWER=false
POWER_PROFILE="balance_performance"
DO_REVERT=false
INCLUDE_PHASED=false
LOG_FILE="/var/log/ubuntu-server-optimizer.log"
RESOLVED_DIR="/etc/systemd/resolved.conf.d"
RESOLVED_RESTART_CMD="systemctl restart systemd-resolved"
RESOLVED_ACTIVE_CMD="systemctl is-active --quiet systemd-resolved"
DNS_VERIFY_CMD="dns_default_verify"
DNS_GLOBAL_CMD="dns_default_global"
SYSCTL_DIR="/etc/sysctl.d"
JOURNALD_DIR="/etc/systemd/journald.conf.d"
SYSTEMD_UNIT_DIR="/etc/systemd/system"
ZRAM_DIR="/etc/systemd/zram-generator.conf.d"
MEMINFO_FILE="/proc/meminfo"
CPU_SYSFS_DIR="/sys/devices/system/cpu"
CONGESTION_FILE="/proc/sys/net/ipv4/tcp_available_congestion_control"
WAIT_ONLINE_BIN="/usr/lib/systemd/systemd-networkd-wait-online"
BBR_PROBE_CMD="modprobe -n -q tcp_bbr"
SYSCTL_APPLY_CMD="sysctl -p"
SYSCTL_RELOAD_CMD="sysctl --system"
JOURNALD_RESTART_CMD="systemctl restart systemd-journald"
DAEMON_RELOAD_CMD="systemctl daemon-reload"
VIRT_CMD="systemd-detect-virt"
ZRAM_MAX_MEMORY_KB=4194304
SOURCED=false
if [[ -n "${BASH_SOURCE[0]:-}" && "${BASH_SOURCE[0]}" != "$0" ]]; then SOURCED=true; fi
if $SOURCED && [[ "${UVO_TEST:-0}" == 1 ]]; then
  OS_RELEASE_FILE="${UVO_OS_RELEASE_FILE:-$OS_RELEASE_FILE}"
  TTY_PATH="${UVO_TTY_PATH:-$TTY_PATH}"
  RESOLVED_DIR="${UVO_RESOLVED_DIR:-$RESOLVED_DIR}"
  RESOLVED_RESTART_CMD="${UVO_RESOLVED_RESTART_CMD:-$RESOLVED_RESTART_CMD}"
  RESOLVED_ACTIVE_CMD="${UVO_RESOLVED_ACTIVE_CMD:-$RESOLVED_ACTIVE_CMD}"
  DNS_VERIFY_CMD="${UVO_DNS_VERIFY_CMD:-$DNS_VERIFY_CMD}"
  DNS_GLOBAL_CMD="${UVO_DNS_GLOBAL_CMD:-$DNS_GLOBAL_CMD}"
  SYSCTL_DIR="${UVO_SYSCTL_DIR:-$SYSCTL_DIR}"
  JOURNALD_DIR="${UVO_JOURNALD_DIR:-$JOURNALD_DIR}"
  SYSTEMD_UNIT_DIR="${UVO_SYSTEMD_UNIT_DIR:-$SYSTEMD_UNIT_DIR}"
  ZRAM_DIR="${UVO_ZRAM_DIR:-$ZRAM_DIR}"
  MEMINFO_FILE="${UVO_MEMINFO_FILE:-$MEMINFO_FILE}"
  CPU_SYSFS_DIR="${UVO_CPU_SYSFS_DIR:-$CPU_SYSFS_DIR}"
  CONGESTION_FILE="${UVO_CONGESTION_FILE:-$CONGESTION_FILE}"
  WAIT_ONLINE_BIN="${UVO_WAIT_ONLINE_BIN:-$WAIT_ONLINE_BIN}"
  BBR_PROBE_CMD="${UVO_BBR_PROBE_CMD:-$BBR_PROBE_CMD}"
  SYSCTL_APPLY_CMD="${UVO_SYSCTL_APPLY_CMD:-$SYSCTL_APPLY_CMD}"
  SYSCTL_RELOAD_CMD="${UVO_SYSCTL_RELOAD_CMD:-$SYSCTL_RELOAD_CMD}"
  JOURNALD_RESTART_CMD="${UVO_JOURNALD_RESTART_CMD:-$JOURNALD_RESTART_CMD}"
  DAEMON_RELOAD_CMD="${UVO_DAEMON_RELOAD_CMD:-$DAEMON_RELOAD_CMD}"
  VIRT_CMD="${UVO_VIRT_CMD:-$VIRT_CMD}"
fi
DNS_CONF='[Resolve]
DNS=94.140.14.14#dns.adguard-dns.com 94.140.15.15#dns.adguard-dns.com 1.1.1.1#cloudflare-dns.com 1.0.0.1#cloudflare-dns.com
FallbackDNS=8.8.8.8#dns.google 8.8.4.4#dns.google
DNSOverTLS=opportunistic
'
TUNING_SYSCTL_BASE='vm.swappiness = 10
vm.dirty_background_ratio = 5
vm.dirty_ratio = 10
net.core.somaxconn = 4096
net.ipv4.tcp_mtu_probing = 1
net.ipv4.tcp_fastopen = 3
'
TUNING_SYSCTL_BBR='net.core.default_qdisc = fq
net.ipv4.tcp_congestion_control = bbr
'
JOURNALD_CONF='[Journal]
SystemMaxUse=500M
MaxRetentionSec=1month
'
ZRAM_CONF='[zram0]
zram-size = min(ram / 2, 4096)
compression-algorithm = zstd
'

usage() {
cat <<'EOF'
Ubuntu Server Optimizer
Usage: sudo ./optimize-ubuntu-server.sh [options]
  --dry-run       Print planned commands/package plan without changing system
  -y, --yes       Answer yes to the normal prompts (start, upgrade, autoremove, tuning installs)
  --yes-removals  Also answer yes to removals: optional packages (modemmanager,
                  packagekit, open-iscsi, multipath-tools), snapd purge, LVM extend.
                  A purge that would also remove other packages (such as
                  ubuntu-server) is always asked on a terminal and never auto-approved.
  --no-snap       Do not offer Snap removal
  --no-upgrade    Do not offer package upgrades
  --include-phased Include phased updates in apt upgrade (explicit opt-in)
  --no-optional   Do not offer optional package removal
  --expand-lvm    Offer root LVM expansion if the VG already has free space
  --no-lvm        Do not offer LVM expansion
  --no-tuning     Do not apply kernel, journal, TRIM, boot wait, guest agent or zram tuning
  --power         Physical machines: CPU energy preference balance_performance
  --power-save    Physical machines: CPU energy preference balance_power (lowest idle power)
  --dns           Set DNS resolvers: AdGuard, Cloudflare, Google fallback (off by default)
  --no-dns        Do not set DNS resolvers (default)
  --dns-only      Run only the DNS step
  --revert        Remove the settings files this optimizer added, then exit
  -h, --help      Show help

When piped (curl ... | sudo bash -s -- [options]) prompts are read from /dev/tty;
without a terminal the default answer is No and is printed. Use --yes to accept the normal prompts and
--yes-removals for the removals (otherwise they are skipped when unattended).

Default interactive run:
- Check Ubuntu/systemd and show current status
- Set multi-user.target, disable Apport and motd-news.timer if present
- Clean APT cache; simulate autoremove and ask before applying
- Offer removal of Snap/all Snap apps and optional packages
- Kernel memory/network settings, 500 MB journal cap, weekly TRIM; asks before the boot
  network wait change, the KVM guest agent and zram on machines with 4 GB RAM or less
- Optional: CPU energy preference (--power, --power-save) and DNS resolvers (--dns)
- Report memory, disk, failed services, enabled services, boot time and slow units
LVM expansion is OFF by default. It only uses existing free VG space; it does not
resize the virtual disk, partition or physical volume. Does not install Docker.
EOF
}
log(){ printf '\n[INFO] %s\n' "$*" | tee -a "$LOG_FILE"; }
warn(){ printf '\n[WARN] %s\n' "$*" | tee -a "$LOG_FILE" >&2; }
die(){ warn "$*"; exit 1; }
run(){
  if $DRY_RUN; then printf '[DRY-RUN]'; printf ' %q' "$@"; printf '\n'; else "$@" 2>&1 | tee -a "$LOG_FILE"; fi
}
ask(){
  local prompt="$1" answer=""
  if $ASSUME_YES; then printf '[AUTO] --yes given, answering yes: %s\n' "$prompt"; return 0; fi
  if [[ "$PROMPT_SRC" == none ]]; then printf '[AUTO] no terminal to ask, using default No: %s (use --yes to accept)\n' "$prompt"; return 1; fi
  printf '%s [y/N] ' "$prompt" >&2
  read -r answer <"$PROMPT_SRC" || { printf '\n[AUTO] no answer read, using default No\n' >&2; return 1; }
  [[ "$answer" =~ ^([yY]|[yY][eE][sS])$ ]]
}
confirm(){
  if $DRY_RUN; then printf '[DRY-RUN] Would ask: %s\n' "$1"; return 1; fi
  ask "$1"
}
confirm_optional(){
  if $DRY_RUN; then printf '[DRY-RUN] Would ask explicit approval: %s\n' "$1"; return 1; fi
  ask "$1"
}
confirm_removal(){
  if $DRY_RUN; then printf '[DRY-RUN] Would ask explicit approval: %s\n' "$1"; return 1; fi
  if $ASSUME_REMOVALS; then printf '[AUTO] --yes-removals given, answering yes: %s\n' "$1"; return 0; fi
  if $ASSUME_YES; then printf '[AUTO] skipped (use --yes-removals): %s\n' "$1"; return 1; fi
  ask "$1"
}
confirm_explicit(){
  if $DRY_RUN; then printf '[DRY-RUN] Would ask explicit approval: %s\n' "$1"; return 1; fi
  if [[ "$PROMPT_SRC" == none ]]; then printf '[AUTO] skipped, needs an answer on a terminal (--yes and --yes-removals do not cover it): %s\n' "$1"; return 1; fi
  local answer=""
  printf '%s [y/N] ' "$1" >&2
  read -r answer <"$PROMPT_SRC" || { printf '\n[AUTO] no answer read, using default No\n' >&2; return 1; }
  [[ "$answer" =~ ^([yY]|[yY][eE][sS])$ ]]
}
apt_extra_removals(){
  local plan name
  local -A wanted=()
  for name in "$@"; do wanted["$name"]=1; done
  plan="$(apt-get -s purge "$@" 2>&1)" || { warn "apt-get -s purge $* failed: $plan"; return 1; }
  while read -r name; do
    [[ -n "$name" && -z "${wanted[$name]:-}" ]] && printf '%s\n' "$name"
  done < <(awk '$1=="Purg" || $1=="Remv" {sub(/:.*/, "", $2); print $2}' <<<"$plan")
  return 0
}
os_release_value(){
  local value re_double='^"(.*)"$' re_single="^'(.*)'\$"
  value="$(sed -n "s/^$1=//p" "$OS_RELEASE_FILE" | head -n1)"
  if [[ "$value" =~ $re_double || "$value" =~ $re_single ]]; then value="${BASH_REMATCH[1]}"; fi
  printf '%s\n' "$value"
}
package_installed(){ dpkg-query -W -f='${db:Status-Status}' "$1" 2>/dev/null | grep -qx installed; }
select_prompt_src(){
  if [[ -t 0 ]]; then PROMPT_SRC=/dev/stdin
  elif { : <"$TTY_PATH"; } 2>/dev/null; then PROMPT_SRC="$TTY_PATH"
  else PROMPT_SRC=none; fi
}
run_command_string(){ local -a cmd; IFS=' ' read -ra cmd <<<"$1"; "${cmd[@]}"; }
dns_default_verify(){ timeout 10 resolvectl query --cache=no example.com; }
dns_global_ok(){ awk '$1=="Global:"{for(i=2;i<=NF;i++){split($i,a,"#"); if(a[1]=="94.140.14.14")f=1}} END{exit !f}'; }
dns_default_global(){ resolvectl dns | dns_global_ok; }
dns_remove_legacy(){
  local legacy="$RESOLVED_DIR/dns.conf"
  [[ -f "$legacy" && "$(<"$legacy")" == "${DNS_CONF%$'\n'}" ]] || return 0
  if $DRY_RUN; then printf '[DRY-RUN] Would remove legacy %s\n' "$legacy"; return 0; fi
  rm -f "$legacy" || { warn "Could not remove legacy $legacy"; return 1; }
}
dns_step(){
  local conf="$RESOLVED_DIR/90-uvo-dns.conf" backup="$RESOLVED_DIR/90-uvo-dns.conf.bak" tmp="$RESOLVED_DIR/90-uvo-dns.conf.new"
  if ! run_command_string "$RESOLVED_ACTIVE_CMD" >/dev/null 2>&1; then log "systemd-resolved is not active; skipping DNS step."; return 0; fi
  if [[ -f "$conf" && "$(<"$conf")" == "${DNS_CONF%$'\n'}" ]]; then log "DNS drop-in already up to date."; dns_remove_legacy; return; fi
  if $DRY_RUN; then printf '[DRY-RUN] Would write %s and restart systemd-resolved\n' "$conf"; return 0; fi
  mkdir -p "$RESOLVED_DIR" || { warn "Could not create $RESOLVED_DIR"; return 1; }
  local had_old=false
  if [[ -f "$conf" ]]; then cp -p "$conf" "$backup" || { warn "Could not back up $conf"; return 1; }; had_old=true; log "Backed up existing DNS drop-in to $backup"; fi
  if ! { printf '%s' "$DNS_CONF" >"$tmp" && chmod 644 "$tmp" && mv "$tmp" "$conf"; }; then
    rm -f "$tmp"; warn "Could not write $conf; existing DNS configuration left as is."; return 1
  fi
  run_command_string "$RESOLVED_RESTART_CMD" >>"$LOG_FILE" 2>&1 || warn "systemd-resolved restart reported an error."
  if run_command_string "$DNS_VERIFY_CMD" >>"$LOG_FILE" 2>&1 && run_command_string "$DNS_GLOBAL_CMD" >>"$LOG_FILE" 2>&1; then log "DNS resolvers set and lookup verified."; dns_remove_legacy; return; fi
  local restored=true
  if $had_old; then mv "$backup" "$conf" || restored=false; else rm -f "$conf" || restored=false; fi
  run_command_string "$RESOLVED_RESTART_CMD" >>"$LOG_FILE" 2>&1 || warn "systemd-resolved restart failed after rollback; check the service."
  if $restored; then warn "DNS lookup failed after change; previous DNS configuration restored."; else warn "DNS lookup failed after change; restore failed: $conf"; fi
  return 1
}
write_if_changed(){
  local path="$1" content="$2" staging="$1.uvo-new"
  if [[ -f "$path" && "$(<"$path")" == "${content%$'\n'}" ]]; then return 1; fi
  if $DRY_RUN; then printf '[DRY-RUN] Would write %s\n' "$path"; return 1; fi
  if ! { mkdir -p "$(dirname "$path")" && printf '%s' "$content" >"$staging" && chmod 644 "$staging" && mv "$staging" "$path"; }; then
    rm -f "$staging"; die "Could not write $path"
  fi
}
bbr_available(){ grep -qw bbr "$CONGESTION_FILE" 2>/dev/null || run_command_string "$BBR_PROBE_CMD" >/dev/null 2>&1; }
virt_type(){ run_command_string "$VIRT_CMD" 2>/dev/null || true; }
tuning_sysctl(){
  local conf="$SYSCTL_DIR/90-uvo-tuning.conf" content="$TUNING_SYSCTL_BASE" previous="" had_previous=false
  if bbr_available; then content+="$TUNING_SYSCTL_BBR"; else log "TCP BBR is not available in this kernel; congestion control left as is."; fi
  if [[ -f "$conf" ]]; then previous="$(<"$conf")"; had_previous=true; fi
  if ! write_if_changed "$conf" "$content"; then $DRY_RUN || log "Kernel memory and network settings already up to date."; return 0; fi
  if run_command_string "$SYSCTL_APPLY_CMD $conf" >>"$LOG_FILE" 2>&1; then log "Kernel memory and network settings applied from $conf."; return 0; fi
  if $had_previous; then printf '%s\n' "$previous" >"$conf"; else rm -f "$conf"; fi
  run_command_string "$SYSCTL_RELOAD_CMD" >>"$LOG_FILE" 2>&1 || true
  warn "Applying $conf failed; previous kernel settings restored."
  return 1
}
tuning_journald(){
  if ! write_if_changed "$JOURNALD_DIR/90-uvo-size.conf" "$JOURNALD_CONF"; then $DRY_RUN || log "Journal size cap already set."; return 0; fi
  run_command_string "$JOURNALD_RESTART_CMD" >>"$LOG_FILE" 2>&1 || warn "systemd-journald restart reported an error."
  log "Journal capped at 500 MB and one month."
}
tuning_fstrim(){
  if ! systemctl list-unit-files --no-legend fstrim.timer 2>/dev/null | grep -q '^fstrim\.timer'; then log "fstrim.timer is not available; skipping TRIM."; return 0; fi
  if systemctl is-enabled --quiet fstrim.timer 2>/dev/null; then log "Weekly TRIM already enabled."; return 0; fi
  run systemctl enable --now fstrim.timer || warn "Could not enable fstrim.timer."
}
tuning_wait_online(){
  local dropin="$SYSTEMD_UNIT_DIR/systemd-networkd-wait-online.service.d/90-uvo-any.conf"
  if ! systemctl is-enabled --quiet systemd-networkd-wait-online.service 2>/dev/null; then log "systemd-networkd-wait-online is not enabled; boot network wait left as is."; return 0; fi
  if [[ -f "$dropin" ]] || systemctl cat systemd-networkd-wait-online.service 2>/dev/null | grep -q -- '--any'; then log "Boot already continues when any one network link is up."; return 0; fi
  if [[ ! -x "$WAIT_ONLINE_BIN" ]]; then log "$WAIT_ONLINE_BIN not found; boot network wait left as is."; return 0; fi
  if ! confirm_optional "Let boot continue when any one network link is up, instead of waiting for every link?"; then log "Boot network wait left as is."; return 0; fi
  write_if_changed "$dropin" "$(printf '[Service]\nExecStart=\nExecStart=%s --any' "$WAIT_ONLINE_BIN")"$'\n' || true
  run_command_string "$DAEMON_RELOAD_CMD" >>"$LOG_FILE" 2>&1 || warn "systemctl daemon-reload reported an error."
  log "Boot now waits for any one network link: $dropin"
}
tuning_guest_agent(){
  local virt
  virt="$(virt_type)"
  if [[ "$virt" != kvm && "$virt" != qemu ]]; then log "Not a KVM/QEMU virtual machine; guest agent not needed."; return 0; fi
  if package_installed qemu-guest-agent; then log "QEMU guest agent already installed."; return 0; fi
  if ! confirm_optional "This is a KVM/QEMU virtual machine. Install qemu-guest-agent for clean shutdowns, consistent backups and IP reporting to the hypervisor?"; then log "Skipped guest agent."; return 0; fi
  run "${APT_Y[@]}" install qemu-guest-agent || { warn "Could not install qemu-guest-agent."; return 0; }
  log "Guest agent installed. Turn on the guest agent option for this VM in the hypervisor so it can connect."
}
tuning_zram(){
  local memory_kb dropin="$ZRAM_DIR/90-uvo-zram.conf"
  memory_kb="$(awk '/^MemTotal:/ {print $2}' "$MEMINFO_FILE" 2>/dev/null || true)"
  if [[ ! "$memory_kb" =~ ^[0-9]+$ ]]; then warn "Could not read MemTotal from $MEMINFO_FILE; skipping zram."; return 0; fi
  if (( memory_kb > ZRAM_MAX_MEMORY_KB )); then log "More than 4 GB of RAM; compressed RAM swap (zram) not needed."; return 0; fi
  if [[ -f "$dropin" ]] || package_installed zram-tools; then log "zram already configured."; return 0; fi
  if ! confirm_optional "Add compressed swap in RAM (zram: half of RAM, up to 4 GB) so this small machine swaps less to disk?"; then log "Skipped zram."; return 0; fi
  run "${APT_Y[@]}" install systemd-zram-generator || { warn "Could not install systemd-zram-generator; skipping zram."; return 0; }
  write_if_changed "$dropin" "$ZRAM_CONF" || true
  run_command_string "$DAEMON_RELOAD_CMD" >>"$LOG_FILE" 2>&1 || warn "systemctl daemon-reload reported an error."
  run systemctl restart systemd-zram-setup@zram0.service || warn "zram starts at the next boot."
}
tuning_step(){
  local sysctl_status=0
  tuning_sysctl || sysctl_status=1
  tuning_journald
  tuning_fstrim
  tuning_wait_online
  tuning_guest_agent
  tuning_zram
  return "$sysctl_status"
}
power_unit(){
  printf '[Unit]\nDescription=CPU energy preference set by Ubuntu Server Optimizer\n\n[Service]\nType=oneshot\nRemainAfterExit=yes\n'
  printf "ExecStart=/bin/sh -c 'for setting_file in %s/cpu[0-9]*/cpufreq/scaling_governor; do echo powersave > \"$\$setting_file\"; done; for setting_file in %s/cpu[0-9]*/cpufreq/energy_performance_preference; do echo %s > \"$\$setting_file\"; done'\n" "$CPU_SYSFS_DIR" "$CPU_SYSFS_DIR" "$POWER_PROFILE"
  printf '\n[Install]\nWantedBy=multi-user.target\n'
}
power_step(){
  local virt unit="$SYSTEMD_UNIT_DIR/uvo-power.service" file
  local -a preference_files
  virt="$(virt_type)"
  if [[ -n "$virt" && "$virt" != none ]]; then log "Running as a virtual machine ($virt); CPU power settings belong to the host. Skipping."; return 0; fi
  preference_files=("$CPU_SYSFS_DIR"/cpu[0-9]*/cpufreq/energy_performance_preference)
  if [[ ! -e "${preference_files[0]}" ]]; then log "This CPU driver has no energy preference setting (needs amd-pstate or intel_pstate in active mode); skipping."; return 0; fi
  if ! confirm_optional "Set the CPU energy preference to $POWER_PROFILE (lower idle power, small speed cost)?"; then log "CPU power settings left as is."; return 0; fi
  write_if_changed "$unit" "$(power_unit)"$'\n' || true
  if $DRY_RUN; then return 0; fi
  for file in "$CPU_SYSFS_DIR"/cpu[0-9]*/cpufreq/scaling_governor; do printf 'powersave\n' >"$file" 2>/dev/null || warn "Could not write $file"; done
  for file in "${preference_files[@]}"; do printf '%s\n' "$POWER_PROFILE" >"$file" 2>/dev/null || warn "Could not write $file"; done
  run_command_string "$DAEMON_RELOAD_CMD" >>"$LOG_FILE" 2>&1 || warn "systemctl daemon-reload reported an error."
  run systemctl enable uvo-power.service || warn "Could not enable uvo-power.service; the setting lasts until reboot."
  log "CPU energy preference set to $POWER_PROFILE and kept across reboots by $unit."
}
revert_step(){
  local path removed=false dns_removed=false
  local -a managed=("$SYSCTL_DIR/90-uvo-tuning.conf" "$JOURNALD_DIR/90-uvo-size.conf" "$SYSTEMD_UNIT_DIR/systemd-networkd-wait-online.service.d/90-uvo-any.conf" "$ZRAM_DIR/90-uvo-zram.conf" "$SYSTEMD_UNIT_DIR/uvo-power.service" "$RESOLVED_DIR/90-uvo-dns.conf")
  if [[ -f "$SYSTEMD_UNIT_DIR/uvo-power.service" ]] && ! $DRY_RUN; then systemctl disable uvo-power.service >>"$LOG_FILE" 2>&1 || warn "Could not disable uvo-power.service."; fi
  for path in "${managed[@]}"; do
    [[ -e "$path" ]] || continue
    if $DRY_RUN; then printf '[DRY-RUN] Would remove %s\n' "$path"; continue; fi
    rm -f "$path" || die "Could not remove $path"
    removed=true; log "Removed $path"
    [[ "$path" == "$RESOLVED_DIR/90-uvo-dns.conf" ]] && dns_removed=true
  done
  if ! $removed; then log "No optimizer settings files found; nothing to revert."; return 0; fi
  run_command_string "$DAEMON_RELOAD_CMD" >>"$LOG_FILE" 2>&1 || warn "systemctl daemon-reload reported an error."
  run_command_string "$SYSCTL_RELOAD_CMD" >>"$LOG_FILE" 2>&1 || warn "sysctl --system reported an error."
  run_command_string "$JOURNALD_RESTART_CMD" >>"$LOG_FILE" 2>&1 || warn "systemd-journald restart reported an error."
  if $dns_removed; then run_command_string "$RESOLVED_RESTART_CMD" >>"$LOG_FILE" 2>&1 || warn "systemd-resolved restart reported an error."; fi
  log "Settings files removed. Kernel values the removed file had changed return to defaults at the next reboot. Installed packages (qemu-guest-agent, systemd-zram-generator) and removed packages are not changed."
}
main(){
while (($#)); do
  case "$1" in
    --dry-run) DRY_RUN=true ;;
    -y|--yes) ASSUME_YES=true ;;
    --yes-removals) ASSUME_REMOVALS=true ;;
    --no-snap) DO_SNAP=false ;;
    --no-upgrade) DO_UPGRADE=false ;;
    --include-phased) INCLUDE_PHASED=true ;;
    --no-optional) DO_OPTIONAL=false ;;
    --expand-lvm) DO_LVM=true ;;
    --no-lvm) DO_LVM=false ;;
    --dns) DO_DNS=true ;;
    --no-dns) DO_DNS=false; DNS_OFF=true ;;
    --dns-only) DNS_ONLY=true; DO_DNS=true ;;
    --no-tuning) DO_TUNING=false ;;
    --power) DO_POWER=true; POWER_PROFILE="balance_performance" ;;
    --power-save) DO_POWER=true; POWER_PROFILE="balance_power" ;;
    --revert) DO_REVERT=true ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown option: $1" >&2; usage >&2; exit 2 ;;
  esac
  shift
done
if $DNS_ONLY && $DNS_OFF; then echo "--dns-only cannot be combined with --no-dns" >&2; exit 2; fi
[[ "$(id -u)" -eq 0 ]] || die "Run with sudo: sudo $0 [options]"
[[ -r "$OS_RELEASE_FILE" ]] || die "Cannot identify operating system."
OS_ID="$(os_release_value ID)"; PRETTY_NAME="$(os_release_value PRETTY_NAME)"
[[ "$OS_ID" == ubuntu ]] || die "Ubuntu only. Detected: ${PRETTY_NAME:-unknown}"
command -v systemctl >/dev/null 2>&1 || die "systemd is required."
command -v apt-get >/dev/null 2>&1 || die "APT is required."
select_prompt_src
if [[ ! -t 0 ]]; then exec </dev/null; fi
mkdir -p "$(dirname "$LOG_FILE")"; touch "$LOG_FILE"; chmod 600 "$LOG_FILE" || true

log "Ubuntu Server Optimizer v${VERSION} — ${PRETTY_NAME:-Ubuntu}"
log "Log file: $LOG_FILE"
if $DO_REVERT; then
  if ! $DRY_RUN && ! confirm "Remove the settings files this optimizer added (tuning, journal cap, boot wait, zram, CPU power, DNS)?"; then log "Cancelled."; exit 0; fi
  revert_step
  exit 0
fi
if $DNS_ONLY; then
  if ! $DRY_RUN && ! confirm "Set DNS resolvers via systemd-resolved?"; then log "Cancelled."; exit 0; fi
  dns_step || die "DNS step failed."
  exit 0
fi
log "No Docker install or VM CPU/RAM changes will be performed."
log "Create a VM snapshot/backup before changing a production server."
hostnamectl 2>/dev/null | tee -a "$LOG_FILE" || true
printf '\n--- memory ---\n' | tee -a "$LOG_FILE"; free -h 2>&1 | tee -a "$LOG_FILE" || true
printf '\n--- root filesystem ---\n' | tee -a "$LOG_FILE"; df -h / 2>&1 | tee -a "$LOG_FILE" || true
printf '\n--- root source ---\n' | tee -a "$LOG_FILE"; findmnt -no SOURCE,FSTYPE / 2>&1 | tee -a "$LOG_FILE" || true
if ! $DRY_RUN && ! confirm "Apply conservative headless-server optimizations?"; then log "Cancelled."; exit 0; fi

log "1/10: Set default target to multi-user.target."
run systemctl set-default multi-user.target
log "2/10: Disable Apport and motd-news.timer when present."
if systemctl list-unit-files --no-legend apport.service 2>/dev/null | awk '{print $1}' | grep -qx apport.service; then
  run systemctl disable --now apport.service || warn "Could not disable Apport."
fi
if systemctl list-unit-files --no-legend motd-news.timer 2>/dev/null | awk '{print $1}' | grep -qx motd-news.timer; then
  run systemctl disable --now motd-news.timer || warn "Could not disable motd-news timer."
fi

log "3/10: APT update/upgrade, cache cleanup, and autoremove review."
if $DO_UPGRADE; then
  log "Refreshing APT package indexes."
  run apt-get update
  log "Reviewing available upgrades."
  if $DRY_RUN; then
    run apt-get -s upgrade
  else
    apt-get -s upgrade 2>&1 | tee -a "$LOG_FILE" || true
    if $INCLUDE_PHASED; then
      warn "Including phased updates overrides Ubuntu's staged rollout policy."
      if confirm_optional "Run apt upgrade including phased updates?"; then
        run "${APT_Y[@]}" -o APT::Get::Always-Include-Phased-Updates=true upgrade
      else
        log "Skipped phased-inclusive upgrade."
      fi
    elif confirm_optional "Install currently offered upgrades with apt-get upgrade? Phased updates remain phased."; then
      run "${APT_Y[@]}" upgrade
    else
      log "Skipped package upgrades."
    fi
  fi
else
  log "Package upgrades disabled by --no-upgrade."
fi
run apt-get clean
if $DRY_RUN; then
  echo '[DRY-RUN] apt-get -s autoremove --purge'
  apt-get -s autoremove --purge 2>&1 || true
else
  apt-get -s autoremove --purge 2>&1 | tee -a "$LOG_FILE" || true
  if confirm_optional "Run apt autoremove --purge using the plan above?"; then run "${APT_Y[@]}" autoremove --purge; else log "Skipped autoremove."; fi
fi

log "4/10: Optional packages."
if $DO_OPTIONAL; then
  optional=(modemmanager packagekit open-iscsi multipath-tools)
  installed=()
  for pkg in "${optional[@]}"; do
    if package_installed "$pkg"; then installed+=("$pkg"); fi
  done
  if ((${#installed[@]})); then
    printf 'Installed optional packages: %s\n' "${installed[*]}" | tee -a "$LOG_FILE"
    warn "Do not remove modemmanager with cellular hardware, open-iscsi with iSCSI, or multipath-tools with multipath storage."
    alone=(); pulls_more=(); removed_optional=false
    for pkg in "${installed[@]}"; do
      if ! extras="$(apt_extra_removals "$pkg")"; then warn "Could not simulate purge of $pkg; keeping it."; continue; fi
      if [[ -z "$extras" ]]; then alone+=("$pkg"); continue; fi
      pulls_more+=("$pkg")
      printf 'Purging %s would also remove: %s\n' "$pkg" "${extras//$'\n'/ }" | tee -a "$LOG_FILE"
    done
    if ((${#alone[@]})); then
      if confirm_removal "Purge optional packages that remove nothing else (${alone[*]})?"; then
        run "${APT_Y[@]}" purge "${alone[@]}"; removed_optional=true
      else log "Skipped optional package removal."; fi
    fi
    for pkg in "${pulls_more[@]}"; do
      if confirm_explicit "Purge $pkg together with the packages listed for it above (may include Ubuntu metapackages)?"; then
        run "${APT_Y[@]}" purge "$pkg"; removed_optional=true
      else log "Kept $pkg because purging it would remove other packages."; fi
    done
    if $removed_optional && confirm_optional "Run apt autoremove --purge after optional package removal?"; then run "${APT_Y[@]}" autoremove --purge; fi
  else log "No listed optional packages installed."; fi
else log "Optional package removal disabled by flag."; fi

log "5/10: Optional Snap removal."
if $DO_SNAP; then
  if command -v snap >/dev/null 2>&1 && package_installed snapd; then
    snap list 2>&1 | tee -a "$LOG_FILE" || true
    warn "This removes ALL Snap applications; required Snap apps/services will stop working."
    snap_ok=false
    if ! extras="$(apt_extra_removals snapd)"; then warn "Could not simulate purge of snapd; keeping Snap."
    elif [[ -z "$extras" ]]; then confirm_removal "Remove all Snap apps and purge snapd?" && snap_ok=true
    else
      printf 'Purging snapd would also remove: %s\n' "${extras//$'\n'/ }" | tee -a "$LOG_FILE"
      confirm_explicit "Remove all Snap apps and purge snapd together with the packages listed above?" && snap_ok=true
    fi
    if $snap_ok; then
      mapfile -t snap_names < <(snap list 2>/dev/null | awk 'NR>1 {print $1}' | grep -v '^snapd$' || true)
      for name in "${snap_names[@]}"; do run snap remove "$name" || warn "Could not remove snap $name; continuing."; done
      run "${APT_Y[@]}" purge snapd
      if confirm_optional "Run apt autoremove --purge after Snap removal?"; then run "${APT_Y[@]}" autoremove --purge; fi
    else log "Skipped Snap removal."; fi
  else log "Snap is not installed."; fi
else log "Snap removal disabled by flag."; fi

log "6/10: Optional root LVM expansion."
if $DO_LVM; then
  if command -v lvs >/dev/null 2>&1 && command -v vgs >/dev/null 2>&1 && command -v lvextend >/dev/null 2>&1; then
    root_source="$(findmnt -nro SOURCE / 2>/dev/null || true)"
    root_type="$(findmnt -nro FSTYPE / 2>/dev/null || true)"
    root_lv=""
    if [[ "$root_source" == /dev/mapper/* || "$root_source" == /dev/*/* ]]; then
      while read -r lv; do
        [[ -n "$lv" ]] || continue
        if [[ "$(readlink -f "$lv")" == "$(readlink -f "$root_source")" ]]; then root_lv="$lv"; break; fi
      done < <(lvs --noheadings -o lv_path 2>/dev/null | xargs -n1)
    fi
    if [[ -n "$root_lv" ]]; then
      root_vg="$(lvs --noheadings -o vg_name "$root_lv" 2>/dev/null | xargs || true)"
      vg_free="$(vgs --noheadings --units b --nosuffix -o vg_free "$root_vg" 2>/dev/null | awk '{printf "%.0f",$1}' || echo 0)"
      if [[ "${vg_free:-0}" =~ ^[0-9]+$ ]] && (( vg_free > 1048576 )); then
        log "Root LV: $root_lv; free VG space: ${vg_free} bytes; filesystem: ${root_type:-unknown}"
        warn "This uses only free space already in the VG; it does not enlarge the VM disk or partition."
        if confirm_removal "Extend root LV and filesystem using all free VG space?"; then run lvextend -l +100%FREE -r "$root_lv"; else log "Skipped LVM expansion."; fi
      else log "No meaningful free space in the root VG; skipping."; fi
    else log "Root is not safely identifiable as an LVM LV; skipping."; fi
  else log "LVM tools not installed; skipping."; fi
else log "LVM expansion disabled. Use --expand-lvm to offer it."; fi

log "7/10: Kernel, journal, TRIM, boot wait, guest agent and zram."
if $DO_TUNING; then tuning_step || warn "Kernel memory and network settings were not applied; see $LOG_FILE. The other tuning steps ran."; else log "Tuning disabled by --no-tuning."; fi

log "8/10: CPU power (opt-in)."
if $DO_POWER; then power_step; else log "CPU power left as is (use --power or --power-save on physical machines)."; fi

log "9/10: DNS resolvers (opt-in)."
if $DO_DNS; then dns_step || die "DNS step failed."; else log "DNS left as is (use --dns for AdGuard, Cloudflare and Google fallback)."; fi

log "10/10: Final diagnostics."
printf '\n--- default target ---\n' | tee -a "$LOG_FILE"; systemctl get-default 2>&1 | tee -a "$LOG_FILE" || true
printf '\n--- failed units ---\n' | tee -a "$LOG_FILE"; systemctl --failed --no-pager 2>&1 | tee -a "$LOG_FILE" || true
printf '\n--- memory ---\n' | tee -a "$LOG_FILE"; free -h 2>&1 | tee -a "$LOG_FILE" || true
printf '\n--- root filesystem ---\n' | tee -a "$LOG_FILE"; df -h / 2>&1 | tee -a "$LOG_FILE" || true
printf '\n--- enabled services ---\n' | tee -a "$LOG_FILE"; systemctl list-unit-files --type=service --state=enabled --no-pager 2>&1 | tee -a "$LOG_FILE" || true
printf '\n--- boot time ---\n' | tee -a "$LOG_FILE"; systemd-analyze time 2>&1 | tee -a "$LOG_FILE" || true
printf '\n--- slow startup units (top 20) ---\n' | tee -a "$LOG_FILE"; systemd-analyze blame 2>&1 | head -n 20 | tee -a "$LOG_FILE" || true
log "Finished. Review $LOG_FILE. Verify changes after reboot during a maintenance window."
log "Cloud-init, SSH, Tailscale, UFW and core networking were not disabled. Docker was not installed."
}
if $SOURCED && [[ "${UVO_LIB:-0}" == 1 ]]; then return 0; else main "$@"; fi
