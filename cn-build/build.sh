#!/usr/bin/env bash
# 在 Codespace（或任何 Linux 机器）里一次出包：打补丁 → 编游戏与 mod API 的独立库 →
# 把 SlashBlade 编成这个构建的原生库 → 打 APK 并用 starling-cn.jks 签名。
#
#   bash cn-build/build.sh            # fast profile（正式用），出 starling 中文版 APK
#   bash cn-build/build.sh --quick    # quick profile，试编译用，快很多、跑起来慢
#   bash cn-build/build.sh --zip      # 另外出一个 .apk.zip（聊天里发不了 .apk 时用）
#
# 密钥：优先 $HORIZON_ANDROID_KEYSTORE；否则用 STARLING_CN_KEYSTORE_BASE64 解码到
# target/android/starling-cn.jks；都没有就退回 debug key（能装，但以后不能覆盖更新）。
# 密码：HORIZON_ANDROID_STORE_PASSWORD / _KEY_PASSWORD，缺省用 Codespace 里常见的
# STARLING_CN_STORE_PASSWORD / _KEY_PASSWORD，再缺省 StarlingCN2026。
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
cd "$root"

profile=${PROFILE:-fast}
zip=""
for arg in "$@"; do
  case "$arg" in
    --quick) profile=quick ;;
    --zip) zip=1 ;;
    --help|-h) sed -n '2,12p' "$0"; exit 0 ;;
    *) echo "build.sh: 不认识的参数 $arg" >&2; exit 2 ;;
  esac
done
abi=${ABI:-arm64-v8a}
out=${OUT:-target/native-libs}

fail() { echo "build.sh: $*" >&2; exit 1; }

# Codespace 的环境变量
if [ -f "$HOME/.starling-cn-env" ]; then . "$HOME/.starling-cn-env"; fi

# ---- 环境检查 ---------------------------------------------------------------------------------
for tool in python3 java javac cargo rustc; do
  command -v "$tool" > /dev/null 2>&1 || fail "缺 $tool：先跑 bash cn-build/setup.sh"
done
[ -n "${ANDROID_HOME:-}" ] || fail "ANDROID_HOME 没设：先跑 bash cn-build/setup.sh"
[ -d "${ANDROID_NDK_HOME:-}" ] || fail "ANDROID_NDK_HOME 没设或不存在：先跑 bash cn-build/setup.sh"
[ -f cn-build/slashblade.hmod ] || fail "缺 cn-build/slashblade.hmod"

# ---- 密钥 -------------------------------------------------------------------------------------
keystore=${HORIZON_ANDROID_KEYSTORE:-target/android/starling-cn.jks}
if [ ! -f "$keystore" ] && [ -n "${STARLING_CN_KEYSTORE_BASE64:-}" ]; then
  mkdir -p "$(dirname "$keystore")"
  printf '%s' "$STARLING_CN_KEYSTORE_BASE64" | base64 -d > "$keystore"
  echo "build.sh: 从 STARLING_CN_KEYSTORE_BASE64 解出 $keystore"
fi
export HORIZON_ANDROID_KEY_ALIAS=${HORIZON_ANDROID_KEY_ALIAS:-starling-cn}
export HORIZON_ANDROID_STORE_PASSWORD=${HORIZON_ANDROID_STORE_PASSWORD:-${STARLING_CN_STORE_PASSWORD:-StarlingCN2026}}
export HORIZON_ANDROID_KEY_PASSWORD=${HORIZON_ANDROID_KEY_PASSWORD:-${STARLING_CN_KEY_PASSWORD:-StarlingCN2026}}
if [ -f "$keystore" ]; then
  export HORIZON_ANDROID_KEYSTORE="$keystore"
  echo "build.sh: 签名用 $keystore（以后覆盖更新要用同一个）"
else
  echo "build.sh: 警告：没有 keystore，本次用 debug key 签名，装上去以后不能覆盖更新" >&2
fi

start=$(date +%s)
step() { echo; echo "== $*  ($(( ($(date +%s) - start) / 60 )) 分钟)"; }

# ---- 1. 补丁 -----------------------------------------------------------------------------------
step "打补丁：界面中文 + 内置 mod 的装配"
python3 cn-build/apply.py .

# ---- 2. 独立库 ---------------------------------------------------------------------------------
step "把游戏与 mod API 编成独立 Rust 库（原生 mod 的前提）"
python3 tools/android_native_sdk.py prepare

# ---- 3. mod ------------------------------------------------------------------------------------
step "把 SlashBlade 编成这个构建专属的原生库"
rm -rf "$out"
RUSTFLAGS="-C prefer-dynamic" python3 tools/android_native_sdk.py mods "$out" \
  cn-build/slashblade.hmod --profile "$profile" --abi "$abi"
cat "$out/native-mods.json"

# ---- 4. APK ------------------------------------------------------------------------------------
step "打 APK（中文界面 + 内置 mod，.dev 与官方版共存）"
extra=""
[ -n "$zip" ] && extra="--zip"
RUSTFLAGS="-C prefer-dynamic" \
STARLING_NATIVE_LIBS="$root/$out" \
python3 packaging/android/build_apk.py --abi "$abi" --profile "$profile" --dev --no-build $extra

# ---- 结果 --------------------------------------------------------------------------------------
echo
ls -lh target/android/*.apk* 2>/dev/null || true
for apk in target/android/starling-dev-*.apk; do
  [ -f "$apk" ] || continue
  echo "APK: $apk"
  echo "sha256: $(sha256sum "$apk" | cut -d' ' -f1)"
  echo "签名: $("${ANDROID_HOME}/build-tools/35.0.0/apksigner" verify --print-certs "$apk" | head -2 | tail -1)"
done
echo "总用时 $(( ($(date +%s) - start) / 60 )) 分钟"
