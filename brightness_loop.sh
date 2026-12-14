#!/system/bin/sh
# Brightness loop service for Magisk
# Place in /data/adb/service.d/brightness_loop.sh

BRIGHTNESS_SCRIPT="/data/local/bin/brightness.sh"

# Wait for boot to complete
sleep 60

# Wait for network time. There is no RTC: every boot starts at the firmware build date, so "year > 2000"
# is true at once; wait until the clock is at least a day past the build date instead.
BUILD=$(getprop ro.build.date.utc)
until [ "$(date +%s)" -gt $((BUILD + 86400)) ]; do sleep 10; done

# Main loop
while true; do
    "$BRIGHTNESS_SCRIPT"
    sleep 300
done