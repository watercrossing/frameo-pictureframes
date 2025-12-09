#!/system/bin/sh
# Solar-based brightness controller
# Approximates sun position and scales brightness accordingly

# === CONFIGURATION ===
MIN_BRIGHTNESS=120
MAX_BRIGHTNESS=255
LATITUDE=52

# Elevation thresholds for interpolation (degrees)
# Below LOW_SUN: minimum brightness
# Above HIGH_SUN: maximum brightness
LOW_SUN=-6    # Civil twilight
HIGH_SUN=15   # Sun well above horizon

# === PARSE ARGUMENTS ===
VERBOSE=0
while getopts "v" opt; do
    case $opt in
        v) VERBOSE=1 ;;
    esac
done

# === MAIN SCRIPT ===
brightness=$(awk -v lat="$LATITUDE" \
    -v verbose="$VERBOSE" \
    -v min_br="$MIN_BRIGHTNESS" \
    -v max_br="$MAX_BRIGHTNESS" \
    -v low_sun="$LOW_SUN" \
    -v high_sun="$HIGH_SUN" \
'BEGIN {
    pi = 3.14159265359
    deg2rad = pi / 180
    rad2deg = 180 / pi
    
    # Get current date/time
    "date +%j" | getline doy        # Day of year (1-365)
    "date +%H" | getline hour
    "date +%M" | getline minute
    "date +%S" | getline second
    
    decimal_hour = hour + minute/60 + second/3600
    
    # Solar declination (angle of sun relative to equator)
    # Ranges from -23.45° (winter) to +23.45° (summer)
    declination = -23.45 * cos(deg2rad * 360 * (doy + 10) / 365)
    
    # Hour angle (sun position in daily rotation)
    # 0° at solar noon, 15° per hour
    hour_angle = 15 * (decimal_hour - 12)
    
    # Solar elevation angle
    lat_rad = lat * deg2rad
    decl_rad = declination * deg2rad
    ha_rad = hour_angle * deg2rad
    
    sin_elevation = sin(lat_rad) * sin(decl_rad) + \
                    cos(lat_rad) * cos(decl_rad) * cos(ha_rad)
    
    # asin implementation using atan2 (more portable)
    # asin(x) = atan2(x, sqrt(1 - x^2))
    if (sin_elevation >= 1) {
        elevation = 90
    } else if (sin_elevation <= -1) {
        elevation = -90
    } else {
        elevation = atan2(sin_elevation, sqrt(1 - sin_elevation * sin_elevation)) * rad2deg
    }
    
    # Interpolate brightness based on elevation
    if (elevation <= low_sun) {
        brightness = min_br
    } else if (elevation >= high_sun) {
        brightness = max_br
    } else {
        # Linear interpolation between low_sun and high_sun
        ratio = (elevation - low_sun) / (high_sun - low_sun)
        brightness = min_br + ratio * (max_br - min_br)
    }
    
    # Round to integer
    brightness = int(brightness + 0.5)
    
    # Debug output (only with -v flag)
    if (verbose) {
        printf "Day: %d, Time: %.2f, Declination: %.1f°, Elevation: %.1f° -> Brightness: %d\n", \
               doy, decimal_hour, declination, elevation, brightness > "/dev/stderr"
    }
    
    # Output brightness value
    print brightness
}')

# Apply brightness
settings put system screen_brightness "$brightness"

if [ "$VERBOSE" -eq 1 ]; then
    echo "Set screen_brightness to $brightness"
fi