#!/system/bin/sh
# Magisk boot script for screen power management with manual (physical button) override support
# Place in /data/adb/service.d/screen_manager.sh

# Wait for accurate time (year > 2000)
while true; do
    YEAR=$(date +%Y)
    if [ "$YEAR" -gt 2000 ]; then
        break
    fi
    sleep 60
done

LAST_PERIOD=""

# Main loop
while true; do
    # Get uptime in seconds
    UPTIME_SEC=$(cat /proc/uptime | cut -d' ' -f1 | cut -d'.' -f1)
    UPTIME_MIN=$((UPTIME_SEC / 60))
    
    # Get current hour (0-23)
    HOUR=$(date +%H)
    
    if [ "$UPTIME_MIN" -lt 30 ]; then
        sleep 60
        continue
    fi
    
    # Determine current period
    if [ "$HOUR" -ge 7 ] && [ "$HOUR" -le 21 ]; then
        CURRENT_PERIOD="DAY"
    else
        CURRENT_PERIOD="NIGHT"
    fi
    
    # Check if period has changed (crossing 7am or 9pm boundary)
    if [ "$CURRENT_PERIOD" != "$LAST_PERIOD" ] && [ -n "$LAST_PERIOD" ]; then
        # Period changed - apply scheduled state
        if [ "$CURRENT_PERIOD" = "DAY" ]; then
            input keyevent WAKEUP
        else
            input keyevent SLEEP
        fi
    fi
    
    LAST_PERIOD="$CURRENT_PERIOD"
    sleep 60
done