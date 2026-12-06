#!/bin/bash
# 一键编译并安装 Airhand iOS（支持免费个人 Apple ID，无需付费开发者账号）
#
# 用法（仓库根目录或任意目录执行均可）：
#   ./ios/scripts/deploy-iphone.sh
#
# 可选环境变量：
#   AIRHAND_SERVER=relay.example.com:4433   预填默认中转服务器地址（不填也可安装后在 App 设置页填写）
#   AIRHAND_SERVER_FP=<64位SHA-256指纹>     预填服务器证书指纹（留空则首次连接自动记住证书）
#   TEAM_ID=<10位TeamID>                    指定 Xcode Apple Team ID（默认自动读取 Xcode 已登录账号）
#   BUNDLE_ID=com.example.airhand.dev       自定义 Bundle ID（默认按 Team ID 自动生成唯一标识）
#   AIRHAND_AUTO_CONNECT=1                  本地调试用：自动读取本机 Mac Airhand 控制码免输直连（默认关闭）
set -euo pipefail

export PATH="$HOME/.cargo/bin:$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:$PATH"

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_IOS="$(cd "$SCRIPT_DIR/.." && pwd)"
BUILD_ROOT="$REPO_IOS/build/dev-iphone"
DEV_PROJ_DIR="$BUILD_ROOT/dev-proj"
DERIVED_DATA="$BUILD_ROOT/DerivedData"

export AIRHAND_SERVER="${AIRHAND_SERVER:-}"
export AIRHAND_SERVER_FP="${AIRHAND_SERVER_FP:-}"

# ── 1. 基础工具预检（提前拦截常见环境坑）──

if ! command -v xcodebuild >/dev/null 2>&1; then
  echo "❌ 未检测到 Xcode 命令行工具。请先安装 Xcode 并执行：" >&2
  echo "   sudo xcode-select -s /Applications/Xcode.app/Contents/Developer" >&2
  exit 1
fi

XCODEGEN_BIN="$(command -v xcodegen || true)"
if [ -z "$XCODEGEN_BIN" ] && [ -x "$HOME/airhand-ios-setup/xcodegen/bin/xcodegen" ]; then
  XCODEGEN_BIN="$HOME/airhand-ios-setup/xcodegen/bin/xcodegen"
fi
if [ -z "$XCODEGEN_BIN" ]; then
  echo "❌ 未找到 xcodegen。请先运行：brew install xcodegen" >&2
  exit 1
fi

# ── 2. 自动读取 Xcode 登录的 Team ID（完全支持免费 Personal Team）──

TEAM_ID="${TEAM_ID:-}"
if [ -z "$TEAM_ID" ]; then
  TEAM_ID="$(python3 -c '
import plistlib, os
p = os.path.expanduser("~/Library/Preferences/com.apple.dt.Xcode.plist")
if os.path.exists(p):
    d = plistlib.load(open(p, "rb"))
    for key in ("IDEProvisioningTeamByIdentifier", "IDEProvisioningTeams"):
        by_id = d.get(key, {})
        for _, teams in by_id.items():
            if teams and isinstance(teams, list) and teams[0].get("teamID"):
                print(teams[0]["teamID"])
                raise SystemExit(0)
' 2>/dev/null || true)"
fi

if [ -z "$TEAM_ID" ]; then
  echo "❌ 未在 Xcode 中找到已登录的 Apple Account Team ID。" >&2
  echo "   请打开 Xcode → Settings → Accounts，登录任意免费 Apple ID 后重试，或手动指定 TEAM_ID=XXXXXXXXXX。" >&2
  exit 1
fi

TEAM_LOWER="$(printf '%s' "$TEAM_ID" | tr '[:upper:]' '[:lower:]')"
BUNDLE_ID="${BUNDLE_ID:-local.airhand.${TEAM_LOWER}.dev}"

# ── 3. 确保真机 Rust 静态库已编好（已存在则直接复用）──

