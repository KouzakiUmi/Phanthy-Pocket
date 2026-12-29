package io.github.kouzakiumi.pcldesk;

import android.content.ContentProvider;
import android.content.ContentValues;
import android.content.Context;
import android.database.Cursor;
import android.database.MatrixCursor;
import android.net.Uri;
import android.os.ParcelFileDescriptor;
import android.provider.OpenableColumns;
import java.io.File;
import java.io.FileNotFoundException;
import java.io.IOException;

/** Read-only ContentProvider exposing strictly cache/updates/latest.apk. */
public final class UpdateFileProvider extends ContentProvider {
    static final String APK_PATH = "/latest.apk";
    private static final String DISPLAY_NAME = "Phanthy-Pocket-update.apk";
    private static final String MIME_APK = "application/vnd.android.package-archive";

    static Uri apkUri(Context ctx) {
        return Uri.parse("content://" + ctx.getPackageName() + ".update" + APK_PATH);
    }

    private File resolveApk(Uri uri) {
        Context ctx = getContext();
        if (ctx == null || uri == null || !APK_PATH.equals(uri.getPath())) return null;
        if (!ctx.getPackageName().concat(".update").equals(uri.getAuthority())) return null;
        File dir = new File(ctx.getCacheDir(), "updates");
        File target = new File(dir, "latest.apk");
        try {
            String dirCanonical = dir.getCanonicalPath() + File.separator;
            String fileCanonical = target.getCanonicalPath();
            if (!fileCanonical.startsWith(dirCanonical)) return null;
        } catch (IOException bad) {
            return null;
        }
        return target.isFile() ? target : null;
    }

    @Override
    public boolean onCreate() {
        return true;
    }

    @Override
    public String getType(Uri uri) {
        return resolveApk(uri) != null ? MIME_APK : null;
    }

    @Override
    public Cursor query(
            Uri uri,
            String[] projection,
            String selection,
            String[] selectionArgs,
            String sortOrder) {
        File file = resolveApk(uri);
        if (file == null) return null;
        String[] cols = projection != null
                ? projection
                : new String[] {OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE};
        MatrixCursor cursor = new MatrixCursor(cols, 1);
        Object[] row = new Object[cols.length];
        for (int i = 0; i < cols.length; i++) {
            if (OpenableColumns.DISPLAY_NAME.equals(cols[i])) {
                row[i] = DISPLAY_NAME;
            } else if (OpenableColumns.SIZE.equals(cols[i])) {
                row[i] = file.length();
            }
        }
        cursor.addRow(row);
        return cursor;
    }

    @Override
    public ParcelFileDescriptor openFile(Uri uri, String mode) throws FileNotFoundException {
        if (!"r".equals(mode)) {
            throw new SecurityException("Read-only provider");
        }
        File file = resolveApk(uri);
        if (file == null) {
            throw new FileNotFoundException("Update APK unavailable");
        }
        return ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY);
    }

    @Override
    public Uri insert(Uri uri, ContentValues values) {
        throw new UnsupportedOperationException("Read-only provider");
    }

    @Override
    public int delete(Uri uri, String selection, String[] selectionArgs) {
        throw new UnsupportedOperationException("Read-only provider");
    }

    @Override
    public int update(Uri uri, ContentValues values, String selection, String[] selectionArgs) {
        throw new UnsupportedOperationException("Read-only provider");
    }
}
