package projectui;

import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.Paths;

/** Counts the DEX images inside a raw classes*.dex entry (including DEX 041 containers). */
public final class SplitDex {
    private static long u32(byte[] data, int offset) {
        return (data[offset] & 0xffL)
                | ((data[offset + 1] & 0xffL) << 8)
                | ((data[offset + 2] & 0xffL) << 16)
                | ((data[offset + 3] & 0xffL) << 24);
    }

    public static void main(String[] args) throws Exception {
        if (args.length != 1) {
            throw new IllegalArgumentException("usage: SplitDex <classes.dex>");
        }
        Path input = Paths.get(args[0]);
        byte[] data = Files.readAllBytes(input);
        int offset = 0;
        int count = 0;
        while (offset < data.length) {
            if (data.length - offset < 0x70
                    || data[offset] != 'd' || data[offset + 1] != 'e'
                    || data[offset + 2] != 'x' || data[offset + 3] != '\n') {
                throw new IOException("not a DEX image at offset " + offset);
            }
            long size = u32(data, offset + 0x20);
            if (size < 0x70 || offset + size > data.length) {
                throw new IOException("invalid DEX image size at offset " + offset + ": " + size);
            }
            offset += (int) size;
            count++;
        }
        if (count == 0) {
            throw new IOException("empty DEX input");
        }
        System.out.println(count);
    }
}
