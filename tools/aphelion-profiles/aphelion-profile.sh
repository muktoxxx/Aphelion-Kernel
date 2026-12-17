#!/system/bin/sh
# Aphelion runtime profiles for TB375FC / MT6897 OneUI port.
# Original code, GPL-2.0 (same licence as the kernel tree).
# One kernel, runtime switching only: CPU/GPU caps, schedutil rate limits,
# uclamp RT floor, I/O scheduler. Thermal throttling is NEVER disabled and
# trip points are never raised; Gaming is refused when already hot.
set -u
SYS="${APHELION_SYS:-/sys}"
PROC="${APHELION_PROC:-/proc}"
STATE_DIR="${APHELION_STATE:-/data/adb/aphelion}"
DRY="${APHELION_DRY_RUN:-0}"

log() { echo "[aphelion-profile] $*"; }
write() { # path value
  [ -e "$1" ] || return 0
  if [ "$DRY" = 1 ]; then log "dry: echo $2 > $1"; return 0; fi
  echo "$2" > "$1" 2>/dev/null || log "warn: cannot write $1"
}
readf() { cat "$1" 2>/dev/null; }

# pick available freq closest to pct% of max (never above max, never min==max)
pct_freq() { # avail_file pct
  awk -v pct="$2" '{max=0; for(i=1;i<=NF;i++) if($i>max) max=$i;
    target=max*pct/100; best=$1; bd=1e18;
    for(i=1;i<=NF;i++){d=$i-target; if(d<0)d=-d; if(d<bd){bd=d;best=$i}}
    print best}' "$1" 2>/dev/null
}

hottest_mc() {
  hot=0
  for z in "$SYS"/class/thermal/thermal_zone*/temp; do
    v=$(readf "$z"); case "$v" in ''|*[!0-9-]*) continue;; esac
    # ignore dead/unpopulated zones reported by vendor HAL (-40C, -274C)
    [ "$v" -gt 0 ] && [ "$v" -lt 150000 ] && [ "$v" -gt "$hot" ] && hot=$v
  done
  echo "$hot"
}

apply_cpu() { # gov up_rate down_rate max_pct min_pct
  for p in "$SYS"/devices/system/cpu/cpufreq/policy*; do
    [ -d "$p" ] || continue
    avail="$p/scaling_available_frequencies"
    [ -f "$avail" ] || continue
    maxf=$(pct_freq "$avail" "$4"); minf=$(pct_freq "$avail" "$5")
    # prime-pin guard: min must stay strictly below max
    [ "$minf" -ge "$maxf" ] && minf=$(pct_freq "$avail" 20)
    write "$p/scaling_governor" "$1"
    write "$p/schedutil/up_rate_limit_us" "$2"
    write "$p/schedutil/down_rate_limit_us" "$3"
    write "$p/scaling_max_freq" "$maxf"
    write "$p/scaling_min_freq" "$minf"
  done
}

apply_gpu() { # max_pct min_pct  (devfreq, vendor driver stays in charge)
  for d in "$SYS"/class/devfreq/*; do
    [ -d "$d" ] || continue
    case "$(readf "$d/name")" in *gpu*|*mali*|*GPU*) ;; *) continue;; esac
    avail="$d/available_frequencies"; [ -f "$avail" ] || continue
    write "$d/max_freq" "$(pct_freq "$avail" "$1")"
    write "$d/min_freq" "$(pct_freq "$avail" "$2")"
  done
}

apply_io() { # scheduler preference list, first supported wins
  for q in "$SYS"/block/*/queue/scheduler; do
    [ -f "$q" ] || continue
    avail=$(readf "$q")
    for want in $1; do
      case " $avail " in *" $want "*|*"[$want] "*) write "$q" "$want"; break;; esac
    done
  done
}

apply_sched() { # rt_uclamp pelt_multiplier
  write "$PROC/sys/kernel/sched_util_clamp_min_rt_default" "$1"
  write "$PROC/sys/kernel/sched_pelt_multiplier" "$2"
}

# --- F2FS GC / discard + standby (original, GPL-2.0) ---
# Runtime sysfs only: no core patch, KMI untouched. First apply snapshots
# every node we touch; balanced restores the snapshot. gc_urgent is never
# left on by a profile -- see maintenance() for the bounded one-shot.
F2FS_NODES="gc_idle gc_idle_interval idle_interval discard_idle_interval
gc_min_sleep_time gc_max_sleep_time gc_no_gc_sleep_time discard_granularity
discard_urgent_util cp_interval iostat_enable"
ORIG_DIR="$STATE_DIR/orig"

