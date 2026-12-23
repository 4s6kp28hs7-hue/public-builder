package org.teavm.classlib.java.lang;

import java.io.IOException;
import org.teavm.classlib.java.io.TInputStream;
import idle.In;

/** System.in: the one of the package asks for bytes until the buffer is full, this one gives a line at a time. */
class TConsoleInputStream extends TInputStream {
    @Override public int read() throws IOException { return In.next(true); }
    @Override public int available() throws IOException { return In.left(); }
    @Override public int read(byte[] b, int off, int len) throws IOException {
        if (len == 0) return 0;
        int c = In.next(true);
        if (c < 0) return -1;
        int n = 0;
        while (true) {
            b[off + n++] = (byte) c;
            if (n == len || c == '\n' || In.left() == 0) return n;
            c = In.next(false);
        }
    }
}
