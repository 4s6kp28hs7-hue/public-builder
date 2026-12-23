package java.util;

import java.util.random.RandomGenerator;
import java.util.stream.DoubleStream;
import java.util.stream.IntStream;

/** With the same numbers of the real Java for the same seed. */
public class Random implements RandomGenerator, java.io.Serializable {
    private static long unique = 8682522807148012L;
    private long seed;
    private double saved;
    private boolean has;

    public Random() { this((unique *= 1181783497276652981L) ^ System.nanoTime() ^ (long) (Math.random() * (1L << 52))); }
    public Random(long seed) { this.seed = (seed ^ 0x5DEECE66DL) & ((1L << 48) - 1); }
    public void setSeed(long s) { seed = (s ^ 0x5DEECE66DL) & ((1L << 48) - 1); has = false; }
    protected int next(int bits) {
        seed = (seed * 0x5DEECE66DL + 0xBL) & ((1L << 48) - 1);
        return (int) (seed >>> (48 - bits));
    }
    public void nextBytes(byte[] b) {
        for (int i = 0; i < b.length;) for (int r = nextInt(), n = Math.min(b.length - i, 4); n-- > 0; r >>= 8) b[i++] = (byte) r;
    }
    public int nextInt() { return next(32); }
    public int nextInt(int bound) {
        if (bound <= 0) throw new IllegalArgumentException("bound must be positive");
        int r = next(31), m = bound - 1;
        if ((bound & m) == 0) return (int) ((bound * (long) r) >> 31);
        for (int u = r; u - (r = u % bound) + m < 0; u = next(31)) { }
        return r;
    }
    public int nextInt(int origin, int bound) {
        if (origin >= bound) throw new IllegalArgumentException("bound must be greater than origin");
        int r = nextInt(), n = bound - origin, m = n - 1;
        if ((n & m) == 0) return (r & m) + origin;
        if (n > 0) {
            for (int u = r >>> 1; u + m - (r = u % n) < 0; u = nextInt() >>> 1) { }
            return r + origin;
        }
        while (r < origin || r >= bound) r = nextInt();
        return r;
    }
    public long nextLong() { return ((long) next(32) << 32) + next(32); }
    public long nextLong(long bound) { return nextLong(0, bound); }
    public long nextLong(long origin, long bound) {
        if (origin >= bound) throw new IllegalArgumentException("bound must be greater than origin");
        long r = nextLong(), n = bound - origin, m = n - 1;
        if ((n & m) == 0L) return (r & m) + origin;
        if (n > 0L) {
            for (long u = r >>> 1; u + m - (r = u % n) < 0L; u = nextLong() >>> 1) { }
            return r + origin;
        }
        while (r < origin || r >= bound) r = nextLong();
        return r;
    }
    public boolean nextBoolean() { return next(1) != 0; }
    public float nextFloat() { return next(24) / (float) (1 << 24); }
    public double nextDouble() { return (((long) next(26) << 27) + next(27)) * 0x1.0p-53; }
    public double nextDouble(double bound) { return nextDouble() * bound; }
    public double nextDouble(double origin, double bound) { return nextDouble() * (bound - origin) + origin; }
    public double nextGaussian() {
        if (has) { has = false; return saved; }
        double a, b, s;
        do { a = 2 * nextDouble() - 1; b = 2 * nextDouble() - 1; s = a * a + b * b; } while (s >= 1 || s == 0);
        double k = StrictMath.sqrt(-2 * StrictMath.log(s) / s);
        saved = b * k;
        has = true;
        return a * k;
    }
    public IntStream ints(long n) { return IntStream.generate(this::nextInt).limit(n); }
    public IntStream ints(long n, int a, int b) { return IntStream.generate(() -> nextInt(a, b)).limit(n); }
    public IntStream ints(int a, int b) { return IntStream.generate(() -> nextInt(a, b)); }
    public IntStream ints() { return IntStream.generate(this::nextInt); }
    public DoubleStream doubles(long n) { return DoubleStream.generate(this::nextDouble).limit(n); }
    public DoubleStream doubles() { return DoubleStream.generate(this::nextDouble); }
    public DoubleStream doubles(long n, double a, double b) { return DoubleStream.generate(() -> nextDouble(a, b)).limit(n); }
}
