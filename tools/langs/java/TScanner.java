package org.teavm.classlib.java.util;

import java.io.Closeable;
import java.io.File;
import java.io.FileInputStream;
import java.io.FileNotFoundException;
import java.io.IOException;
import java.io.InputStream;
import java.io.InputStreamReader;
import java.io.StringReader;
import java.math.BigDecimal;
import java.math.BigInteger;
import java.nio.charset.Charset;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.InputMismatchException;
import java.util.Iterator;
import java.util.List;
import java.util.Locale;
import java.util.NoSuchElementException;
import java.util.regex.MatchResult;
import java.util.regex.Matcher;
import java.util.regex.Pattern;
import java.util.stream.Stream;

/** java.util.Scanner: the one of the package reads everything before it gives the first word, this one asks for a line when it needs it. */
public final class TScanner implements Iterator<String>, Closeable {
    private static final Pattern SPACE = Pattern.compile("\\s+");
    private final Readable source;
    private final StringBuilder in = new StringBuilder();
    private int at;
    private boolean ended;
    private boolean closed;
    private IOException problem;
    private Pattern delimiter = SPACE;
    private Locale locale = Locale.getDefault();
    private int radix = 10;
    private MatchResult found;
    private int from, to;                       // the word found by word()

    public TScanner(Readable r) { if (r == null) throw new NullPointerException("source"); source = r; }
    public TScanner(InputStream s) { this(new InputStreamReader(s, StandardCharsets.UTF_8)); }
    public TScanner(InputStream s, String charset) { this(new InputStreamReader(s, Charset.forName(charset))); }
    public TScanner(InputStream s, Charset charset) { this(new InputStreamReader(s, charset)); }
    public TScanner(File f) throws FileNotFoundException { this(new FileInputStream(f)); }
    public TScanner(File f, String charset) throws FileNotFoundException { this(new FileInputStream(f), charset); }
    public TScanner(File f, Charset charset) throws IOException { this(new FileInputStream(f), charset); }
    public TScanner(Path p) throws IOException { this(Files.newInputStream(p)); }
    public TScanner(Path p, String charset) throws IOException { this(Files.newInputStream(p), charset); }
    public TScanner(Path p, Charset charset) throws IOException { this(Files.newInputStream(p), charset); }
    public TScanner(String s) { this(new StringReader(s)); }

    private void open() { if (closed) throw new IllegalStateException("Scanner closed"); }
    private boolean more() {
        if (ended) return false;
        if (at > 4096) { in.delete(0, at); from -= at; to -= at; at = 0; }
        try {
            java.nio.CharBuffer b = java.nio.CharBuffer.allocate(1024);
            int n = source.read(b);
            if (n < 0) { ended = true; return false; }
            in.append(b.array(), 0, n);
            return true;
        } catch (IOException e) {
            problem = e;
            ended = true;
            return false;
        }
    }
    /** Looks for the next word, without taking it. */
    private boolean word() {
        open();
        int p = at;
        if (delimiter == SPACE) {
            while (true) {
                while (p < in.length() && Character.isWhitespace(in.charAt(p))) p++;
                if (p < in.length()) break;
                int k = p - at;
                if (!more()) return false;
                p = at + k;
            }
            int q = p;
            while (true) {
                while (q < in.length() && !Character.isWhitespace(in.charAt(q))) q++;
                if (q < in.length()) break;
                int k = p - at, j = q - at;
                boolean m = more();
                p = at + k;
                q = at + j;
                if (!m) break;
            }
            from = p;
            to = q;
            return true;
        }
        while (true) {
            Matcher m = delimiter.matcher(in);
            p = at;
            m.region(p, in.length());
            if (m.lookingAt()) {
                if (m.end() == in.length() && more()) continue;
                p = m.end();
            }
            if (p >= in.length()) { if (more()) continue; return false; }
            int q = p;
            boolean hit = false;
            while (q <= in.length() && m.find(q)) {
                if (m.end() == m.start()) { if (m.start() > p) { hit = true; q = m.start(); break; } q = m.start() + 1; continue; }
                hit = true;
                q = m.start();
                break;
            }
            if (hit && m.end() < in.length()) { from = p; to = q; return true; }
            if (more()) continue;
            from = p;
            to = hit ? q : in.length();
            return true;
        }
    }
    private String peek() { return word() ? in.substring(from, to) : null; }
    private String need() {
        String w = peek();
        if (w == null) throw new NoSuchElementException();
        return w;
    }
    private void take() { found = new Found(from, to, in.substring(from, to)); at = to; }

