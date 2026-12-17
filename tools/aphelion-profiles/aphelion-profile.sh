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

apply() {
  profile="$1"
  case "$profile" in
    battery|2)
      apply_sched 384 1
      apply_cpu schedutil 20000 1000 70 10
      apply_gpu 60 10
      apply_io "kyber mq-deadline bfq none"
      refresh=90 ;;
    balanced|0)
      apply_sched 512 2
      apply_cpu schedutil 500 20000 100 10
      apply_gpu 100 10
      apply_io "bfq kyber mq-deadline none"
      refresh=120 ;;
    performance|1)
      apply_sched 768 4
      apply_cpu schedutil 0 20000 100 30
      apply_gpu 100 30
      apply_io "adios mq-deadline none bfq"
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
      refresh=120 ;;
    *) log "usage: $0 battery|balanced|performance|gaming|status|cycle"; return 2 ;;
  esac
  if [ "$DRY" != 1 ] && command -v settings >/dev/null 2>&1; then
    settings put system peak_refresh_rate "$refresh" 2>/dev/null
    settings put system min_refresh_rate "$refresh" 2>/dev/null
  fi
  if [ "$DRY" != 1 ]; then
    mkdir -p "$STATE_DIR" 2>/dev/null
    echo "$profile" > "$STATE_DIR/profile" 2>/dev/null
    command -v setprop >/dev/null 2>&1 && setprop persist.spectrum.profile "$profile"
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
  cycle)
    cur=$(readf "$STATE_DIR/profile")
    case "$cur" in
      balanced) apply performance ;; performance) apply gaming ;;
      gaming) apply battery ;; *) apply balanced ;;
    esac ;;
  *) apply "$1" ;;
esac
