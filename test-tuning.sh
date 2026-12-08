#!/usr/bin/env bash
set -Eeuo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
script="$here/optimize-ubuntu-server.sh"
work="$(mktemp -d -t uvo-tuning-test.XXXXXX)"
trap 'rm -rf "$work"' EXIT
fails=0
check(){ local name="$1"; shift; if "$@"; then echo "PASS $name"; else echo "FAIL $name"; fails=$((fails+1)); fi; }

bin="$work/bin"; mkdir -p "$bin"
cat >"$bin/systemctl" <<'EOS'
#!/usr/bin/env bash
echo "$*" >>"$FAKE_SYSTEMCTL_CALLS"
case "$1" in
  is-enabled) [[ " ${FAKE_ENABLED:-} " == *" ${!#} "* ]] ;;
  cat) printf '%s\n' "${FAKE_UNIT_TEXT:-ExecStart=/usr/lib/systemd/systemd-networkd-wait-online}" ;;
  list-unit-files) [[ -n "${FAKE_UNIT_FILES:-}" ]] && printf '%s enabled\n' $FAKE_UNIT_FILES; exit 0 ;;
  *) exit 0 ;;
esac
EOS
cat >"$bin/apt-get" <<'EOS'
#!/usr/bin/env bash
echo "$*" >>"$FAKE_APT_CALLS"
exit 0
EOS
cat >"$bin/dpkg-query" <<'EOS'
#!/usr/bin/env bash
[[ " ${FAKE_INSTALLED:-} " == *" ${!#} "* ]] && echo installed
exit 0
EOS
printf '#!/usr/bin/env bash\necho 0\n' >"$bin/id"
printf '#!/usr/bin/env bash\necho x >>"%s/counter-$1"\n' "$work" >"$bin/count"
printf '#!/usr/bin/env bash\necho x >>"%s/counter-$1"\nexit 1\n' "$work" >"$bin/count-fail"
chmod +x "$bin"/*
export PATH="$bin:$PATH" FAKE_SYSTEMCTL_CALLS="$work/systemctl-calls" FAKE_APT_CALLS="$work/apt-calls"

export UVO_LIB=1 UVO_TEST=1
export UVO_SYSCTL_DIR="$work/sysctl.d" UVO_JOURNALD_DIR="$work/journald.conf.d" UVO_SYSTEMD_UNIT_DIR="$work/system"
export UVO_ZRAM_DIR="$work/zram.d" UVO_MEMINFO_FILE="$work/meminfo" UVO_CPU_SYSFS_DIR="$work/cpu"
export UVO_CONGESTION_FILE="$work/congestion" UVO_WAIT_ONLINE_BIN="$work/wait-online" UVO_RESOLVED_DIR="$work/resolved.conf.d"
export UVO_BBR_PROBE_CMD="false" UVO_SYSCTL_APPLY_CMD="count apply" UVO_SYSCTL_RELOAD_CMD="count reload"
export UVO_JOURNALD_RESTART_CMD="count journald" UVO_DAEMON_RELOAD_CMD="count daemon" UVO_VIRT_CMD="echo none"
export UVO_RESOLVED_RESTART_CMD="count resolved"
source "$script"
LOG_FILE="$work/log"; : >"$LOG_FILE"
PROMPT_SRC=none

count_of(){ if [[ -f "$work/counter-$1" ]]; then wc -l <"$work/counter-$1"; else echo 0; fi; }
reset_state(){
  rm -rf "$work/sysctl.d" "$work/journald.conf.d" "$work/system" "$work/zram.d" "$work/cpu" "$work"/counter-* "$work/resolved.conf.d"
  : >"$FAKE_APT_CALLS"; : >"$FAKE_SYSTEMCTL_CALLS"; : >"$LOG_FILE"
  ASSUME_YES=false; PROMPT_SRC=none; DRY_RUN=false
  SYSCTL_APPLY_CMD="count apply"; VIRT_CMD="echo none"; POWER_PROFILE="balance_performance"
  unset FAKE_ENABLED FAKE_INSTALLED FAKE_UNIT_TEXT FAKE_UNIT_FILES
}
answer_yes_on_terminal(){ printf 'y\n' >"$work/tty"; PROMPT_SRC="$work/tty"; }
sysctl_conf="$work/sysctl.d/90-uvo-tuning.conf"

sysctl_with_bbr(){
  reset_state; printf 'reno cubic bbr\n' >"$work/congestion"
  tuning_sysctl >/dev/null
  grep -qx 'vm.swappiness = 10' "$sysctl_conf" && grep -qx 'net.ipv4.tcp_congestion_control = bbr' "$sysctl_conf" &&
    grep -qx 'net.core.default_qdisc = fq' "$sysctl_conf" && [[ "$(count_of apply)" -eq 1 ]]
}
sysctl_second_run_unchanged(){
  local before after
  before="$(stat -c %Y.%i "$sysctl_conf")"; sleep 1
  tuning_sysctl >/dev/null
  after="$(stat -c %Y.%i "$sysctl_conf")"
  [[ "$before" == "$after" && "$(count_of apply)" -eq 1 ]]
}
sysctl_without_bbr(){
  reset_state; printf 'reno cubic\n' >"$work/congestion"
  tuning_sysctl >/dev/null
  grep -qx 'vm.swappiness = 10' "$sysctl_conf" && ! grep -q bbr "$sysctl_conf" && grep -q 'BBR is not available' "$LOG_FILE"
}
sysctl_failure_restores_previous(){
  local rc=0
  reset_state; printf 'reno cubic bbr\n' >"$work/congestion"; mkdir -p "$work/sysctl.d"
  printf 'vm.swappiness = 30\n' >"$sysctl_conf"; SYSCTL_APPLY_CMD="count-fail apply"
  tuning_sysctl >/dev/null 2>&1 || rc=$?
  [[ $rc -ne 0 ]] && [[ "$(cat "$sysctl_conf")" == 'vm.swappiness = 30' ]] && [[ "$(count_of reload)" -eq 1 ]]
}
sysctl_failure_removes_new_file(){
  local rc=0
  reset_state; printf 'reno cubic\n' >"$work/congestion"; SYSCTL_APPLY_CMD="count-fail apply"
  tuning_sysctl >/dev/null 2>&1 || rc=$?
  [[ $rc -ne 0 && ! -e "$sysctl_conf" ]]
}
journald_cap_written_once(){
  reset_state
  tuning_journald >/dev/null; tuning_journald >/dev/null
  grep -qx 'SystemMaxUse=500M' "$work/journald.conf.d/90-uvo-size.conf" && [[ "$(count_of journald)" -eq 1 ]]
}
zram_skipped_with_large_memory(){
  reset_state; printf 'MemTotal:       8000000 kB\n' >"$work/meminfo"; ASSUME_YES=true
  tuning_zram >/dev/null
  ! grep -q zram "$FAKE_APT_CALLS" && [[ ! -e "$work/zram.d/90-uvo-zram.conf" ]]
}
zram_installed_on_small_memory_after_yes(){
  reset_state; printf 'MemTotal:       2000000 kB\n' >"$work/meminfo"; answer_yes_on_terminal
  tuning_zram >/dev/null 2>&1
  grep -q 'install systemd-zram-generator' "$FAKE_APT_CALLS" && grep -qx 'zram-size = min(ram / 2, 4096)' "$work/zram.d/90-uvo-zram.conf"
}
zram_unattended_defaults_no(){
  reset_state; printf 'MemTotal:       2000000 kB\n' >"$work/meminfo"
  tuning_zram >/dev/null
  ! grep -q zram "$FAKE_APT_CALLS" && [[ ! -e "$work/zram.d/90-uvo-zram.conf" ]]
}
guest_agent_installed_on_kvm(){
  reset_state; VIRT_CMD="echo kvm"; ASSUME_YES=true
  tuning_guest_agent >/dev/null 2>&1
  grep -q 'install qemu-guest-agent' "$FAKE_APT_CALLS"
}
guest_agent_skipped_on_physical(){
  reset_state; ASSUME_YES=true
  tuning_guest_agent >/dev/null
  ! grep -q qemu-guest-agent "$FAKE_APT_CALLS"
}
guest_agent_not_reinstalled(){
  reset_state; VIRT_CMD="echo kvm"; ASSUME_YES=true; export FAKE_INSTALLED="qemu-guest-agent"
  tuning_guest_agent >/dev/null
  ! grep -q qemu-guest-agent "$FAKE_APT_CALLS"
}
wait_online_dropin_written(){
  local dropin="$work/system/systemd-networkd-wait-online.service.d/90-uvo-any.conf"
  reset_state; export FAKE_ENABLED="systemd-networkd-wait-online.service"; ASSUME_YES=true
  printf '#!/bin/sh\n' >"$work/wait-online"; chmod +x "$work/wait-online"
  tuning_wait_online >/dev/null
  grep -qx 'ExecStart=' "$dropin" && grep -qx "ExecStart=$work/wait-online --any" "$dropin" && [[ "$(count_of daemon)" -eq 1 ]]
}
wait_online_skipped_when_already_any(){
  reset_state; export FAKE_ENABLED="systemd-networkd-wait-online.service" FAKE_UNIT_TEXT="ExecStart=/x/wait-online --any"; ASSUME_YES=true
  tuning_wait_online >/dev/null
  [[ ! -e "$work/system/systemd-networkd-wait-online.service.d/90-uvo-any.conf" ]]
}
make_cpu(){ local cpu; for cpu in 0 1; do mkdir -p "$work/cpu/cpu$cpu/cpufreq"; echo performance >"$work/cpu/cpu$cpu/cpufreq/energy_performance_preference"; echo performance >"$work/cpu/cpu$cpu/cpufreq/scaling_governor"; done; }
power_skipped_on_vm(){
  reset_state; make_cpu; VIRT_CMD="echo kvm"; ASSUME_YES=true
  power_step >/dev/null
  [[ ! -e "$work/system/uvo-power.service" ]] && grep -qx performance "$work/cpu/cpu0/cpufreq/energy_performance_preference"
}
power_applied_on_physical(){
  local unit="$work/system/uvo-power.service"
  reset_state; make_cpu; ASSUME_YES=true
  power_step >/dev/null
  grep -qx balance_performance "$work/cpu/cpu1/cpufreq/energy_performance_preference" && grep -qx powersave "$work/cpu/cpu1/cpufreq/scaling_governor" &&
    grep -q 'echo balance_performance > "\$\$setting_file"' "$unit" && grep -q 'for setting_file in ' "$unit" && grep -q 'enable uvo-power.service' "$FAKE_SYSTEMCTL_CALLS"
}
power_save_profile(){
  reset_state; make_cpu; ASSUME_YES=true; POWER_PROFILE="balance_power"
  power_step >/dev/null
  grep -qx balance_power "$work/cpu/cpu0/cpufreq/energy_performance_preference"
}
power_skipped_without_preference_file(){
  reset_state; ASSUME_YES=true
  power_step >/dev/null
  [[ ! -e "$work/system/uvo-power.service" ]] && grep -q 'no energy preference setting' "$LOG_FILE"
}
revert_removes_managed_files(){
  local path
  reset_state
  for path in "$work/sysctl.d/90-uvo-tuning.conf" "$work/journald.conf.d/90-uvo-size.conf" "$work/zram.d/90-uvo-zram.conf" "$work/system/uvo-power.service" "$work/resolved.conf.d/90-uvo-dns.conf" "$work/sysctl.d/10-keep.conf"; do
    mkdir -p "$(dirname "$path")"; : >"$path"
  done
  revert_step >/dev/null
  [[ ! -e "$work/sysctl.d/90-uvo-tuning.conf" && ! -e "$work/journald.conf.d/90-uvo-size.conf" && ! -e "$work/zram.d/90-uvo-zram.conf" ]] &&
    [[ ! -e "$work/system/uvo-power.service" && ! -e "$work/resolved.conf.d/90-uvo-dns.conf" && -e "$work/sysctl.d/10-keep.conf" ]] &&
    [[ "$(count_of reload)" -eq 1 ]] && grep -q 'disable uvo-power.service' "$FAKE_SYSTEMCTL_CALLS"
}
dry_run_writes_nothing(){
  reset_state; printf 'reno cubic bbr\n' >"$work/congestion"; DRY_RUN=true
  tuning_sysctl >/dev/null; tuning_journald >/dev/null
  [[ ! -e "$sysctl_conf" && ! -e "$work/journald.conf.d/90-uvo-size.conf" && "$(count_of apply)" -eq 0 ]]
}
tuning_step_reports_sysctl_failure_and_continues(){
  local rc=0
  reset_state; printf 'reno cubic\n' >"$work/congestion"; printf 'MemTotal:       8000000 kB\n' >"$work/meminfo"; SYSCTL_APPLY_CMD="count-fail apply"
  tuning_step >/dev/null 2>&1 || rc=$?
  [[ $rc -ne 0 && -f "$work/journald.conf.d/90-uvo-size.conf" ]]
}
dry_run_does_not_claim_up_to_date(){
  reset_state; printf 'reno cubic\n' >"$work/congestion"; DRY_RUN=true
  tuning_sysctl >/dev/null; tuning_journald >/dev/null
  ! grep -q 'already' "$LOG_FILE"
}
revert_restarts_resolved_only_for_dns(){
  reset_state; mkdir -p "$work/sysctl.d"; : >"$sysctl_conf"
  revert_step >/dev/null
  local without_dns; without_dns="$(count_of resolved)"
  mkdir -p "$work/resolved.conf.d"; : >"$work/resolved.conf.d/90-uvo-dns.conf"
  revert_step >/dev/null
  [[ "$without_dns" -eq 0 && "$(count_of resolved)" -eq 1 ]]
}
run_main_dry(){
  printf 'ID=ubuntu\nPRETTY_NAME="Ubuntu Fake"\n' >"$work/os-release"
  ( OS_RELEASE_FILE="$work/os-release"; LOG_FILE="$work/main.log"; TTY_PATH="$work/missing"; RESOLVED_ACTIVE_CMD="true"
    main --dry-run --no-tuning --no-snap --no-lvm "$@" </dev/null ) >"$work/main.out" 2>&1
}
dns_off_by_default(){ run_main_dry && grep -q 'DNS left as is' "$work/main.out" && ! grep -q 'Would write .*90-uvo-dns.conf' "$work/main.out"; }
dns_flag_turns_it_on(){ run_main_dry --dns && grep -q 'Would write .*90-uvo-dns.conf' "$work/main.out"; }
power_off_by_default(){ run_main_dry && grep -q 'CPU power left as is' "$work/main.out"; }
overrides_ignored_without_test_flag(){
  local leaked
  leaked="$(UVO_TEST=0 UVO_LIB=1 UVO_SYSCTL_DIR=/evil UVO_SYSCTL_APPLY_CMD=evil UVO_VIRT_CMD=evil UVO_CPU_SYSFS_DIR=/evil bash -c 'source "$1"; echo "$SYSCTL_DIR|$SYSCTL_APPLY_CMD|$VIRT_CMD|$CPU_SYSFS_DIR"' _ "$script")"
  [[ "$leaked" == "/etc/sysctl.d|sysctl -p|systemd-detect-virt|/sys/devices/system/cpu" ]]
}

check "kernel settings written with BBR when the kernel has it" sysctl_with_bbr
check "kernel settings not rewritten or reapplied on a second run" sysctl_second_run_unchanged
check "kernel settings skip BBR when the kernel lacks it" sysctl_without_bbr
check "failed sysctl apply restores the previous file" sysctl_failure_restores_previous
check "failed sysctl apply removes a new file" sysctl_failure_removes_new_file
check "journal cap written once, journald restarted once" journald_cap_written_once
check "zram not offered above 4 GB RAM" zram_skipped_with_large_memory
check "zram installed on a small machine after a terminal yes" zram_installed_on_small_memory_after_yes
check "zram unattended without --yes defaults to No" zram_unattended_defaults_no
check "guest agent installed on KVM" guest_agent_installed_on_kvm
check "guest agent not offered on a physical machine" guest_agent_skipped_on_physical
check "guest agent not reinstalled" guest_agent_not_reinstalled
check "boot wait drop-in uses --any" wait_online_dropin_written
check "boot wait left alone when the unit already uses --any" wait_online_skipped_when_already_any
check "CPU power skipped in a virtual machine" power_skipped_on_vm
check "CPU power applied and kept by a unit on a physical machine" power_applied_on_physical
check "--power-save uses balance_power" power_save_profile
check "CPU power skipped without an energy preference file" power_skipped_without_preference_file
check "--revert removes only optimizer files" revert_removes_managed_files
check "dry run writes nothing" dry_run_writes_nothing
check "tuning step reports a failed sysctl apply and still runs the other steps" tuning_step_reports_sysctl_failure_and_continues
check "dry run does not claim settings are already up to date" dry_run_does_not_claim_up_to_date
check "--revert restarts systemd-resolved only when it removed the DNS file" revert_restarts_resolved_only_for_dns
check "DNS is off by default" dns_off_by_default
check "--dns turns the DNS step on" dns_flag_turns_it_on
check "CPU power is off by default" power_off_by_default
check "path and command overrides ignored without UVO_TEST" overrides_ignored_without_test_flag
echo "failures=$fails"
[[ $fails -eq 0 ]]
