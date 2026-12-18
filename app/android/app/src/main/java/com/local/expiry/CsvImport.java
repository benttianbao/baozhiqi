package com.local.expiry;

import java.io.*;
import java.nio.ByteBuffer;
import java.nio.charset.*;

final class CsvImport {
    static final int MAX = 16 * 1024 * 1024;
    private CsvImport() {}
    static String read(InputStream stream) throws IOException {
        ByteArrayOutputStream out = new ByteArrayOutputStream();
        byte[] block = new byte[16384];
        for (int n; (n = stream.read(block)) != -1;) {
            if (n > MAX - out.size()) throw new IOException("CSV 不能超过 16 MB");
            out.write(block, 0, n);
        }
        byte[] bytes = out.toByteArray();
        String text;
        try {
            text = StandardCharsets.UTF_8.newDecoder().decode(ByteBuffer.wrap(bytes)).toString();
            if (text.indexOf('\uFFFD') >= 0) throw new CharacterCodingException();
        } catch (CharacterCodingException invalidUtf8) {
            text = Charset.forName("GBK").newDecoder().decode(ByteBuffer.wrap(bytes)).toString();
        }
        if (text.indexOf('\0') >= 0) throw new IOException("不是文本文件");
        return text.startsWith("\uFEFF") ? text.substring(1) : text;
    }
}
