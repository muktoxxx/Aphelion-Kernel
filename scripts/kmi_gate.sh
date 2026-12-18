#!/bin/sh
# KMI gate (mukto, GPL-2.0): fail CI if config invariants that protect the
# frozen vendor-module KMI drift, or if built Module.symvers CRCs for KMI
# symbols differ from a stock baseline symvers passed as $1.
# Idea reimplemented from public same-SoC practice; no third-party code copied.
set -eu
CFG="${2:-arch/arm64/configs/aphelion_defconfig}"
fail=0
need() { grep -qx "$1" "$CFG" || { echo "KMI-GATE missing: $1"; fail=1; }; }
ban()  { grep -qx "$1" "$CFG" && { echo "KMI-GATE forbidden: $1"; fail=1; } || true; }
need 'CONFIG_MODULES=y'
need 'CONFIG_MODVERSIONS=y'
need 'CONFIG_MODULE_SIG_SHA1=y'
need 'CONFIG_RANDSTRUCT_NONE=y'
need 'CONFIG_DEBUG_INFO_BTF=y'
need 'CONFIG_LTO_CLANG_THIN=y'
need 'CONFIG_ZRAM_DEF_COMP="lz4"'
need 'CONFIG_LRU_GEN_ENABLED=y'
need 'CONFIG_SCHED_BORE=y'
need 'CONFIG_MQ_IOSCHED_ADIOS=y'
need 'CONFIG_RCU_LAZY=y'
need 'CONFIG_WQ_POWER_EFFICIENT_DEFAULT=y'
need 'CONFIG_SCHED_DEBUG=y' # baseline v1.8.0 CRCs were generated with it; toggling resizes sched state
ban  'CONFIG_SLUB_DEBUG=y'
ban  'CONFIG_ZERO_CALL_USED_REGS=y'
if [ "${1:-}" ] && [ -f "$1" ] && [ -f Module.symvers ]; then
  # Compare CRC+symbol for symbols present in both; report drift count.
  awk 'NR==FNR{c[$2]=$1;next} ($2 in c) && c[$2]!=$1{d++} END{print "KMI-GATE crc_drift="d+0; exit (d>0)}' "$1" Module.symvers || fail=1
fi
[ "$fail" = 0 ] && echo "KMI-GATE ok"
exit "$fail"
