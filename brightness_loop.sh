#!/system/bin/sh
# Brightness loop service for Magisk
# Place in /data/adb/service.d/brightness_loop.sh

BRIGHTNESS_SCRIPT="/data/local/bin/brightness.sh"

# Wait for boot to complete
sleep 60

# Wait for accurate time (device starts at 1970)
echo "Waiting for accurate time..."
while true; do
    year=$(date +%Y)
    if [ "$year" -gt 2000 ]; then
        echo "Time synchronized: $(date)"
        break
    fi
    sleep 10
done

# Main loop
while true; do
    "$BRIGHTNESS_SCRIPT"
    sleep 300
done