if [ ! -f "$REPO_IOS/build/rust/iphoneos/libairhand_ios.a" ]; then
  if ! command -v cargo >/dev/null 2>&1; then
    echo "❌ 首次构建需要 Rust 工具链来编译 iOS 核心库，请先安装：https://rustup.rs" >&2
    exit 1
  fi
  if command -v rustup >/dev/null 2>&1; then
    if ! rustup target list --installed | grep -q '^aarch64-apple-ios$'; then
      echo ">>> 正在自动添加 Rust iOS 真机目标 (aarch64-apple-ios)..."
      rustup target add aarch64-apple-ios
    fi
  fi
  echo ">>> 首次编译真机 Rust 核心（约 1~2 分钟，后续增量编译仅需数秒）..."
  "$REPO_IOS/scripts/build-rust.sh" iphoneos release
fi

# ── 4. 在 ios/build/ 内生成独立真机工程（不污染 Git，兼容免费个人账号）──

mkdir -p "$DEV_PROJ_DIR"
cat > "$DEV_PROJ_DIR/AirhandDev.entitlements" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict/>
</plist>
EOF

cat > "$DEV_PROJ_DIR/project.yml" <<EOF
name: AirhandDev
options:
  deploymentTarget:
    iOS: "17.0"
  createIntermediateGroups: true
  developmentLanguage: zh-Hans
settings:
  base:
    SWIFT_VERSION: "5.0"
    MARKETING_VERSION: "0.4.1"
    AIRHAND_VERSION: "0.4.1-enhanced"
    CURRENT_PROJECT_VERSION: "1"
    DEVELOPMENT_TEAM: "$TEAM_ID"
    CODE_SIGN_STYLE: Automatic
    CODE_SIGN_IDENTITY: "Apple Development"
    ENABLE_USER_SCRIPT_SANDBOXING: NO
    ENABLE_BITCODE: NO
    ENABLE_DEBUG_DYLIB: NO
    ENABLE_PREVIEWS: NO
    GCC_GENERATE_DEBUGGING_SYMBOLS: NO
    DEBUG_INFORMATION_FORMAT: dwarf
    DEPLOYMENT_POSTPROCESSING: YES
    STRIP_INSTALLED_PRODUCT: YES
    STRIP_STYLE: all
    DEAD_CODE_STRIPPING: YES
    LIBRARY_SEARCH_PATHS: "$REPO_IOS/build/rust/\$(PLATFORM_NAME)"
    SWIFT_INCLUDE_PATHS: "$REPO_IOS/native/include"
    OTHER_LDFLAGS: "-lairhand_ios"
    AIRHAND_SERVER: "$AIRHAND_SERVER"
    AIRHAND_SERVER_FP: "$AIRHAND_SERVER_FP"
    AIRHAND_UPDATE_REPO: ""
    APP_GROUP: ""
targets:
  Airhand:
    type: application
    platform: iOS
    supportedDestinations: [iOS]
    sources:
      - path: "$REPO_IOS/Airhand"
        excludes:
          - "Airhand.entitlements"
          - "Info.plist"
      - path: "$REPO_IOS/Shared"
    dependencies:
      - sdk: VideoToolbox.framework
      - sdk: ReplayKit.framework
      - sdk: GameController.framework
      - sdk: AudioToolbox.framework
    entitlements:
      path: AirhandDev.entitlements
    info:
      path: Info-Dev.plist
      properties:
        CFBundleDisplayName: Airhand
        CFBundleShortVersionString: "\$(MARKETING_VERSION)"
        CFBundleVersion: "\$(CURRENT_PROJECT_VERSION)"
        LSRequiresIPhoneOS: true
        UILaunchScreen:
          UIColorName: LaunchBackground
        UIApplicationSupportsIndirectInputEvents: true
        CADisableMinimumFrameDurationOnPhone: true
        UIRequiresFullScreen: false
        UIFileSharingEnabled: true
        LSSupportsOpeningDocumentsInPlace: false
        UISupportedInterfaceOrientations: [UIInterfaceOrientationPortrait, UIInterfaceOrientationLandscapeLeft, UIInterfaceOrientationLandscapeRight]
        UISupportedInterfaceOrientations~ipad: [UIInterfaceOrientationPortrait, UIInterfaceOrientationPortraitUpsideDown, UIInterfaceOrientationLandscapeLeft, UIInterfaceOrientationLandscapeRight]
        NSLocalNetworkUsageDescription: "Airhand 会尝试在局域网里和对方设备直连，画面和声音不再绕道服务器，延迟更低。"
        NSMicrophoneUsageDescription: "只在你打开麦克风时把声音转发给正在控制的电脑。"
        CFBundleURLTypes:
          - CFBundleURLName: $BUNDLE_ID
            CFBundleURLSchemes: [airhand]
        AirhandServer: "\$(AIRHAND_SERVER)"
        AirhandServerFingerprint: "\$(AIRHAND_SERVER_FP)"
        AirhandAppGroup: ""
        AirhandBroadcastExtension: ""
        AirhandVersion: "\$(AIRHAND_VERSION)"
        AirhandUpdateRepo: ""
    settings:
      base:
        PRODUCT_BUNDLE_IDENTIFIER: $BUNDLE_ID
        TARGETED_DEVICE_FAMILY: "1,2"
        ASSETCATALOG_COMPILER_APPICON_NAME: AppIcon
        ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME: AccentColor
