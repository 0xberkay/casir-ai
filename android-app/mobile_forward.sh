#!/usr/bin/env bash
# USB port forwarding for the companion app (physical phone, no Wi-Fi needed).
#
# The Godot bridge listens on the PC (scripts/mobile/mobile_bridge.gd, default
# 4242). The phone app must reach it, so the tunnel has to point phone -> PC:
# that is `adb reverse`, NOT `adb forward` (forward is PC -> phone, the Godot
# game does not run on the phone). Afterwards the app connects to 127.0.0.1:PORT.
#
# Re-run after every phone reboot / USB disconnect / adb server restart.
set -euo pipefail
cd "$(dirname "$0")"

PORT="${CASIR_MOBILE_PORT:-4242}"

ADB=""
if [ -f local.properties ]; then
  sdk_dir="$(grep '^sdk.dir=' local.properties | cut -d= -f2- || true)"
  [ -n "$sdk_dir" ] && [ -x "$sdk_dir/platform-tools/adb" ] && ADB="$sdk_dir/platform-tools/adb"
fi
[ -z "$ADB" ] && command -v adb >/dev/null 2>&1 && ADB="$(command -v adb)"
[ -z "$ADB" ] && [ -x "$HOME/Library/Android/sdk/platform-tools/adb" ] && ADB="$HOME/Library/Android/sdk/platform-tools/adb"
[ -n "$ADB" ] || { echo "adb bulunamadı: ANDROID_HOME/platform-tools altına bakın" >&2; exit 1; }

state="$("$ADB" get-state 2>/dev/null || true)"
[ "$state" = "device" ] || { echo "Telefon bağlı değil (state: ${state:-yok}). USB + USB hata ayıklama açık olmalı." >&2; exit 1; }

# Yanlış yöndeki forward'ı temizle (PC:PORT -> telefon), doğrusunu kur.
"$ADB" forward --remove "tcp:$PORT" >/dev/null 2>&1 || true
"$ADB" reverse "tcp:$PORT" "tcp:$PORT" >/dev/null
echo "reverse: $("$ADB" reverse --list | grep "tcp:$PORT" || echo YOK)"

# El Dronu modu: Mac YOLO server (tools/serve_mushroom_mlx.py --port 8765).
PHONE_PORT="${CASIR_PHONE_PORT:-8765}"
"$ADB" reverse "tcp:$PHONE_PORT" "tcp:$PHONE_PORT" >/dev/null
echo "reverse (el dronu): $("$ADB" reverse --list | grep "tcp:$PHONE_PORT" || echo YOK)"
echo
echo "Hazır. Sıra:"
echo "  1. Mac'te Godot oyunun başlayın (F5/Play; editörün açık olması yetmez,"
echo "     konsolda '[mobile] bridge dinleniyor: 0.0.0.0:$PORT' görmelisiniz)."
echo "  2. Telefonda uygulama: PC IP = 127.0.0.1, Port = $PORT, Bağlan."
