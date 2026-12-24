package io.github.juanluci.starling;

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