EOF

(cd "$DEV_PROJ_DIR" && "$XCODEGEN_BIN" generate >/dev/null)

# ── 5. 检测已连接的 iOS 真机 ──

DEVICE_INFO="$(python3 -c '
import json, subprocess, tempfile, os
f = tempfile.NamedTemporaryFile(suffix=".json", delete=False)
f.close()
try:
    subprocess.run(["xcrun", "devicectl", "list", "devices", "--json-output", f.name],
                   check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=12)
    d = json.load(open(f.name))
    for dev in d.get("result", {}).get("devices", []):
        if dev.get("hardwareProperties", {}).get("platform") != "iOS":
            continue
        conn = dev.get("connectionProperties", {})
        if conn.get("tunnelState") in ("connected", "available") or conn.get("pairingState") == "paired":
            udid = dev.get("hardwareProperties", {}).get("udid", "")
            ident = dev.get("identifier", "")
            name = dev.get("deviceProperties", {}).get("name", "iPhone")
            print(f"{ident}|{udid}|{name}")
            break
finally:
    if os.path.exists(f.name):
        os.unlink(f.name)
' 2>/dev/null || true)"

if [ -z "$DEVICE_INFO" ]; then
  echo "❌ 未检测到已连接的 iPhone / iPad。" >&2
  echo "   请用数据线连接设备、解锁屏幕、点“信任此电脑”，并在手机“设置 → 隐私与安全性 → 开发者模式”中开启开发者模式。" >&2
  exit 1
fi

DEVICE_CTL_ID="${DEVICE_INFO%%|*}"
REST="${DEVICE_INFO#*|}"
DEVICE_UDID="${REST%%|*}"
DEVICE_NAME="${REST#*|}"

echo ">>> 设备: $DEVICE_NAME | Team: $TEAM_ID | Bundle: $BUNDLE_ID"
echo ">>> 正在增量编译 Airhand..."
BUILD_LOG="$BUILD_ROOT/last-build.log"
if ! xcodebuild \
  -project "$DEV_PROJ_DIR/AirhandDev.xcodeproj" \
  -scheme Airhand \
  -configuration Debug \
  -sdk iphoneos \
  -destination "generic/platform=iOS" \
  -derivedDataPath "$DERIVED_DATA" \
  -allowProvisioningUpdates \
  build > "$BUILD_LOG" 2>&1; then
  grep -E "error:|BUILD FAILED" "$BUILD_LOG" | tail -n 40
  exit 1
fi
grep -E "BUILD SUCCEEDED" "$BUILD_LOG" | tail -n 2

APP_PATH="$DERIVED_DATA/Build/Products/Debug-iphoneos/Airhand.app"
if [ ! -d "$APP_PATH" ]; then
  echo "❌ 编译未产出 App: $APP_PATH" >&2
  exit 1
