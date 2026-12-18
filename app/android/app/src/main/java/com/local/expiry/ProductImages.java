package com.local.expiry;

import android.content.Context;
import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.graphics.Matrix;
import android.net.Uri;
import androidx.exifinterface.media.ExifInterface;
import com.google.zxing.BinaryBitmap;
import com.google.zxing.DecodeHintType;
import com.google.zxing.MultiFormatReader;
import com.google.zxing.NotFoundException;
import com.google.zxing.RGBLuminanceSource;
import com.google.zxing.common.HybridBinarizer;
import java.io.*;
import java.util.Collections;

final class ProductImages {
    private static File directory(Context c) { return new File(c.getFilesDir(), "images"); }

    static int count(Context c) {
        String[] names = directory(c).list((dir, name) ->
                name.startsWith("product-") && name.endsWith(".jpg"));
        return names == null ? 0 : names.length;
    }

    private static InputStream open(Context c, Uri uri) throws IOException {
        if (uri == null) throw new IOException();
        InputStream stream = c.getContentResolver().openInputStream(uri);
        if (stream == null) throw new IOException();
        return stream;
    }

    static int sampleSize(int width, int height) throws IOException {
        if (width <= 0 || height <= 0) throw new IOException();
        int sample = 1;
        while (Math.max(width, height) > 1600L * sample) sample *= 2;
        return sample;
    }

    private static Bitmap decode(Context c, Uri uri) throws IOException {
        BitmapFactory.Options opts = new BitmapFactory.Options();
        opts.inJustDecodeBounds = true;
        try (InputStream in = open(c, uri)) { BitmapFactory.decodeStream(in, null, opts); }
        opts.inJustDecodeBounds = false;
        opts.inSampleSize = sampleSize(opts.outWidth, opts.outHeight);
        Matrix matrix = new Matrix();
        try (InputStream in = open(c, uri)) {
            ExifInterface exif = new ExifInterface(in);
            if (exif.isFlipped()) matrix.postScale(-1, 1);
            matrix.postRotate(exif.getRotationDegrees());
        }
        Bitmap image;
        try (InputStream in = open(c, uri)) { image = BitmapFactory.decodeStream(in, null, opts); }
        if (image == null) throw new IOException();
        if (matrix.isIdentity()) return image;
        Bitmap corrected = Bitmap.createBitmap(image, 0, 0, image.getWidth(), image.getHeight(), matrix, true);
        if (corrected != image) image.recycle();
        return corrected;
    }

    static String compress(Context c, Uri uri) throws IOException {
        Bitmap image = decode(c, uri);
        File out = null;
        boolean saved = false;
        try {
            File dir = directory(c);
            if (!dir.isDirectory() && !dir.mkdirs()) throw new IOException();
            out = File.createTempFile("product-", ".jpg", dir);
            try (FileOutputStream stream = new FileOutputStream(out)) {
                if (!image.compress(Bitmap.CompressFormat.JPEG, 85, stream)) throw new IOException();
            }
            saved = true;
            return out.getAbsolutePath();
        } finally {
            image.recycle();
            if (!saved && out != null) out.delete();
        }
    }

    // 仅在内存识别，用户选择的条码图片不会自动成为商品图。
    static String readCode(Context c, Uri uri) throws IOException, NotFoundException {
        Bitmap image = decode(c, uri);
        int width = image.getWidth(), height = image.getHeight();
        int[] pixels;
        try {
            pixels = new int[width * height];
            image.getPixels(pixels, 0, width, 0, 0, width, height);
        } finally { image.recycle(); }
        return readPixels(width, height, pixels);
    }

    static String readPixels(int width, int height, int[] pixels) throws NotFoundException {
        try {
            return decodeCode(width, height, pixels);
        } catch (NotFoundException e) {
            // RGBLuminanceSource 不支持原地旋转。横向未找到时再识别竖排条码。
            int[] rotated = new int[pixels.length];
            for (int y = 0; y < height; y++) {
                for (int x = 0; x < width; x++) {
                    rotated[x * height + height - 1 - y] = pixels[y * width + x];
                }
            }
            return decodeCode(height, width, rotated);
        }
    }

    private static String decodeCode(int width, int height, int[] pixels) throws NotFoundException {
        BinaryBitmap input = new BinaryBitmap(new HybridBinarizer(
                new RGBLuminanceSource(width, height, pixels)));
        return new MultiFormatReader().decode(input,
                Collections.singletonMap(DecodeHintType.TRY_HARDER, true)).getText();
    }
}
