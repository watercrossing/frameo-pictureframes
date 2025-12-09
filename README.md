# Self-Hosted Digital Photo Frame System

Complete setup for converting Frameo digital photo frames into secure, self-hosted slideshow displays with remote management via WireGuard.

## Motivation

Rather than rely on a cloud provider with a freemium model, I decided to create the infrastructure for entirely self-hosted picture frames. 

The system works as follows: From our phones, we can share pictures (via an HTTP Shortcuts automation) to a Nextcloud folder. A script on the server automatically resizes the images and sends them via FTP to the Frameo devices, where the Slideshow app displays them. We can review and manage the pictures from Nextcloud, and any changes are reflected on the frames within minutes.

The FTP connection, ADB TCP access, and Slideshow web configuration are all only accessible over WireGuard, allowing secure remote administration wherever the devices are connected. USB-based ADB access remains enabled for last-resort troubleshooting.

## Reflection

It works brilliantly, but it was a substantial time investment!

**Challenges:**
- The screens don't have a brightness sensor, so we control screen brightness via a sun-elevation-based script
- No presence detection (a PIR sensor would be perfect, but could be integrated via the Slideshow app's MQTT shell command feature and Home Assistant)
- My solution: screens turn on at 7am and turn off at 10pm
- The screens have a physical button that triggers backlight on/off

**Hardware Notes:**
While the screen I chose is more premium (1920x1200 resolution vs. 720p on most other Frameo devices), the edge-lit IPS panel won't win any awards. Cheap Android tablets have much better screens (and brightness sensors), but they don't fit as well in a living room setting.

**This repo is NOT a tutorial, but my notes on what I have done. Please adjust to your liking!**

## Repository Contents

- **README.md** (this file): Base system setup (disable Frameo, install Slideshow/WireGuard/Magisk, firewall lockdown)
- **[modify-slideshow-app.md](modify-slideshow-app.md)**: Instructions for patching Slideshow APK to disable swipe-from-left drawer
- **[nextcloud-to-frameo.py](nextcloud-to-frameo.py)**: Python script that syncs photos from Nextcloud to frames via FTP
- **[shortcuts.json](shortcuts.json)**: HTTP Shortcuts configuration for Android (import and set paths) - enables one-click sharing from Android share dialog to Nextcloud public file drop
- **brightness.sh**: Brightness control based on sun elevation
- **brightness_loop.sh**: Boot service that runs brightness control continuously
- **screen_manager.sh**: Scheduled screen on/off (7am-10pm)

## Device Information
- **Device**: Frameo-based digital photo frame (106K model identifier)
- **Android Version**: 11
- **Security Patch**: 2022-11-05
- **SoC**: Rockchip
- **Root Status**: Pre-rooted (adb shell gives root access)

## Prerequisites

### Hardware
- Frameo digital photo frame
- USB-A to USB-C cable (USB-C to USB-C may not work)
- Computer with ADB access (this guide uses macOS)

### Software
- ADB installed: `brew install android-platform-tools`
- [Magisk APK](https://github.com/topjohnwu/Magisk/releases) (v27.0 or later)
- [Slideshow APK](https://slideshow.digital/)
- [WireGuard APK](https://download.wireguard.com/android-client/)
- WireGuard server already configured

## System Architecture

The complete system consists of:
1. **Frameo devices** running Slideshow app (this setup guide)
2. **Nextcloud server** for photo management and review
3. **Sync scripts** that resize and FTP photos to devices
4. **WireGuard VPN** for secure remote access
5. **Phone automation** (HTTP Shortcuts) for one-click photo sharing

## What This Guide Covers

This document covers the base device setup:
1. Disable OTA updates to preserve root access
2. Install Magisk for persistent boot scripts and tooling
3. Disable the Frameo app
4. Install and configure the Slideshow app
5. Install WireGuard for secure remote access
6. Lock down the device with firewall rules
7. Install screen management and brightness control scripts
8. Configure everything to persist across reboots

## Step 1: Initial Setup and ADB Access

### Enable ADB on the Frameo Device

Before you can connect via ADB, you need to enable it on the device:

1. Power on the Frameo device and run through the initial setup
2. Don't bother connecting to WiFi during setup - skip it
3. Once at the main screen, go to Settings
4. Enable the "Beta Program" option
5. This reveals ADB access

### Connect and Verify ADB Access

```bash
# On your Mac terminal
adb devices

# Connect to the device (opens root shell by default)
adb shell

# Verify root (should return root prompt #)
# Check Android version
getprop ro.build.version.release
```

**Note**: All commands in this guide assume you're in an `adb shell` session running as root. Keep a terminal tab open with `adb shell` for the entire process.

## Step 2: Disable OTA Updates

**Important**: Do this first to prevent firmware updates that could remove root access.

```bash
# Find update packages
pm list packages | grep -i update
pm list packages | grep -i ota

# Disable update services (adjust package names if different)
pm disable-user --user 0 android.rockchip.update.service
pm disable-user --user 0 com.adups.fota

# Verify they're disabled
pm list packages -d
```

**Note**: The system uses dm-verity making `/etc/hosts` read-only, so blocking via package manager is the best approach.

## Step 3: Disable Frameo

```bash
# Disable Frameo (keeps APK on system but prevents it from running)
pm disable-user --user 0 net.frameo.frame

# Verify it's disabled
pm list packages -d | grep frameo
```

**Note**: Frameo is located at `/system/priv-app/Frameo.apk` but cannot be fully removed due to dm-verity. Disabling it is sufficient.

### Break Out of Frameo Boot Screen

After disabling Frameo, the device may be stuck showing the Frameo boot screen. Other apps (Settings, WireGuard, etc.) will start but appear behind this stuck screen. To break through:

```bash
# Open a browser intent - this forces the screen to foreground
am start -a android.intent.action.VIEW -d "http://google.com"
```

This will snap you out of the bootloader screen and allow you to interact with the system normally.

## Step 4: Connect to WiFi

If not already connected:

```bash
svc wifi enable
cmd wifi connect-network "YourSSID" wpa2 "YourPassword"

# Verify connection
ip addr show wlan0
```

## Step 5: Enable ADB over TCP

Enable ADB over network (port 5555) for remote access via WireGuard:

```bash
# Enable ADB over TCP on port 5555 (persists across reboots)
setprop persist.adb.tcp.port 5555

# DO NOT restart adbd while connected via USB - it will kill your connection!
# Instead, reboot to apply the change
exit
adb reboot

# After reboot, reconnect via USB
adb shell

# Verify it's listening
netstat -tulpn | grep 5555
```

**Warning**: Never run `stop adbd` or `start adbd` while connected via USB ADB - it will disconnect you and could lock you out. Always reboot instead to apply ADB TCP settings.

## Step 6: Install Magisk for Boot Scripts

Magisk provides a reliable way to run scripts on boot and includes useful tools like busybox (with vi, sh, etc.).

### Install Magisk

```bash
# From Mac terminal (not inside adb shell)
# Download Magisk APK from https://github.com/topjohnwu/Magisk/releases
# Version 27.0 or later recommended
adb install Magisk-v27.0.apk

# Back in adb shell, launch Magisk
am start -n com.topjohnwu.magisk/.ui.MainActivity
```

### Flash Magisk (Direct Install)

1. Open the Magisk app on the device
2. Tap "Install" next to Magisk
3. Select "Direct Install (Recommended)"
4. Wait for installation to complete
5. Reboot when prompted

```bash
# After installation, reboot
exit  # Exit adb shell
adb reboot

# Reconnect after reboot
adb shell
```

### Verify Magisk Installation

```bash
# Check Magisk directories exist
ls -la /data/adb/service.d/
ls -la /data/adb/post-fs-data.d/

# Verify busybox is available
which busybox
busybox --help
```

### Re-enabling Frameo (if needed)
```bash
pm enable net.frameo.frame
# or
pm install-existing net.frameo.frame
```

## Step 7: Install Slideshow

```bash
# From Mac terminal (not inside adb shell)
adb install /path/to/slideshow-android-4.11.5.apk

# Back in adb shell, verify installation
pm list packages | grep slideshow
# Should return: package:sk.mimac.slideshow
```

**Important**: The package name is `sk.mimac.slideshow`, NOT `digital.slideshow`!

### Launch Slideshow

```bash
am start -n sk.mimac.slideshow/.StartupActivity
```

### Set as Default Launcher

Once Slideshow is running, use its built-in settings to set it as the default home/launcher application. This ensures it starts automatically on boot.

### Grant Root Access to Slideshow

After installing Magisk, Slideshow will need root permission to bind to ports 80 and 443.

When Slideshow starts and attempts to bind to privileged ports, Magisk will show a permission dialog. Tap "Grant" and check "Remember choice".

## Step 8: Install and Configure WireGuard

### Install WireGuard App

```bash
# From Mac terminal
# Download WireGuard APK from https://download.wireguard.com/android-client/
adb install wireguard-android-*.apk
```

### Grant VPN Permission

```bash
# Grant VPN permission to WireGuard
appops set com.wireguard.android ACTIVATE_VPN allow

# Verify
appops get com.wireguard.android ACTIVATE_VPN
```

### Create WireGuard Configuration

On your Mac, create a WireGuard config file for the frame. For multiple devices, use sequential IP addresses (192.168.92.21, .22, .23, etc.):

```bash
# Generate keys
wg genkey | tee frame_private.key | wg pubkey > frame_public.key

# Create config file (frame-wg.conf)
```

Example configuration for first device:
```ini
[Interface]
PrivateKey = <content of frame_private.key>
Address = 192.168.92.21/32
DNS = 1.1.1.1

[Peer]
PublicKey = <your WireGuard server public key>
Endpoint = your-server.com:51820
AllowedIPs = 192.168.22.0/24, 192.168.32.0/24, 192.168.92.0/24
PersistentKeepalive = 25
```

**Note**: 
- Use `/32` for the Address (single host)
- Increment the last octet for additional devices (.21, .22, .23, etc.)
- AllowedIPs should include all networks you need to access
- **On OpenWrt**: After adding new peer configuration, restart the WireGuard interface for changes to apply

### Import Configuration

```bash
# Push config to device
adb push frame-wg.conf /sdcard/

# Launch WireGuard to import
am start -n com.wireguard.android/.activity.MainActivity
```

Use the WireGuard app interface to import the configuration from `/sdcard/frame-wg.conf`.

### Fix File Permissions (if needed)

If you get permission errors:

```bash
# Fix permissions on the config file
chown $(stat -c '%u:%g' /data/data/com.wireguard.android) /data/data/com.wireguard.android/files/frame-wg.conf
chmod 600 /data/data/com.wireguard.android/files/frame-wg.conf
```

### Enable Always-On VPN

```bash
# Set WireGuard as always-on VPN
settings put secure always_on_vpn_app com.wireguard.android
settings put secure always_on_vpn_lockdown 1

# Verify
settings get secure always_on_vpn_app
# Should return: com.wireguard.android
```

This ensures WireGuard automatically connects on boot.

## Step 9: Create Firewall Lockdown Script

Create a boot script that blocks all incoming connections on WiFi while allowing access through WireGuard.

### Create the Lockdown Script

```bash
cat > /data/adb/service.d/lockdown.sh << 'EOF'
#!/system/bin/sh

MODDIR=/data/adb
LOG=$MODDIR/lockdown.log

echo "=== Lockdown started at $(date) ===" > $LOG

# Wait for boot to complete
while [ "$(getprop sys.boot_completed)" != "1" ]; do
    sleep 1
done

echo "Boot completed, waiting for network..." >> $LOG
sleep 20

# Apply firewall rules - block all incoming on wlan0
# Rules are inserted in reverse order since -I inserts at the top
echo "Applying firewall rules..." >> $LOG
iptables -I INPUT -i wlan0 -j DROP
iptables -I INPUT -i wlan0 -m state --state ESTABLISHED,RELATED -j ACCEPT
iptables -I INPUT -i tun0 -j ACCEPT
iptables -I INPUT -i lo -j ACCEPT

echo "=== Lockdown complete at $(date) ===" >> $LOG
iptables -L INPUT -n -v | head -20 >> $LOG
EOF

chmod +x /data/adb/service.d/lockdown.sh
```

**Important**: Rules must be inserted in reverse order because `iptables -I` inserts at the top of the chain.

### Test the Script

```bash
# Run it manually to test
/data/adb/service.d/lockdown.sh &

# Wait a moment, then check the log
sleep 25
cat /data/adb/lockdown.log

# Verify firewall rules
iptables -L INPUT -n -v | head -20
```

### Verify Lockdown

```bash
# From your Mac, test access over local WiFi (should fail)
curl http://192.168.x.x  # Use frame's local IP
# Should timeout

# Test access over WireGuard (should work)
curl http://192.168.92.21
# Should get Slideshow's web interface

# Test ADB over WireGuard
adb connect 192.168.92.21:5555
# Should connect successfully
```

## Step 10: Final Configuration

### Set Screen Timeout to Never

```bash
# Set screen to never turn off (max value: 2147483647)
settings put system screen_off_timeout 2147483647
```

### Transfer Management Scripts

Transfer the screen management and brightness control scripts included in this repository:

```bash
# From Mac terminal, create local bin directory
adb shell mkdir -p /data/local/bin

# Push boot service scripts (will run automatically on boot via Magisk)
adb push screen_manager.sh /data/adb/service.d/screen_manager.sh
adb push brightness_loop.sh /data/adb/service.d/brightness_loop.sh

# Push utility scripts
adb push brightness.sh /data/local/bin/brightness.sh

# Make them executable
adb shell chmod +x /data/adb/service.d/screen_manager.sh
adb shell chmod +x /data/adb/service.d/brightness_loop.sh
adb shell chmod +x /data/local/bin/brightness.sh
```

**Script Functions:**
- **`screen_manager.sh`**: Automatically turns screen on at 7am, off at 10pm
- **`brightness_loop.sh`**: Boot service that continuously adjusts brightness
- **`brightness.sh`**: Calculates and sets brightness based on sun elevation

**Note**: Scripts in `/data/adb/service.d/` are executed automatically by Magisk on boot.

### Verify Complete Setup

```bash
# Check disabled packages
pm list packages -d

# Should include:
# - com.adups.fota (OTA updater)
# - android.rockchip.update.service (Rockchip updater)
# - net.frameo.frame (Frameo app)

# Check WireGuard is always-on
settings get secure always_on_vpn_app
# Should return: com.wireguard.android

# Check Magisk boot script exists
ls -la /data/adb/service.d/lockdown.sh

# Exit adb shell and reboot
exit
adb reboot

# After reboot, reconnect and verify everything started correctly
adb shell
cat /data/adb/lockdown.log
```

## Useful Commands

### Screen Control

```bash
# Wake screen
input keyevent KEYCODE_WAKEUP

# Sleep screen
input keyevent KEYCODE_SLEEP

# Keep screen awake (prevent sleep)
svc power stayon true

# Allow screen to sleep normally
svc power stayon false

# Simulate home button
input keyevent KEYCODE_HOME

# Simulate back button
input keyevent KEYCODE_BACK
```

### Navigation

```bash
# Open Settings
am start -a android.settings.SETTINGS

# Open WiFi Settings
am start -a android.settings.WIFI_SETTINGS

# Launch Slideshow
am start -n sk.mimac.slideshow/.StartupActivity

# Break out of stuck screens (forces browser to foreground)
am start -a android.intent.action.VIEW -d "http://google.com"
```

### Debugging

```bash
# See current foreground activity
dumpsys activity activities | grep -i "mResumedActivity"

# List all installed packages
pm list packages

# List disabled packages
pm list packages -d

# Check firewall rules
iptables -L INPUT -n -v

# View all iptables rules
iptables-save

# Check WireGuard status
wg show

# View boot script log
cat /data/adb/lockdown.log
```

## Security Summary

After completing this guide, your device will have:

1. **OTA updates disabled** - Prevents firmware updates that could remove root
2. **Magisk installed** - Provides boot script support and useful tools (busybox)
3. **Frameo disabled** - Original app no longer runs
4. **Slideshow as launcher** - Starts automatically on boot
5. **WireGuard always-on** - Secure VPN connection maintained at all times
6. **Firewall lockdown** - All incoming connections blocked on WiFi
7. **Remote access via WireGuard** - Full access to all services (HTTP, ADB) through secure tunnel
8. **Persistent configuration** - Magisk ensures firewall rules apply on every boot

### Network Access Policy

- **Local WiFi (wlan0)**: All incoming connections blocked except ESTABLISHED/RELATED
- **WireGuard (tun0)**: All incoming connections allowed
- **Localhost (lo)**: All connections allowed
- **Outbound**: All connections allowed (device can initiate connections normally)

### Services Accessible via WireGuard

- Slideshow web interface: `http://192.168.92.21` (redirects from port 80 to 8080)
- Slideshow HTTPS: `https://192.168.92.21` (redirects from port 443 to 8443)
- ADB: `adb connect 192.168.92.21:5555`
- FTP: Port 21 (redirects to 8021)

**Note**: For multiple devices, use sequential IPs (.21, .22, .23, etc.)

## Troubleshooting

### WireGuard Won't Connect

```bash
# Check VPN permission
appops get com.wireguard.android ACTIVATE_VPN

# Re-grant if needed
appops set com.wireguard.android ACTIVATE_VPN allow
```

### Can't Access Services Over WireGuard

```bash
# Check firewall rules
iptables -L INPUT -n -v

# Check if tun0 exists
ip link show tun0

# Check WireGuard is connected
wg show
```

### Slideshow Doesn't Have Root

Launch Slideshow and trigger a root request (it will try when binding to ports 80/443). Magisk will show a permission dialog - tap "Grant".

```bash
# Launch Slideshow
am start -n sk.mimac.slideshow/.StartupActivity

# Check Magisk policies
ls -la /data/adb/magisk.db
```

### Boot Script Not Running

```bash
# Check script exists and is executable
ls -la /data/adb/service.d/lockdown.sh

# Check log file
cat /data/adb/lockdown.log

# Verify Magisk is installed
which magisk
```

### Network Issues After Applying Firewall

```bash
# Remove all custom rules
iptables -D INPUT -i lo -j ACCEPT
iptables -D INPUT -i tun0 -j ACCEPT
iptables -D INPUT -i wlan0 -m state --state ESTABLISHED,RELATED -j ACCEPT
iptables -D INPUT -i wlan0 -j DROP

# Reapply in correct order (reverse for -I insert)
iptables -I INPUT -i wlan0 -j DROP
iptables -I INPUT -i wlan0 -m state --state ESTABLISHED,RELATED -j ACCEPT
iptables -I INPUT -i tun0 -j ACCEPT
iptables -I INPUT -i lo -j ACCEPT
```

## Package Information

### Key Package Names

- Slideshow: `sk.mimac.slideshow`
- WireGuard: `com.wireguard.android`
- Magisk: `com.topjohnwu.magisk`
- Frameo: `net.frameo.frame`
- Rockchip Update: `android.rockchip.update.service`
- ADUPS OTA: `com.adups.fota`

### Important Activities

- Slideshow launcher: `sk.mimac.slideshow/.StartupActivity`
- WireGuard main: `com.wireguard.android/.activity.MainActivity`
- Magisk main: `com.topjohnwu.magisk/.ui.MainActivity`

## Additional Notes

### Port Forwarding

Slideshow uses iptables NAT rules to redirect privileged ports:
- Port 80 → 8080
- Port 443 → 8443
- Port 21 → 8021

This allows the app to run without root privileges while still serving on standard ports.

### dm-verity and Read-Only System

Android 11 with dm-verity prevents remounting `/system` and `/vendor` as read-write. This means:
- Cannot modify files in `/system` or `/vendor`
- Cannot add custom init.rc files to system directories
- Must use Magisk's `/data/adb/service.d/` for boot scripts
- Package disabling via `pm disable-user` is the only way to disable system apps

### Why Magisk is Necessary

While the device comes pre-rooted, it doesn't have a built-in boot script system. Magisk provides:
- Reliable boot script execution via `/data/adb/service.d/`
- Proper root permission management
- Systemless modifications that survive reboots

## Future Maintenance

### Updating Slideshow

```bash
# Disable firewall temporarily if needed
iptables -F INPUT

# Install new version (from Mac)
exit
adb install -r slideshow-new-version.apk

# Reboot to restore firewall
adb reboot
```

### Changing WireGuard Configuration

```bash
# Edit config on device (using busybox vi from Magisk)
vi /data/data/com.wireguard.android/files/frame-wg.conf

# Or push new config from Mac
exit
adb push new-config.conf /sdcard/
# Then import via WireGuard app
```

### Adding Additional Devices

Repeat this entire process for each device, using different WireGuard IP addresses:
- First device: 192.168.92.21
- Second device: 192.168.92.22
- Third device: 192.168.92.23
- etc.

## Related Components

### Content Sync Script

See **[nextcloud-to-frameo.py](nextcloud-to-frameo.py)** - a Python script that monitors a Nextcloud folder, resizes images, and syncs them to the Frameo devices via FTP. Run this on your server to keep frames automatically updated.

### Slideshow APK Modifications

See **[modify-slideshow-app.md](modify-slideshow-app.md)** - instructions for patching the Slideshow APK to disable the swipe-from-left drawer that provides system access. This prevents accidental access to Android settings.

### Android Photo Sharing Setup

The **[shortcuts.json](shortcuts.json)** file can be imported into the Android HTTP Shortcuts app to enable one-click photo sharing from your phone to Nextcloud.

**Setup:**
1. Install [HTTP Shortcuts](https://http-shortcuts.rmy.ch/) from F-Droid or Play Store
2. Import `shortcuts.json` into the app
3. Edit the shortcut and update the Nextcloud public file drop URL and path
4. The shortcut will appear in your Android share dialog
5. Select one or multiple photos and share to the shortcut
6. Photos are uploaded to Nextcloud, then synced to frames via `nextcloud-to-frameo.py`

This completes the workflow: Phone → Nextcloud → Frames

---

## Acknowledgments

All scripts and markdown documents in this repository were created with the assistance of Claude Sonnet 4.5.

---

**Document Version**: 1.3  
**Last Updated**: November 2025  
**Tested On**: Frameo 106K, Android 11, Rockchip SoC