fi

# ── 6. 打包精简 IPA 并通过 CoreDevice 极速稳装（避开大目录传输出错）──

echo ">>> 正在打包压缩并安装到 ${DEVICE_NAME}..."
TMP_IPA="$BUILD_ROOT/AirhandDev.ipa"
rm -rf "$BUILD_ROOT/Payload" "$TMP_IPA"
mkdir -p "$BUILD_ROOT/Payload"
cp -R "$APP_PATH" "$BUILD_ROOT/Payload/"
(cd "$BUILD_ROOT" && zip -1 -qry "$TMP_IPA" Payload)
rm -rf "$BUILD_ROOT/Payload"

# 若旧版正在推流，先结束进程释放通道，避免 CoreDevice 安装超时断连
OLD_PID="$(xcrun devicectl device info processes --device "$DEVICE_CTL_ID" 2>/dev/null | awk '/Airhand\.app\/Airhand/{print $1; exit}' || true)"
if [ -n "$OLD_PID" ]; then
  xcrun devicectl device process terminate --device "$DEVICE_CTL_ID" --pid "$OLD_PID" >/dev/null 2>&1 || true
  sleep 1
fi

for attempt in 1 2; do
  xcrun devicectl device info lockState --device "$DEVICE_CTL_ID" >/dev/null 2>&1 || true
  if xcrun devicectl device install app --timeout 25 --device "$DEVICE_CTL_ID" "$TMP_IPA"; then
    break
  fi
  if [ "$attempt" -eq 2 ]; then
    echo "❌ 安装失败。请确认 iPhone 处于亮屏解锁状态、数据线稳定后重试。" >&2
    exit 1
  fi
  echo ">>> 安装通道偶发抖动，2 秒后自动重试..."
  sleep 2
done
sleep 1

# ── 7. 拉起应用（仅在显式设置 AIRHAND_AUTO_CONNECT=1 时自动读取本机控制码）──

LAUNCH_ARGS=()
if [ "${AIRHAND_AUTO_CONNECT:-0}" = "1" ]; then
  MAC_CFG="$HOME/Library/Application Support/app.airhand.client/config.toml"
  if [ -f "$MAC_CFG" ]; then
    MAC_CONN="$(python3 -c '
import re, base64, sys
txt = open(sys.argv[1], "r", encoding="utf-8", errors="ignore").read()
m_code = re.search(r"^\s*code\s*=\s*(\d{6})", txt, re.M)
m_pair = re.search(r"^\s*pairing\s*=\s*\"([^\"]+)\"", txt, re.M)
code = m_code.group(1) if m_code else ""
pair = ""
if m_pair:
    try:
        dec = base64.b64decode(m_pair.group(1)).decode("utf-8").strip()
        if dec.isdigit() and len(dec) == 6:
            pair = dec
    except Exception:
        pass
if code:
    print(f"{code}|{pair}")
' "$MAC_CFG" 2>/dev/null || true)"
    if [ -n "$MAC_CONN" ]; then
      AUTO_CODE="${MAC_CONN%%|*}"
      AUTO_PAIR="${MAC_CONN#*|}"
      LAUNCH_ARGS+=(-- -AirhandConnect "$AUTO_CODE" -AirhandNoTips 1)
      if [ -n "$AUTO_PAIR" ]; then
        LAUNCH_ARGS+=(-AirhandPairing "$AUTO_PAIR")
      fi
    fi
  fi
fi

echo ">>> 正在启动 ${DEVICE_NAME} 上的 Airhand..."
if ! xcrun devicectl device process launch --device "$DEVICE_CTL_ID" --terminate-existing "$BUNDLE_ID" "${LAUNCH_ARGS[@]}"; then
  echo "💡 如果是首次使用免费个人 Apple ID 安装，请先在 iPhone 上前往："
  echo "   设置 → 通用 → VPN与设备管理 → 点击你的 Apple ID 开发者证书 → 信任，然后再打开 Airhand。"
fi

echo "✅ 已成功部署到 ${DEVICE_NAME}！"
