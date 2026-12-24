#!/usr/bin/env python3
"""把汉化 + 内置 mod 的改动打进 Starling 源码树（在仓库根目录运行）：

    python3 cn-build/apply.py .

做四件事，重复运行不会重复改：

1. launcher 界面汉化：Android 上 sys_locale 看不到系统语言，所以 i18n.rs 的
   `Language::system()` 先读 `STARLING_LANG`（由 Java 启动时写入系统语言），
   这样中文手机直接显示中文（launcher/lang/zh.json 自带的 1354 条翻译全部生效）。
2. StarlingActivity 启动时写入 `STARLING_LANG`，并在游戏打开原生库之前调用
   BakedMods.install(this)。
3. build_apk.py 把 `STARLING_NATIVE_LIBS` 目录（native-mods.json + 每个 lib<id>.so +
   horizon-native-mods/<id>/）作为 assets/native-libs 打进 APK。
4. 新增 BakedMods.java：首次安装/升级时把 assets/native-libs 复制到 files/native-libs，
   并给 .so 加执行位——游戏启动时从那里加载，等于 mod 已经在包里。
"""

import re
import sys
from pathlib import Path

ROOT = Path(sys.argv[1] if len(sys.argv) > 1 else ".").resolve()

GAME_PACKAGE = ROOT / "packaging/android/java/io/github/juanluci/starling"


def read(path: Path) -> str:
    return path.read_text(encoding="utf-8")


def write(path: Path, text: str) -> None:
    path.write_text(text, encoding="utf-8")


def patch_i18n() -> None:
    path = ROOT / "launcher/src/i18n.rs"
    text = read(path)
    if "STARLING_LANG" in text:
        print("i18n.rs: already patched")
        return
    old = """    /// The system's language, as far as the launcher has it.
    pub fn system() -> Self {
        let locales: Vec<String> = sys_locale::get_locales().collect();
        Self::pick(locales.iter().map(String::as_str))
    }
"""
    new = """    /// The system's language, as far as the launcher has it.
    pub fn system() -> Self {
        // Android hands its locale over in STARLING_LANG (BCP 47, `zh-Hans-CN`), set by
        // StarlingActivity.loadGame: sys_locale sees no locale there, and the launcher
        // would fall back to English on a Chinese phone.
        if let Ok(code) = std::env::var("STARLING_LANG") {
            if let Some(language) = Self::parse(&code) {
                return language;
            }
        }
        let locales: Vec<String> = sys_locale::get_locales().collect();
        Self::pick(locales.iter().map(String::as_str))
    }
"""
    if old not in text:
        sys.exit("i18n.rs: system() is not the shape this patch expects; update cn-build/apply.py")
    write(path, text.replace(old, new, 1))
    print("i18n.rs: system() reads STARLING_LANG")


def patch_activity() -> None:
    path = GAME_PACKAGE / "StarlingActivity.java"
    text = read(path)
    if "BakedMods.install(this)" in text:
        print("StarlingActivity.java: already patched")
        return
    old = "    private void loadGame() {\n"
    new = """    private void loadGame() {
        // The mod libraries this APK ships (the cn build), into files/native-libs before the
        // game opens them (android_lib.rs's NATIVE_LIBRARIES).
        BakedMods.install(this);
        try {
            // Android reports no locale to Rust's sys_locale: the launcher reads this instead
            // (launcher/src/i18n.rs, Language::system), so a Chinese phone shows Chinese.
            Os.setenv("STARLING_LANG", java.util.Locale.getDefault().toLanguageTag(), true);
        } catch (ErrnoException e) {
            // English then.
        }
"""
    if text.count(old) != 1:
        sys.exit("StarlingActivity.java: loadGame() is not the shape this patch expects")
    write(path, text.replace(old, new, 1))
    print("StarlingActivity.java: BakedMods.install + STARLING_LANG")


