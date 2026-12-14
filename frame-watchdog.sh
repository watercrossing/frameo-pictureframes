#!/system/bin/sh
# Magisk service.d script: keep the WireGuard tunnel up on a Frameo frame, and log why it went down.
#
# Why this exists (all seen on Frameo 106K, Android 11, RK3326):
# - The WireGuard app forgets a tunnel after one failed start: if the endpoint can't be resolved within ~10 s
#   of the always-on start at boot (router slower than the frame after a power cut, or wifi without internet),
#   it saves "no tunnels running" and every later boot restores nothing. A literal IP endpoint avoids that
#   case; this script recovers from it and from anything else.
# - Rockchip's ro.mem_optimise.enable force-stops any app leaving the foreground unless it is listed in
#   /system/etc/lowmem_package_filter.xml (WireGuard and Slideshow aren't), so opening WireGuard's screen and
#   going back to the slideshow kills the tunnel. The property is re-read on every switch; turn it off here.
# - Android marks an app that crashed repeatedly in the background as "bad" and refuses background starts of
#   it until it is opened in the foreground or the device reboots. Recovery therefore opens WireGuard's
#   activity rather than only broadcasting, and the last resort is a reboot.
#
# Needs WireGuard's "Allow remote control apps" setting on, for the SET_TUNNEL_UP broadcast.

PEER=${PEER:-192.168.92.1}        # an address that answers ping through the tunnel (the server's tunnel IP)
INTERVAL=60                       # seconds between checks
RECOVER_AT="3 10 20"              # consecutive failed checks after which to try reopening the tunnel
REBOOT_AT=30                      # consecutive failed checks after which to reboot...
REBOOT_MIN_UPTIME=10800           # ...but only if up this long, so at most one reboot every 3 h
LOG=/data/adb/frame-watchdog.log
WG=com.wireguard.android

log() {
  echo "$(date '+%F %T') up=$(cut -d. -f1 /proc/uptime)s $*" >> $LOG
  [ "$(stat -c %s $LOG 2>/dev/null || echo 0)" -gt 524288 ] && { tail -n 2000 $LOG > $LOG.tmp; mv $LOG.tmp $LOG; }
}

until [ "$(getprop sys.boot_completed)" = 1 ]; do sleep 2; done
magisk resetprop ro.mem_optimise.enable false
BUILD=$(getprop ro.build.date.utc)

conf=$(ls /data/data/$WG/files/*.conf 2>/dev/null | head -1)
tunnel=$(basename "$conf" .conf)
endpoint=$(sed -n 's/^Endpoint *= *\(.*\):[0-9]*$/\1/p' "$conf" | head -1)
log "start: tunnel=$tunnel endpoint=$endpoint peer=$PEER mem_optimise=$(getprop ro.mem_optimise.enable)"

fails=0
while true; do
  sleep $INTERVAL

  if ip link show tun0 >/dev/null 2>&1 && ping -c1 -W5 -I tun0 $PEER >/dev/null 2>&1; then
    [ $fails -gt 0 ] && log "tunnel back after $fails failed checks"
    fails=0; continue
  fi
  # Before network time has set the clock (no RTC: boot starts at the build date) the server rejects every
  # handshake as a replay, so a down tunnel is expected; don't count it.
  [ "$(date +%s)" -lt $((BUILD + 86400)) ] && continue
  # Only count it when the server is reachable outside the tunnel: no wifi or no internet is not ours to fix.
  if ! ping -c1 -W5 -I wlan0 "$endpoint" >/dev/null 2>&1; then
    [ $fails -gt 0 ] && log "endpoint $endpoint unreachable on wlan0; waiting"
    fails=0; continue
  fi

  fails=$((fails + 1))
  if [ $fails = 1 ]; then
    log "tunnel down: $(ip -br link show tun0 2>&1) clock=$(date +%s)"
    logcat -d -t 400 | grep -E 'WireGuard|GoBackend|process is bad|Background start|Force stopping' | tail -25 >> $LOG
  fi
  for n in $RECOVER_AT; do
    [ $fails = $n ] || continue
    log "recovering (check $fails): opening WireGuard and setting $tunnel up"
    am start -n $WG/.activity.MainActivity >/dev/null 2>&1
    sleep 4
    am broadcast -a $WG.action.SET_TUNNEL_UP -e tunnel "$tunnel" -n $WG/.model.TunnelManager\$IntentReceiver >/dev/null 2>&1
    sleep 6
    am start -a android.intent.action.MAIN -c android.intent.category.HOME >/dev/null 2>&1
  done
  if [ $fails -ge $REBOOT_AT ] && [ "$(cut -d. -f1 /proc/uptime)" -ge $REBOOT_MIN_UPTIME ]; then
    log "rebooting after $fails failed checks"
    sync; reboot
  fi
done
