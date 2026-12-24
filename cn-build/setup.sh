#!/usr/bin/env bash
# Codespace 的一次性环境安装（devcontainer 的 postCreateCommand 会跑它；重复运行只会补缺的东西）：
#   JDK 25、Android build-tools 35.0.0 / platform android-36 / NDK 28.2.13676358、Rust（含 rust-src
#   与 aarch64-linux-android）、cargo-ndk 3.5.4。
#   用法：bash cn-build/setup.sh [--quiet]
set -euo pipefail

quiet=""
[ "${1:-}" = "--quiet" ] && quiet=1
say() { [ -n "$quiet" ] || echo "$@"; }

ENV_FILE="$HOME/.starling-cn-env"

# ---- JDK 25 -----------------------------------------------------------------------------------
if [ ! -x "$HOME/jdk25/bin/javac" ]; then
  say "jdk: 下载 Temurin 25"
  curl -fsSL -o /tmp/jdk25.tgz \
    "https://api.adoptium.net/v3/binary/latest/25/ga/linux/x64/jdk/hotspot/normal/eclipse"
  rm -rf "$HOME/jdk25"
  mkdir -p "$HOME/jdk25"
  tar xzf /tmp/jdk25.tgz -C "$HOME/jdk25" --strip-components=1
  rm -f /tmp/jdk25.tgz
fi
export JAVA_HOME="$HOME/jdk25"
export PATH="$JAVA_HOME/bin:$PATH"

# ---- Android SDK ------------------------------------------------------------------------------
sdkmanager=""
for candidate in \
  "${ANDROID_HOME:-}/cmdline-tools/latest/bin/sdkmanager" \
  "$HOME/android-sdk/cmdline-tools/latest/bin/sdkmanager" \
  "/usr/local/lib/android/sdk/cmdline-tools/latest/bin/sdkmanager" \
  "$(command -v sdkmanager 2>/dev/null || true)"; do
  if [ -n "$candidate" ] && [ -x "$candidate" ]; then
    sdkmanager="$candidate"
    export ANDROID_HOME="$(cd "$(dirname "$candidate")/../.." && pwd)"
    break
  fi
done
if [ -z "$sdkmanager" ]; then
  say "sdk: 安装 cmdline-tools"
  export ANDROID_HOME="$HOME/android-sdk"
  mkdir -p "$ANDROID_HOME/cmdline-tools"
  curl -fsSL -o /tmp/cmdline-tools.zip \
    "https://dl.google.com/android/repository/commandlinetools-linux-11076708_latest.zip"
  unzip -q /tmp/cmdline-tools.zip -d "$ANDROID_HOME/cmdline-tools"
  rm -f /tmp/cmdline-tools.zip
  mv "$ANDROID_HOME/cmdline-tools/cmdline-tools" "$ANDROID_HOME/cmdline-tools/latest"
  sdkmanager="$ANDROID_HOME/cmdline-tools/latest/bin/sdkmanager"
fi
export PATH="$(dirname "$sdkmanager"):$PATH"

wanted=""
[ -d "$ANDROID_HOME/build-tools/35.0.0" ] || wanted="$wanted build-tools;35.0.0"
[ -d "$ANDROID_HOME/platforms/android-36" ] || wanted="$wanted platforms;android-36"
[ -d "$ANDROID_HOME/ndk/28.2.13676358" ] || wanted="$wanted ndk;28.2.13676358"
if [ -n "$wanted" ]; then
  say "sdk: 安装$wanted"
  yes | "$sdkmanager" --licenses > /dev/null 2>&1 || true
  # shellcheck disable=SC2086
  yes | "$sdkmanager" --install $wanted > /dev/null
fi
export ANDROID_NDK_HOME="$ANDROID_HOME/ndk/28.2.13676358"

# ---- Rust -------------------------------------------------------------------------------------
if [ -x "$HOME/.cargo/bin/rustup" ]; then
  export PATH="$HOME/.cargo/bin:$PATH"
elif ! command -v rustup > /dev/null 2>&1; then
  say "rust: 安装 rustup"
  curl -fsSL https://sh.rustup.rs | sh -s -- -y --profile minimal
  export PATH="$HOME/.cargo/bin:$PATH"
fi
rustup component add rust-src > /dev/null 2>&1 || true
rustup target add aarch64-linux-android > /dev/null 2>&1 || true

if ! cargo ndk --version > /dev/null 2>&1; then
  say "rust: 安装 cargo-ndk 3.5.4"
  cargo install cargo-ndk --version 3.5.4 --locked
fi

# ---- 环境变量：每次开机都带上 ---------------------------------------------------------------
cat > "$ENV_FILE" <<EOF
export JAVA_HOME="$JAVA_HOME"
export ANDROID_HOME="$ANDROID_HOME"
export ANDROID_NDK_HOME="$ANDROID_NDK_HOME"
export PATH="\$JAVA_HOME/bin:\$PATH"
export PATH="\$HOME/.cargo/bin:\$PATH"
EOF
grep -q "starling-cn-env" "$HOME/.bashrc" 2>/dev/null \
  || echo '. "$HOME/.starling-cn-env"' >> "$HOME/.bashrc"
grep -q "starling-cn-env" "$HOME/.profile" 2>/dev/null \
  || echo '. "$HOME/.starling-cn-env"' >> "$HOME/.profile"

say "setup: 就绪"
say "  java:    $("$JAVA_HOME/bin/java" -version 2>&1 | head -1)"
say "  ndk:     $ANDROID_NDK_HOME"
say "  rustc:   $("$(command -v rustc)" --version)"
say "  磁盘:    $(df -h /workspaces 2>/dev/null | tail -1 || df -h / | tail -1)"
