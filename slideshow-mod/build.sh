#!/usr/bin/env bash
# Decompile, patch and re-sign the Slideshow APK so the left drawer stays shut (see patch_slideshow.py).
# All Java tooling runs in a throwaway container, so the host needs only docker and python3.
#
#   build.sh <slideshow-android-X.apk> <out.apk>
#
# Environment:
#   TOOLS     directory holding apktool_*.jar and uber-apk-signer-*.jar   (default: ../.local/tools)
#   KEYSTORE  keystore to sign with; created on first use                  (default: ~/.config/frameo/slideshow.jks)
#   KS_PASS   file holding the keystore password; created on first use     (default: $KEYSTORE.pass)
#   WORK      scratch directory, ~500 MB while it runs                       (default: a mktemp dir, removed after)
#
# Keep the keystore: an APK signed with a different key cannot be installed over this one without
# uninstalling first, which wipes Slideshow's configuration.
set -euo pipefail

in=$(realpath "$1"); out=$(realpath -m "$2")
here=$(dirname "$(realpath "$0")")
TOOLS=$(realpath "${TOOLS:-$here/../.local/tools}")
KEYSTORE=${KEYSTORE:-$HOME/.config/frameo/slideshow.jks}
KS_PASS=${KS_PASS:-$KEYSTORE.pass}
IMAGE=eclipse-temurin:21-jre

apktool=$(ls "$TOOLS"/apktool_*.jar | sort -V | tail -1)
signer=$(ls "$TOOLS"/uber-apk-signer-*.jar | sort -V | tail -1)

own_work=0
if [ -z "${WORK:-}" ]; then WORK=$(mktemp -d); own_work=1; fi
trap '[ $own_work = 1 ] && rm -rf "$WORK"' EXIT

# --network none: nothing here needs the internet; HOME=/work so apktool's framework cache lands in scratch
java() {
  docker run --rm --network none -u "$(id -u):$(id -g)" -e HOME=/work \
    -v "$WORK:/work" -v "$TOOLS:/tools:ro" -v "$(dirname "$in"):/in:ro" -v "$(dirname "$KEYSTORE"):/ks" \
    -w /work "$IMAGE" java "$@"
}

mkdir -p "$(dirname "$KEYSTORE")"; chmod 700 "$(dirname "$KEYSTORE")"
if [ ! -f "$KEYSTORE" ]; then
  umask 077; head -c 24 /dev/urandom | base64 > "$KS_PASS"
  docker run --rm --network none -u "$(id -u):$(id -g)" -v "$(dirname "$KEYSTORE"):/ks" "$IMAGE" \
    keytool -genkeypair -keystore "/ks/$(basename "$KEYSTORE")" -storepass "$(cat "$KS_PASS")" -alias slideshow \
    -keyalg RSA -keysize 4096 -validity 36500 -dname "CN=frameo slideshow mod"
fi

java -jar "/tools/$(basename "$apktool")" d -f "/in/$(basename "$in")" -o /work/src
python3 -I "$here/patch_slideshow.py" "$WORK/src"
java -jar "/tools/$(basename "$apktool")" b /work/src -o /work/unsigned.apk
pass=$(cat "$KS_PASS")
java -jar "/tools/$(basename "$signer")" -a /work/unsigned.apk -o /work/signed \
  --ks "/ks/$(basename "$KEYSTORE")" --ksAlias slideshow --ksPass "$pass" --ksKeyPass "$pass"
cp "$(ls "$WORK"/signed/*.apk | head -1)" "$out"
echo "built $out"
