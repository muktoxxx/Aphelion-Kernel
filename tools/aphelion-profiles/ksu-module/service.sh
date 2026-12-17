#!/system/bin/sh
# Re-apply saved profile after boot (default balanced).
MODDIR=${0%/*}
while [ "$(getprop sys.boot_completed)" != "1" ]; do sleep 2; done
sleep 5
PROFILE=$(cat /data/adb/aphelion/profile 2>/dev/null)
[ -z "$PROFILE" ] && PROFILE=balanced
sh "$MODDIR/aphelion-profile.sh" "$PROFILE" >> /data/adb/aphelion/profile.log 2>&1
