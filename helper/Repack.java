package projectui;

import java.io.*;
import java.nio.charset.StandardCharsets;
import java.nio.file.*;
import java.util.*;
import java.util.zip.*;

public final class Repack {
    private static final long FIXED_TIME = 1230768000000L;
    private static final int ALIGNMENT = 4;

    private static final class CountingOutputStream extends FilterOutputStream {
        long count;

        CountingOutputStream(OutputStream out) {
            super(out);
        }

        @Override
        public void write(int b) throws IOException {
            out.write(b);
            count++;
        }

        @Override
        public void write(byte[] b, int off, int len) throws IOException {
            out.write(b, off, len);
            count += len;
        }

        @Override
        public void flush() throws IOException {
            out.flush();
        }

        @Override
        public void close() throws IOException {
            out.close();
        }
    }

    private static boolean isSignatureEntry(String name) {
        if (!name.startsWith("META-INF/") || name.indexOf('/', 9) >= 0) {
            return false;
        }
        String base = name.substring(9);
        if (base.equalsIgnoreCase("MANIFEST.MF")) {
            return true;
        }
        int dot = base.lastIndexOf('.');
        if (dot < 0) {
            return false;
        }
        String ext = base.substring(dot + 1).toLowerCase(Locale.ROOT);
        return ext.equals("sf") || ext.equals("rsa") || ext.equals("dsa") || ext.equals("ec");
    }

    private static byte[] alignExtra(long startOffset, String name) {
        int nameLen = name.getBytes(StandardCharsets.UTF_8).length;
        int extraLen = 4;
        while ((startOffset + 30 + nameLen + extraLen) % ALIGNMENT != 0) {
            extraLen++;
        }
        byte[] extra = new byte[extraLen];
        extra[0] = (byte) 0x35;
        extra[1] = (byte) 0xd9;
        int payload = extraLen - 4;
        extra[2] = (byte) (payload & 0xff);
        extra[3] = (byte) ((payload >> 8) & 0xff);
        return extra;
    }

    private static void writeEntry(CountingOutputStream out, ZipOutputStream zos, String name, byte[] data, int method, long crc) throws IOException {
        ZipEntry entry = new ZipEntry(name);
        entry.setTime(FIXED_TIME);
        entry.setMethod(method);
        if (method == ZipEntry.STORED) {
            entry.setSize(data.length);
            entry.setCompressedSize(data.length);
            entry.setCrc(crc);
            entry.setExtra(alignExtra(out.count, name));
        }
        zos.putNextEntry(entry);
        zos.write(data);
        zos.closeEntry();
    }

    private static byte[] readAll(InputStream in) throws IOException {
        ByteArrayOutputStream buf = new ByteArrayOutputStream();
        byte[] tmp = new byte[65536];
        int n;
        while ((n = in.read(tmp)) != -1) {
            buf.write(tmp, 0, n);
        }
        return buf.toByteArray();
    }

    public static void main(String[] args) throws Exception {
        TimeZone.setDefault(TimeZone.getTimeZone("UTC"));
        String input = null;
        String output = null;
        boolean removeSignatures = false;
        LinkedHashMap<String, String> replace = new LinkedHashMap<>();
        for (int i = 0; i < args.length; i++) {
            String a = args[i];
            if (a.equals("--input") && i + 1 < args.length) {
                input = args[++i];
            } else if (a.equals("--output") && i + 1 < args.length) {
                output = args[++i];
            } else if (a.equals("--remove-signatures")) {
                removeSignatures = true;
            } else if (a.equals("--replace") && i + 1 < args.length) {
                String spec = args[++i];
                int eq = spec.indexOf('=');
                if (eq <= 0) {
                    throw new IllegalArgumentException("bad --replace: " + spec);
                }
                replace.put(spec.substring(0, eq), spec.substring(eq + 1));
            } else {
                throw new IllegalArgumentException("unknown argument: " + a);
            }
        }
        if (input == null || output == null) {
            throw new IllegalArgumentException("usage: Repack --input in --output out [--remove-signatures] [--replace entry=file]...");
        }
        Path outPath = Paths.get(output);
        if (outPath.getParent() != null) {
            Files.createDirectories(outPath.getParent());
        }
        try (ZipFile zin = new ZipFile(input);
             CountingOutputStream counting = new CountingOutputStream(new BufferedOutputStream(
                     Files.newOutputStream(outPath, StandardOpenOption.CREATE, StandardOpenOption.TRUNCATE_EXISTING)));
             ZipOutputStream zos = new ZipOutputStream(counting)) {
            zos.setLevel(Deflater.DEFAULT_COMPRESSION);
            Enumeration<? extends ZipEntry> en = zin.entries();
            while (en.hasMoreElements()) {
                ZipEntry e = en.nextElement();
                String name = e.getName();
                if (removeSignatures && isSignatureEntry(name)) {
                    continue;
                }
                if (replace.containsKey(name)) {
                    continue;
                }
                if (e.isDirectory()) {
                    ZipEntry d = new ZipEntry(name);
                    d.setTime(FIXED_TIME);
                    zos.putNextEntry(d);
                    zos.closeEntry();
                    continue;
                }
                byte[] data;
                try (InputStream in = zin.getInputStream(e)) {
                    data = readAll(in);
                }
                int method = e.getMethod() == ZipEntry.STORED ? ZipEntry.STORED : ZipEntry.DEFLATED;
                long crc = -1;
                if (method == ZipEntry.STORED) {
                    CRC32 c = new CRC32();
                    c.update(data);
                    crc = c.getValue();
                }
                writeEntry(counting, zos, name, data, method, crc);
            }
            for (Map.Entry<String, String> r : replace.entrySet()) {
                byte[] data = Files.readAllBytes(Paths.get(r.getValue()));
                CRC32 c = new CRC32();
                c.update(data);
                String n = r.getKey();
                int method = n.endsWith(".dex") ? ZipEntry.STORED : ZipEntry.DEFLATED;
                writeEntry(counting, zos, n, data, method, c.getValue());
            }
        }
    }
}