snapshot_node() { # path key
  [ "$DRY" = 1 ] && return 0
  [ -e "$1" ] || return 0
  [ -e "$ORIG_DIR/$2" ] && return 0
  mkdir -p "$ORIG_DIR" 2>/dev/null
  readf "$1" > "$ORIG_DIR/$2" 2>/dev/null
}
restore_node() { # path key fallback
  [ -e "$1" ] || return 0
  v=$(readf "$ORIG_DIR/$2"); [ -n "$v" ] || v="$3"
  write "$1" "$v"
}

apply_f2fs() { # gc_idle idle_s gc_min gc_max gc_no_gc discard_gran discard_util cp_s iostat
  for d in "$SYS"/fs/f2fs/*; do
    [ -d "$d" ] || continue
    disk=${d##*/}
    for n in $F2FS_NODES; do snapshot_node "$d/$n" "f2fs_${disk}_$n"; done
    write "$d/gc_urgent" 0
    write "$d/gc_idle" "$1"
    write "$d/gc_idle_interval" "$2"
    write "$d/idle_interval" "$2"
    write "$d/discard_idle_interval" "$2"
    write "$d/gc_min_sleep_time" "$3"
    write "$d/gc_max_sleep_time" "$4"
    write "$d/gc_no_gc_sleep_time" "$5"
    write "$d/discard_granularity" "$6"
    write "$d/discard_urgent_util" "$7"
    write "$d/cp_interval" "$8"
    write "$d/iostat_enable" "$9"
  done
}

restore_f2fs() { # balanced = control arm: vendor/ROM values back
  for d in "$SYS"/fs/f2fs/*; do
    [ -d "$d" ] || continue
    disk=${d##*/}
    write "$d/gc_urgent" 0
    restore_node "$d/gc_idle" "f2fs_${disk}_gc_idle" 0
    restore_node "$d/gc_idle_interval" "f2fs_${disk}_gc_idle_interval" 5
    restore_node "$d/idle_interval" "f2fs_${disk}_idle_interval" 5
    restore_node "$d/discard_idle_interval" "f2fs_${disk}_discard_idle_interval" 5
    restore_node "$d/gc_min_sleep_time" "f2fs_${disk}_gc_min_sleep_time" 30
    restore_node "$d/gc_max_sleep_time" "f2fs_${disk}_gc_max_sleep_time" 60
    restore_node "$d/gc_no_gc_sleep_time" "f2fs_${disk}_gc_no_gc_sleep_time" 3000
    restore_node "$d/discard_granularity" "f2fs_${disk}_discard_granularity" 16
    restore_node "$d/discard_urgent_util" "f2fs_${disk}_discard_urgent_util" 80
    restore_node "$d/cp_interval" "f2fs_${disk}_cp_interval" 60
    restore_node "$d/iostat_enable" "f2fs_${disk}_iostat_enable" 1
  done
}

apply_standby() { # freeze_ms dirty_wb_cs dirty_expire_cs wq_power(Y/N)
  snapshot_node "$SYS/power/pm_freeze_timeout" pm_freeze_timeout
  snapshot_node "$PROC/sys/vm/dirty_writeback_centisecs" dirty_writeback
  snapshot_node "$PROC/sys/vm/dirty_expire_centisecs" dirty_expire
  write "$SYS/power/pm_freeze_timeout" "$1"
  write "$SYS/power/sync_on_suspend" 0
  write "$PROC/sys/vm/dirty_writeback_centisecs" "$2"
  write "$PROC/sys/vm/dirty_expire_centisecs" "$3"
  write "$SYS/module/workqueue/parameters/power_efficient" "$4"
}
restore_standby() {
  restore_node "$SYS/power/pm_freeze_timeout" pm_freeze_timeout 20000
  write "$SYS/power/sync_on_suspend" 0
  restore_node "$PROC/sys/vm/dirty_writeback_centisecs" dirty_writeback 500
  restore_node "$PROC/sys/vm/dirty_expire_centisecs" dirty_expire 3000
  write "$SYS/module/workqueue/parameters/power_efficient" Y
}

