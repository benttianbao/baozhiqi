package com.local.expiry;

import java.io.*;
import java.nio.charset.StandardCharsets;
import java.security.*;
import java.util.List;
import java.util.concurrent.TimeUnit;

/** 与 Dart 的 BackupPlan 共用块格式。逐块计算摘要，图片无需整张加载进内存。 */
final class BackupFile {
    private BackupFile() {}
    static long period(int days) {
        if (days != 1 && days != 7) throw new IllegalArgumentException();
        return TimeUnit.DAYS.toMillis(days);
    }
    static MessageDigest sha() {
        try { return MessageDigest.getInstance("SHA-256"); }
        catch (NoSuchAlgorithmException e) { throw new AssertionError(e); }
    }
    static byte[] digest(InputStream in) throws IOException {
        MessageDigest hash = sha();
        copy(in, null, hash);
        return hash.digest();
    }
    static long copy(InputStream input, OutputStream out, MessageDigest hash) throws IOException {
        byte[] buffer = new byte[32768];
        long size = 0;
        for (int n; (n=input.read(buffer)) != -1;) {
            if (Thread.currentThread().isInterrupted()) throw new InterruptedIOException();
            if (out!=null) out.write(buffer,0,n);
            hash.update(buffer,0,n);
            size+=n;
        }
        return size;
    }
    private static void block(DataOutputStream data, File file, int mb) throws IOException {
        long length = file.length();
        if (length<1 || length>mb*1024*1024) throw new IOException("文件长度异常");
        byte[] expected;
        try (FileInputStream input = new FileInputStream(file)) {
            if (mb==16) {
                if (length<4 || input.read()!=255 || input.read()!=216) throw new IOException("图片损坏");
                input.getChannel().position(length-2);
                if (input.read()!=255 || input.read()!=217) throw new IOException("图片不完整");
                input.getChannel().position(0);
            }
            expected = digest(input);
        }
        data.writeInt((int)length);
        data.write(expected);
        MessageDigest check=sha();
        try (FileInputStream input = new FileInputStream(file)) {
            if(copy(input,data,check)!=length || !MessageDigest.isEqual(expected,check.digest()))
                throw new IOException("备份期间文件已变化");
        }
    }
    static byte[] write(File metadata, List<File> photos, OutputStream output) throws IOException {
        MessageDigest hash = sha();
        DataOutputStream data = new DataOutputStream(new DigestOutputStream(output,hash));
        data.write("BZQ-7.1\n".getBytes(StandardCharsets.US_ASCII));
        block(data,metadata,64);
        for(File photo:photos) block(data,photo,16);
        data.flush();
        return hash.digest();
    }
}