    public void close() {
        if (closed) return;
        closed = true;
        if (source instanceof Closeable c) { try { c.close(); } catch (IOException e) { problem = e; } }
    }
    public IOException ioException() { return problem; }
    public Pattern delimiter() { return delimiter; }
    public TScanner useDelimiter(Pattern p) { delimiter = p; return this; }
    public TScanner useDelimiter(String p) { delimiter = Pattern.compile(p); return this; }
    public Locale locale() { return locale; }
    public TScanner useLocale(Locale l) { locale = l; return this; }
    public int radix() { return radix; }
    public TScanner useRadix(int r) { radix = r; return this; }
    public MatchResult match() { if (found == null) throw new IllegalStateException("No match result available"); return found; }
    public String toString() { return "java.util.Scanner[position=" + at + "]"; }
    public TScanner reset() { delimiter = SPACE; locale = Locale.getDefault(); radix = 10; return this; }
    public void remove() { throw new UnsupportedOperationException(); }

    public boolean hasNext() { return word(); }
    public String next() { String w = need(); take(); return w; }
    public boolean hasNext(String p) { return hasNext(Pattern.compile(p)); }
    public String next(String p) { return next(Pattern.compile(p)); }
    public boolean hasNext(Pattern p) { String w = peek(); return w != null && p.matcher(w).matches(); }
    public String next(Pattern p) {
        String w = need();
        if (!p.matcher(w).matches()) throw new InputMismatchException();
        take();
        return w;
    }

    private int lineEnd() {
        open();
        int k = 0;
        while (true) {
            for (; at + k < in.length(); k++) if (in.charAt(at + k) == '\n') return at + k;
            if (!more()) return -1;
        }
    }
    public boolean hasNextLine() { return lineEnd() >= 0 || at < in.length(); }
    public String nextLine() {
        int e = lineEnd();
        if (e < 0 && at >= in.length()) throw new NoSuchElementException("No line found");
        int stop = e < 0 ? in.length() : e;
        int cut = stop > at && in.charAt(stop - 1) == '\r' ? stop - 1 : stop;
        String s = in.substring(at, cut);
        found = new Found(at, cut, s);
        at = e < 0 ? stop : e + 1;
        return s;
    }
    public String findInLine(String p) { return findInLine(Pattern.compile(p)); }
    public String findInLine(Pattern p) {
        int e = lineEnd();
        return find(p, e < 0 ? in.length() : e);
    }
    public String findWithinHorizon(String p, int n) { return findWithinHorizon(Pattern.compile(p), n); }
    public String findWithinHorizon(Pattern p, int n) {
        open();
        while ((n == 0 || in.length() - at < n) && more()) { }
        return find(p, n == 0 ? in.length() : Math.min(in.length(), at + n));
    }
    private String find(Pattern p, int end) {
        Matcher m = p.matcher(in);
        m.region(at, end);
        if (!m.find()) { found = null; return null; }
        found = m.toMatchResult();
        at = m.end();
        return m.group();
    }
    public TScanner skip(String p) { return skip(Pattern.compile(p)); }
    public TScanner skip(Pattern p) {
        open();
        while (true) {
            Matcher m = p.matcher(in);
            m.region(at, in.length());
            boolean ok = m.lookingAt();
            if (!ok || m.end() == in.length()) { if (!(ok && in.length() > at) && more()) continue; }
            if (!ok) throw new NoSuchElementException();
            at = m.end();
            return this;
        }
    }

