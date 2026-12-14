# Modifying Android APK - Slideshow App Kiosk Mode

## Goal
Disable the left drawer in a slideshow app to prevent users from accessing Android settings and other apps, while keeping the right drawer functional for slideshow controls. This creates a kiosk-style environment where users can only interact with the slideshow itself.

## Solution
Lock the left drawer (Android settings/app launcher) while keeping the right drawer (media controls) functional.

## Since 4.13: scripted, in a container (December 2026)

```bash
slideshow-mod/build.sh slideshow-android-4.13.2.apk slideshow-android-4.13.2-frameo.apk
```

[`slideshow-mod/build.sh`](slideshow-mod/build.sh) decompiles with apktool, runs [`patch_slideshow.py`](slideshow-mod/patch_slideshow.py), rebuilds, zipaligns and signs.
All the Java tooling (apktool 3.x, uber-apk-signer) runs in a throwaway `eclipse-temurin:21-jre` container with no network, so the host needs only Docker and Python; the jars go in `.local/tools/` (or point `TOOLS` elsewhere).
It signs with a keystore it creates on first use (default `~/.config/frameo/slideshow.jks`) — **keep it**, or the next update can't be installed over this one without losing Slideshow's configuration.

What changed in 4.13, and what the patch does about it:

- The app is now **obfuscated**: `DisplayHelperImpl`'s drawer field is just `d`, so the old hand edit below no longer applies as written. `initializeViews()`, `toggleLeftDrawer()` and `DrawerLayout.setDrawerLockMode(II)V` kept their names, and the patch hooks those.
- Locking the drawer only stops **swipes**. A **long press** on the screen (`TouchListener.onLongClick`), the menu/enter keys and the API all call `toggleLeftDrawer()`, which opens it regardless of the lock. The patch makes that method return at once.
- The lock call uses two **fresh registers** (`.locals` + 2) rather than reusing ones that may be live.
- After installing, Slideshow's home activity is disabled until enabled: `pm enable sk.mimac.slideshow/.LauncherActivity`, then `cmd role add-role-holder android.app.role.HOME sk.mimac.slideshow 0`.

The manual walkthrough below is how it was done for 4.11.

## Tools Used
- **jadx-gui**: Decompile APK to readable Java code for analysis
- **apktool**: Decompile to smali bytecode for editing
- **uber-apk-signer**: Re-sign modified APK

## Installation (macOS)
```bash
brew install apktool
brew install openjdk
# Download uber-apk-signer from GitHub releases
```

## Process

### 1. Analyze with jadx-gui
```bash
# Open APK in jadx-gui to browse decompiled Java code
# Search for "Settings.ACTION_" to find relevant classes
# Located: DrawerItemClickListener and DisplayHelperImpl
```

### 2. Decompile with apktool
```bash
apktool d your-app.apk -o app-decompiled
```

### 3. Edit Smali Code
File: `app-decompiled/smali/sk/mimac/slideshow/display/DisplayHelperImpl.smali`

Found the `initializeViews` method where drawer is initialized. Added code to lock the left drawer (gravity: 8388611):

```smali
iget-object v0, p0, Lsk/mimac/slideshow/display/DisplayHelperImpl;->drawerLayout:Landroidx/drawerlayout/widget/DrawerLayout;
const/4 v1, 0x1
const v2, 0x800003
invoke-virtual {v0, v1, v2}, Landroidx/drawerlayout/widget/DrawerLayout;->setDrawerLockMode(II)V
```

This calls: `drawerLayout.setDrawerLockMode(LOCK_MODE_LOCKED_CLOSED, GravityCompat.START)`

### 4. Recompile
```bash
apktool b app-decompiled -o slideshow-modified.apk
```

### 5. Sign APK
```bash
java -jar uber-apk-signer.jar --apks slideshow-modified.apk
```

### 6. Install
```bash
# Uninstall original (signature mismatch)
adb uninstall sk.mimac.slideshow

# Delete backups to force initial setup (needed to set as home app)
adb shell rm -rf /sdcard/slideshow

# Install modified version
adb install slideshow-modified.apk
```

## Result
- Left drawer disabled (users can't access Android settings/other apps)
- Right drawer remains functional (slideshow controls available)
- App data lost due to different signature
- Initial setup runs again (opportunity to set as home/launcher app for kiosk mode)

## Notes
- Modified APKs are for **personal use only**
- Different signature means you can't update from Play Store
- Keep backup of modified APK for reinstallation