# Bounded urgent-GC one-shot: charging + cool + real debt only, always
# restores gc_urgent=0. Refuses if vold maintenance already owns gc_urgent.
GC_DISK=""
gc_cleanup() {
  [ -n "$GC_DISK" ] || return 0
  write "$GC_DISK/gc_urgent" 0
  write "$GC_DISK/gc_urgent_sleep_time" 500
  GC_DISK=""
}
maintenance() {
  hot=$(hottest_mc)
  if [ "$hot" -gt 60000 ]; then
    log "refusing maintenance: hottest zone ${hot}mC > 60C"; return 1
  fi
  if [ "${APHELION_FORCE_GC:-0}" != 1 ]; then
    charging=0
    for ps in "$SYS"/class/power_supply/*/status; do
      case "$(readf "$ps")" in Charging|Full) charging=1 ;; esac
    done
    [ "$charging" = 1 ] || { log "refusing maintenance: not charging (APHELION_FORCE_GC=1 to override)"; return 1; }
  fi
  for d in "$SYS"/fs/f2fs/*; do
    [ -d "$d" ] && [ -e "$d/gc_urgent" ] || continue
    cur=$(readf "$d/gc_urgent")
    if [ "$cur" != 0 ]; then
      log "skip $d: gc_urgent=$cur already owned (vold?)"; continue
    fi
    dirty=$(readf "$d/dirty_segments"); case "$dirty" in ''|*[!0-9]*) dirty=0 ;; esac
    if [ "$dirty" -le 100 ]; then
      log "skip $d: dirty_segments=$dirty <= 100, no debt worth collecting"; continue
    fi
    GC_DISK="$d"
    trap 'gc_cleanup; exit 130' INT TERM
    log "maintenance $d dirty_segments=$dirty gc_urgent=3 sleep=100ms"
    write "$d/gc_urgent_sleep_time" 100
    write "$d/gc_urgent" 3
    waited=0; max="${APHELION_GC_MAX_SEC:-600}"
    while [ "$waited" -lt "$max" ]; do
      sleep 10; waited=$((waited + 10))
      dirty=$(readf "$d/dirty_segments"); case "$dirty" in ''|*[!0-9]*) dirty=0 ;; esac
      [ "$dirty" -le 100 ] && break
    done
    log "maintenance $d done dirty_segments=$dirty waited=${waited}s"
    gc_cleanup
    trap - INT TERM
  done
}

apply() {
  profile="$1"
  case "$profile" in
    battery|2)
      apply_sched 384 1
      apply_cpu schedutil 20000 1000 70 10
      apply_gpu 60 10
      apply_io "kyber mq-deadline bfq none"
      apply_f2fs 3 10 100 1000 10000 16 90 120 0
      apply_standby 5000 1500 6000 Y
      refresh=90 ;;
    balanced|0)
      apply_sched 512 2
      apply_cpu schedutil 500 20000 100 10
      apply_gpu 100 10
      apply_io "bfq kyber mq-deadline none"
      restore_f2fs
      restore_standby
      refresh=120 ;;
    performance|1)
      apply_sched 768 4
      apply_cpu schedutil 0 20000 100 30
      apply_gpu 100 30
      apply_io "adios mq-deadline none bfq"
      apply_f2fs 0 15 100 1000 10000 64 95 60 0
      apply_standby 20000 500 3000 N
      refresh=120 ;;
    gaming|3)
      hot=$(hottest_mc)
      if [ "$hot" -gt 75000 ]; then
        log "refusing gaming: hottest zone ${hot}mC > 75C, thermal guard"
        return 1
      fi
      # Higher floors only. Thermal trips/throttling untouched.
      apply_sched 896 4
      apply_cpu schedutil 0 50000 100 50
      apply_gpu 100 50
      apply_io "adios none mq-deadline"
      apply_f2fs 0 30 200 2000 30000 64 95 120 0
      apply_standby 20000 500 3000 N
      refresh=120 ;;
    *) log "usage: $0 battery|balanced|performance|gaming|maintenance|status|cycle"; return 2 ;;
  esac
  if [ "$DRY" != 1 ] && command -v settings >/dev/null 2>&1; then
    settings put system peak_refresh_rate "$refresh" 2>/dev/null
    settings put system min_refresh_rate "$refresh" 2>/dev/null
  fi
  if [ "$DRY" != 1 ]; then
    mkdir -p "$STATE_DIR" 2>/dev/null
    echo "$profile" > "$STATE_DIR/profile" 2>/dev/null
    command -v setprop >/dev/null 2>&1 && case "$profile" in balanced|0) spec=0;; performance|1) spec=1;; battery|2) spec=2;; gaming|3) spec=3;; *) spec=0;; esac
    setprop persist.spectrum.profile "$spec"
  fi
  log "profile=$profile refresh=${refresh}Hz hottest=$(hottest_mc)mC"
}

status() {
  echo "saved: $(readf "$STATE_DIR/profile")"
  echo "hottest_mc: $(hottest_mc)"
  for p in "$SYS"/devices/system/cpu/cpufreq/policy*; do
    [ -d "$p" ] || continue
    echo "$p gov=$(readf "$p/scaling_governor") min=$(readf "$p/scaling_min_freq") max=$(readf "$p/scaling_max_freq") cur=$(readf "$p/scaling_cur_freq")"
  done
}

case "${1:-status}" in
  status) status ;;
  maintenance|gc) maintenance ;;
  cycle)
    cur=$(readf "$STATE_DIR/profile")
    case "$cur" in
      balanced) apply performance ;; performance) apply gaming ;;
      gaming) apply battery ;; *) apply balanced ;;
    esac ;;
  *) apply "$1" ;;
esac