    private static String clean(String w) { return w.startsWith("+") ? w.substring(1) : w; }
    private Long whole(String w, int r, long min, long max) {
        if (w == null) return null;
        try {
            long v = Long.parseLong(clean(w), r);
            return v < min || v > max ? null : v;
        } catch (NumberFormatException e) { return null; }
    }
    private long whole(int r, long min, long max) {
        String w = need();
        Long v = whole(w, r, min, max);
        if (v == null) throw new InputMismatchException("For input string: \"" + w + "\"");
        take();
        return v;
    }
    private static Double real(String w) {
        if (w == null || w.isEmpty()) return null;
        char c = w.charAt(w.length() - 1);
        if (!(Character.isDigit(c) || c == '.' || c == ',') && !w.endsWith("NaN") && !w.endsWith("Infinity")) return null;
        try { return Double.parseDouble(w.indexOf('.') < 0 ? w.replace(',', '.') : w); } catch (NumberFormatException e) { return null; }
    }
    public boolean hasNextBoolean() { String w = peek(); return w != null && (w.equalsIgnoreCase("true") || w.equalsIgnoreCase("false")); }
    public boolean nextBoolean() {
        String w = need();
        if (!hasNextBoolean()) throw new InputMismatchException("For input string: \"" + w + "\"");
        take();
        return w.equalsIgnoreCase("true");
    }
    public boolean hasNextByte() { return hasNextByte(radix); }
    public boolean hasNextByte(int r) { return whole(peek(), r, Byte.MIN_VALUE, Byte.MAX_VALUE) != null; }
    public byte nextByte() { return nextByte(radix); }
    public byte nextByte(int r) { return (byte) whole(r, Byte.MIN_VALUE, Byte.MAX_VALUE); }
    public boolean hasNextShort() { return hasNextShort(radix); }
    public boolean hasNextShort(int r) { return whole(peek(), r, Short.MIN_VALUE, Short.MAX_VALUE) != null; }
    public short nextShort() { return nextShort(radix); }
    public short nextShort(int r) { return (short) whole(r, Short.MIN_VALUE, Short.MAX_VALUE); }
    public boolean hasNextInt() { return hasNextInt(radix); }
    public boolean hasNextInt(int r) { return whole(peek(), r, Integer.MIN_VALUE, Integer.MAX_VALUE) != null; }
    public int nextInt() { return nextInt(radix); }
    public int nextInt(int r) { return (int) whole(r, Integer.MIN_VALUE, Integer.MAX_VALUE); }
    public boolean hasNextLong() { return hasNextLong(radix); }
    public boolean hasNextLong(int r) { return whole(peek(), r, Long.MIN_VALUE, Long.MAX_VALUE) != null; }
    public long nextLong() { return nextLong(radix); }
    public long nextLong(int r) { return whole(r, Long.MIN_VALUE, Long.MAX_VALUE); }
    public boolean hasNextFloat() { return hasNextDouble(); }
    public float nextFloat() { return (float) nextDouble(); }
    public boolean hasNextDouble() { return real(peek()) != null; }
    public double nextDouble() {
        String w = need();
        Double v = real(w);
        if (v == null) throw new InputMismatchException("For input string: \"" + w + "\"");
        take();
        return v;
    }
    public boolean hasNextBigInteger() { return hasNextBigInteger(radix); }
    public boolean hasNextBigInteger(int r) {
        String w = peek();
        try { return w != null && new BigInteger(clean(w), r) != null; } catch (NumberFormatException e) { return false; }
    }
    public BigInteger nextBigInteger() { return nextBigInteger(radix); }
    public BigInteger nextBigInteger(int r) {
        String w = need();
        if (!hasNextBigInteger(r)) throw new InputMismatchException("For input string: \"" + w + "\"");
        take();
        return new BigInteger(clean(w), r);
    }
    public boolean hasNextBigDecimal() {
        String w = peek();
        try { return w != null && new BigDecimal(w) != null; } catch (NumberFormatException e) { return false; }
    }
    public BigDecimal nextBigDecimal() {
        String w = need();
        if (!hasNextBigDecimal()) throw new InputMismatchException("For input string: \"" + w + "\"");
        take();
        return new BigDecimal(w);
    }
    public Stream<String> tokens() {
        List<String> l = new ArrayList<>();
        while (hasNext()) l.add(next());
        return l.stream();
    }
    public Stream<MatchResult> findAll(String p) { return findAll(Pattern.compile(p)); }
    public Stream<MatchResult> findAll(Pattern p) {
        List<MatchResult> l = new ArrayList<>();
        while (findWithinHorizon(p, 0) != null) l.add(found);
        return l.stream();
    }

    private static final class Found implements MatchResult {
        private final int a, b;
        private final String s;
        Found(int a, int b, String s) { this.a = a; this.b = b; this.s = s; }
        public int start() { return a; }
        public int start(int g) { return a; }
        public int end() { return b; }
        public int end(int g) { return b; }
        public String group() { return s; }
        public String group(int g) { return s; }
        public int groupCount() { return 0; }
    }
}
