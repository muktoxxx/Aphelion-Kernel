#!/system/bin/sh
# KernelSU action button: cycle balanced -> performance -> gaming -> battery.
MODDIR=${0%/*}
sh "$MODDIR/aphelion-profile.sh" cycle
sh "$MODDIR/aphelion-profile.sh" status