BAKED_JAVA = r"""package io.github.juanluci.starling;

import android.content.Context;
import android.content.pm.PackageInfo;
import android.content.res.AssetManager;
import android.system.ErrnoException;
import android.system.Os;
import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;

/**
 * The native mod libraries this APK ships (the cn build): assets/native-libs copied into the app's
 * own `native-libs` folder once per install or update, before the game opens them
 * (android_lib.rs, NATIVE_LIBRARIES), so a mod compiled into the APK plays without Compile.
 */
final class BakedMods {
    private static final String ASSETS = "native-libs";
    private static final String DIR = "native-libs";
    private static final String MARK = ".baked";

    private BakedMods() {}

    static void install(Context context) {
        File dir = new File(context.getFilesDir(), DIR);
        File mark = new File(dir, MARK);
        String stamp = stamp(context);
        if (mark.isFile() && stamp.equals(read(mark))) {
            return;
        }
        deleteTree(dir);
        try {
            if (!copyTree(context.getAssets(), ASSETS, dir)) {
                return;
            }
        } catch (IOException e) {
            android.util.Log.w("starling", "baked mods left out", e);
            deleteTree(dir);
            return;
        }
        try {
            write(mark, stamp);
        } catch (IOException ignored) {
            // The next start copies them again.
        }
    }

    /** This install of the APK: a new APK of the same version copies the mods again. */
    private static String stamp(Context context) {
        try {
            PackageInfo info = context.getPackageManager()
                    .getPackageInfo(context.getPackageName(), 0);
            return info.lastUpdateTime + " " + info.versionName;
        } catch (Exception e) {
            return "?";
        }
    }

    private static boolean copyTree(AssetManager assets, String from, File to) throws IOException {
        String[] names;
        try {
            names = assets.list(from);
        } catch (IOException e) {
            return false;
        }
        if (names == null || names.length == 0) {
            return false;
        }
        if (!to.isDirectory() && !to.mkdirs() && !to.isDirectory()) {
            throw new IOException("cannot make " + to);
        }
        for (String name : names) {
            String path = from + "/" + name;
            String[] children;
            try {
                children = assets.list(path);
            } catch (IOException e) {
                children = null;
            }
            if (children != null && children.length > 0) {
                copyTree(assets, path, new File(to, name));
                continue;
            }
            File target = new File(to, name);
            try (InputStream in = assets.open(path);
                 OutputStream out = new FileOutputStream(target)) {
                byte[] buffer = new byte[8192];
                int read;
                while ((read = in.read(buffer)) != -1) {
                    out.write(buffer, 0, read);
                }
            }
            if (name.endsWith(".so")) {
                try {
                    Os.chmod(target.getPath(), 0755);
                } catch (ErrnoException ignored) {
                    // dlopen fails without it; the logcat line says which mod was left out.
                }
            }
        }
        return true;
    }

    private static void deleteTree(File file) {
        if (file.isDirectory()) {
            File[] children = file.listFiles();
            if (children != null) {
                for (File child : children) {
                    deleteTree(child);
                }
            }
        }
        //noinspection ResultOfMethodCallIgnored
        file.delete();
    }

    private static String read(File file) {
        try {
            return new String(java.nio.file.Files.readAllBytes(file.toPath()),
                    java.nio.charset.StandardCharsets.UTF_8);
        } catch (IOException e) {
            return "";
        }
    }

    private static void write(File file, String text) throws IOException {
        try (FileOutputStream out = new FileOutputStream(file)) {
            out.write(text.getBytes(java.nio.charset.StandardCharsets.UTF_8));
        }
    }
}
"""


def patch_baked_mods() -> None:
    path = GAME_PACKAGE / "BakedMods.java"
    if path.is_file() and "final class BakedMods" in read(path):
        print("BakedMods.java: already written")
        return
    write(path, BAKED_JAVA)
    print("BakedMods.java: written")


def patch_build_apk() -> None:
    path = ROOT / "packaging/android/build_apk.py"
    text = read(path)
    if "STARLING_NATIVE_LIBS" in text:
        print("build_apk.py: already patched")
        return
    # 1. The label of the dev build, which is the one this workflow ships.
    if '" Dev"' in text:
        text = text.replace('" Dev"', '" 中文版"', 1)
    # 2. The shipped mods' files under assets/native-libs.
    old = """    shutil.copyfile(folder / "StarlingVisuals.zip", out / "StarlingVisuals.zip")
    if abi is not None:
        wasm_std(folder / "horizon-wasm-std.wasm")
    return folder
"""
    new = """    shutil.copyfile(folder / "StarlingVisuals.zip", out / "StarlingVisuals.zip")
    # The mods this APK ships (cn build): native-mods.json, each mod's library and its package,
    # which BakedMods copies into files/native-libs on the phone (android_lib.rs opens them there).
    shipped = os.environ.get("STARLING_NATIVE_LIBS")
    if shipped:
        target = folder / "native-libs"
        shutil.rmtree(target, ignore_errors=True)
        shutil.copytree(shipped, target)
        print(f"build_apk: the mods this APK ships: {sorted(p.name for p in target.iterdir())}")
    return folder
"""
    if old not in text:
        sys.exit("build_apk.py: assets() is not the shape this patch expects")
    text = text.replace(old, new, 1)
    write(path, text)
    print("build_apk.py: assets/native-libs from STARLING_NATIVE_LIBS, dev label 中文版")


def main() -> None:
    for check in (
        ROOT / "launcher/src/i18n.rs",
        ROOT / "packaging/android/build_apk.py",
        GAME_PACKAGE / "StarlingActivity.java",
    ):
        if not check.is_file():
            sys.exit(f"apply.py: {check} is missing: run it at the Starling repository's root")
    patch_i18n()
    patch_activity()
    patch_baked_mods()
    patch_build_apk()
    print("apply.py: done")


if __name__ == "__main__":
    main()
