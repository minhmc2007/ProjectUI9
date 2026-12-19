package projectui;

import java.io.*;
import java.lang.reflect.Method;
import java.nio.file.*;
import java.util.Enumeration;
import java.util.zip.*;
import brut.androlib.Config;
import brut.androlib.res.Framework;

public final class PublicizeFramework {
    private static byte[] readAll(InputStream in) throws IOException {
        ByteArrayOutputStream out = new ByteArrayOutputStream();
        byte[] buf = new byte[65536];
        int n;
        while ((n = in.read(buf)) != -1) {
            out.write(buf, 0, n);
        }
        return out.toByteArray();
    }

    public static void main(String[] args) throws Exception {
        if (args.length != 2) {
            throw new IllegalArgumentException("usage: PublicizeFramework input.apk output.apk");
        }
        byte[] arsc;
        try (ZipFile zin = new ZipFile(args[0])) {
            ZipEntry entry = zin.getEntry("resources.arsc");
            if (entry == null) {
                throw new IOException("missing resources.arsc in " + args[0]);
            }
            try (InputStream in = zin.getInputStream(entry)) {
                arsc = readAll(in);
            }
        }
        Framework framework = new Framework(Config.getDefaultConfig());
        Method method = Framework.class.getDeclaredMethod("publicizeResources", byte[].class);
        method.setAccessible(true);
        method.invoke(framework, (Object) arsc);

        Path out = Paths.get(args[1]);
        if (out.getParent() != null) {
            Files.createDirectories(out.getParent());
        }
        try (ZipFile zin = new ZipFile(args[0]);
             ZipOutputStream zout = new ZipOutputStream(Files.newOutputStream(out,
                     StandardOpenOption.CREATE, StandardOpenOption.TRUNCATE_EXISTING))) {
            Enumeration<? extends ZipEntry> entries = zin.entries();
            while (entries.hasMoreElements()) {
                ZipEntry entry = entries.nextElement();
                ZipEntry copy = new ZipEntry(entry.getName());
                copy.setTime(0L);
                zout.putNextEntry(copy);
                if (!entry.isDirectory()) {
                    if (entry.getName().equals("resources.arsc")) {
                        zout.write(arsc);
                    } else {
                        try (InputStream in = zin.getInputStream(entry)) {
                            byte[] buf = new byte[65536];
                            int n;
                            while ((n = in.read(buf)) != -1) {
                                zout.write(buf, 0, n);
                            }
                        }
                    }
                }
                zout.closeEntry();
            }
        }
    }
}
