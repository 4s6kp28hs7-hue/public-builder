package idle;

import java.lang.reflect.Array;
import java.util.ArrayList;
import java.util.Collection;
import java.util.HashMap;
import java.util.IdentityHashMap;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Map;
import org.teavm.jso.JSBody;

/** What the Java programs of Idle Pro call: the checks that TeaVM leaves out, and the debugger. See java.part.js. */
public final class Rt {
    public static final Object NO = new Object(), VOID = new Object();
    private Rt() { }

    // --- the app
    @JSBody(params = "s", script = "return globalThis.idleJava.ask(s);")
    private static native String ask(String s);
    @JSBody(params = "s", script = "globalThis.idleJava.tell(s);")
    private static native void tell(String s);
    @JSBody(params = "n", script = "globalThis.idleJava.exit(n);")
    private static native void leave(int n);
    @JSBody(params = {}, script = "return globalThis.idleJava.debug;")
    private static native boolean debugged();

    static Program program;
    static boolean debug;

    static void run(Program p, String[] args) {
        program = p;
        debug = debugged();
        Thread.currentThread().setName("main");
        Thread.setDefaultUncaughtExceptionHandler((t, e) -> uncaught(getName(t), e));
        try {
            p.go(args);
        } catch (Throwable e) {
            uncaught("main", e);
            exit(1);
        }
    }
    static void uncaught(String thread, Throwable e) {
        debug = false;
        System.out.flush();
        System.err.print("Exception in thread \"" + thread + "\" ");
        print(e);
        System.err.flush();
        String first = null, msg = e.toString();
        for (StackTraceElement f : e.getStackTrace()) {
            if (!fake(f) && f.getFileName() != null && f.getLineNumber() > 0) { first = json(path(f)) + "," + f.getLineNumber(); break; }
        }
        if (first != null) tell("E[" + first + "," + json(msg) + "]");
    }

    // The lines of an exception. The browser of iPad tells no line of a WebAssembly program: every method of the program has a
    // catch of its own that writes down its line here and throws again, so nothing is slower until something is thrown.
    private static Throwable last;
    private static StackTraceElement[] trace;
    private static boolean caught;
    private static String caughtIn;
    private static int depth;
    private static final int MAX = 9000;

    /** true at every 64 calls inside each other: the method can be warmed up (see javaMethod). */
    public static boolean deep() {
        if (++depth > MAX) { depth -= 50; throw new StackOverflowError(); }
        return (depth & 60) == 0 && depth >= 64;
    }
    private static final Map<String, Integer> warmed = new HashMap<>();
    private static int turns;
    @JSBody(params = { "title", "file", "line" }, script = "globalThis.idleJava.hot(title, file, line);")
    private static native void hot0(String title, String file, int line);
    public static void hot(String title, String file, int line) {
        turns = 0;
        Integer n = warmed.get(title);
        if (n != null && n >= 3) return;
        warmed.put(title, n == null ? 1 : n + 1);
        hot0(title, file, line);
        turns = 200000;
    }
    public static boolean turn() { return --turns > 0; }
    public static void rest() {
        if (turns != 0) return;               // -1: there were no turns to do
        long end = System.nanoTime() + 4000000;
        while (System.nanoTime() < end) { }
    }
    public static void up() { depth--; }
    public static void pass(Throwable e, String file, String name, int line) {
        boolean same = e == last;
        if (!same) { last = e; trace = null; }
        else if (caught && caughtIn == name) { caught = false; return; }
        caught = false;
        int n = trace == null ? 0 : trace.length;
        if (n >= 100) return;
        StackTraceElement[] t = new StackTraceElement[n + 1];
        for (int i = 0; i < n; i++) t[i] = trace[i];
        int dot = name.lastIndexOf('.');
        t[n] = new StackTraceElement(name.substring(0, dot), name.substring(dot + 1), file, line);
        trace = t;
        e.setStackTrace(t);
        if (n > 0) return;
        // a cause that was made here and never thrown
        for (Throwable c = e.getCause(); c != null && ++n < 20; c = c.getCause()) {
            StackTraceElement[] old = c.getStackTrace();
            if (old.length == 0 || fake(old[0])) c.setStackTrace(t);
        }
    }
    public static void caught(Throwable e, String file, String name, int line, int d) {
        depth = d;
        pass(e, file, name, line);
        caught = true;
        caughtIn = name;
    }
    public static int depth() { return depth; }
    // without the lines written by pass() there are only made-up ones
    private static boolean fake(StackTraceElement f) { return f.getClassName().startsWith("java.lang.Throwable$"); }
    /** In place of printStackTrace(). */
    public static void print(Throwable e) {
        System.out.flush();
        StringBuilder b = new StringBuilder(String.valueOf(e)).append('\n');
        int n = 0;
        while (true) {
            for (StackTraceElement f : e.getStackTrace()) if (!fake(f)) b.append("\tat ").append(f).append('\n');
            for (Throwable x : e.getSuppressed()) b.append("\tSuppressed: ").append(x).append('\n');
            Throwable c = e.getCause();
            if (c == null || c == e || ++n > 20) break;
            e = c;
            b.append("Caused by: ").append(e).append('\n');
        }
        System.err.print(b);
    }
    private static String path(StackTraceElement f) {
        String c = f.getClassName();
        int i = c.lastIndexOf('.');
        return i < 0 ? f.getFileName() : c.substring(0, i).replace('.', '/') + "/" + f.getFileName();
    }

    // --- missing in the library
    public static void exit(int n) {
        System.out.flush();
        System.err.flush();
        leave(n);
        // the app stops the program at the next character: no catch or finally of the program can see it
        while (true) { System.err.print(' '); System.err.flush(); }
    }
    public static void exit(Runtime r, int n) { exit(n); }
    public static void halt(Runtime r, int n) { exit(n); }

    public static void println(java.io.PrintStream p, char[] c) { p.println(new String(c)); }
    public static void print(java.io.PrintStream p, char[] c) { p.print(new String(c)); }
    public static long maxMemory(Runtime r) { return 2L << 30; }
    // like java without -ea
    public static boolean desiredAssertionStatus(Class<?> c) { return false; }
    private static int threads;
    public static String getName(Thread t) {
        if (t.getName() == null || t.getName().isEmpty()) t.setName("Thread-" + threads++);
        return t.getName();
    }

    // the messages of Java, which say what was read
    private static NumberFormatException number(String s, int radix) {
        return new NumberFormatException(s == null ? "Cannot parse null string: null" : "For input string: \"" + s + "\"" + (radix == 10 ? "" : " under radix " + radix));
    }
    public static int parseInt(String s) { try { return Integer.parseInt(s); } catch (NumberFormatException e) { throw number(s, 10); } }
    public static long parseLong(String s) { try { return Long.parseLong(s); } catch (NumberFormatException e) { throw number(s, 10); } }
    public static double parseDouble(String s) {
        if (s == null) throw new NullPointerException();
        try { return Double.parseDouble(s); } catch (NumberFormatException e) { throw s.isBlank() ? new NumberFormatException("empty String") : number(s, 10); }
    }

    // --- checks
    public static void n(Object o, String what) { if (o == null) npe(what); }
    private static void npe(String what) { throw new NullPointerException(what); }
    private static void bad(int i, int n) { throw new ArrayIndexOutOfBoundsException("Index " + i + " out of bounds for length " + n); }
    private static void none(boolean store, String t) { npe("Cannot " + (store ? "store to " : "load from ") + t + " array because it is null"); }
    public static void neg(int n) { if (n < 0) throw new NegativeArraySizeException(String.valueOf(n)); }
    public static int div(int a, int b) { if (b == 0) zero(); return a / b; }
    public static int rem(int a, int b) { if (b == 0) zero(); return a % b; }
    public static long div(long a, long b) { if (b == 0) zero(); return a / b; }
    public static long rem(long a, long b) { if (b == 0) zero(); return a % b; }
    private static void zero() { throw new ArithmeticException("/ by zero"); }
    public static void index(Object l, int i) {
        int n = ((Collection<?>) l).size();
        if (i < 0 || i >= n) throw new IndexOutOfBoundsException("Index " + i + " out of bounds for length " + n);
    }
    public static void charAt(String s, int i) {
        if (i < 0 || i >= s.length()) throw new StringIndexOutOfBoundsException("Index " + i + " out of bounds for length " + s.length());
    }
    public static void from(String s, int a) { part(s, a, s.length()); }
    public static void part(String s, int a, int b) {
        if (a < 0 || a > b || b > s.length()) throw new StringIndexOutOfBoundsException("begin " + a + ", end " + b + ", length " + s.length());
    }
    public static void cce(Object o, String to) {
        throw new ClassCastException("class " + o.getClass().getName() + " cannot be cast to class " + to);
    }

    public static void c(Object[] a, int i) { if (a == null) none(false, "object"); if (i < 0 || i >= a.length) bad(i, a.length); }
    public static void c(Object a, int i) {
        if (a == null) none(false, "byte/boolean");
        int n = a instanceof byte[] b ? b.length : ((boolean[]) a).length;
        if (i < 0 || i >= n) bad(i, n);
    }
    public static int g(int[] a, int i) { if (a == null) none(false, "int"); if (i < 0 || i >= a.length) bad(i, a.length); return a[i]; }
    public static long g(long[] a, int i) { if (a == null) none(false, "long"); if (i < 0 || i >= a.length) bad(i, a.length); return a[i]; }
    public static float g(float[] a, int i) { if (a == null) none(false, "float"); if (i < 0 || i >= a.length) bad(i, a.length); return a[i]; }
    public static double g(double[] a, int i) { if (a == null) none(false, "double"); if (i < 0 || i >= a.length) bad(i, a.length); return a[i]; }
    public static char g(char[] a, int i) { if (a == null) none(false, "char"); if (i < 0 || i >= a.length) bad(i, a.length); return a[i]; }
    public static short g(short[] a, int i) { if (a == null) none(false, "short"); if (i < 0 || i >= a.length) bad(i, a.length); return a[i]; }
    public static void s(int[] a, int i, int v) { if (a == null) none(true, "int"); if (i < 0 || i >= a.length) bad(i, a.length); a[i] = v; }
    public static void s(long[] a, int i, long v) { if (a == null) none(true, "long"); if (i < 0 || i >= a.length) bad(i, a.length); a[i] = v; }
    public static void s(float[] a, int i, float v) { if (a == null) none(true, "float"); if (i < 0 || i >= a.length) bad(i, a.length); a[i] = v; }
    public static void s(double[] a, int i, double v) { if (a == null) none(true, "double"); if (i < 0 || i >= a.length) bad(i, a.length); a[i] = v; }
    public static void s(char[] a, int i, char v) { if (a == null) none(true, "char"); if (i < 0 || i >= a.length) bad(i, a.length); a[i] = v; }
    public static void s(short[] a, int i, short v) { if (a == null) none(true, "short"); if (i < 0 || i >= a.length) bad(i, a.length); a[i] = v; }
    public static void s(Object[] a, int i, Object v) { if (a == null) none(true, "object"); if (i < 0 || i >= a.length) bad(i, a.length); a[i] = v; }
    public static void sb(Object a, int i, int v) {
        if (a == null) none(true, "byte/boolean");
        if (a instanceof byte[] b) { if (i < 0 || i >= b.length) bad(i, b.length); b[i] = (byte) v; }
        else { boolean[] z = (boolean[]) a; if (i < 0 || i >= z.length) bad(i, z.length); z[i] = (v & 1) != 0; }
    }

    // --- debugger
    static final class Stack {
        String[] file = new String[64], name = new String[64];
        int[] line = new int[64];
        int n;
    }
    private static final Map<Thread, Stack> stacks = new HashMap<>();
    private static Stack st = new Stack();
    private static Thread now;
    private static final LinkedHashSet<String> classes = new LinkedHashSet<>();
    // fast: only these lines are told (or a line where the stack isn't deeper than fastRaw)
    private static boolean fast;
    private static int fastRaw;
    private static boolean[] fastLines;
    private static final Map<String, boolean[]> fastFiles = new HashMap<>();

    private static void thread() {
        Thread t = Thread.currentThread();
        if (t == now) return;
        now = t;
        st = stacks.get(t);
        if (st == null) stacks.put(t, st = new Stack());
    }
    public static int in(String file, String name) {
        if (Thread.currentThread() != now) thread();
        Stack s = st;
        int d = ++s.n;
        if (d >= s.line.length) {
            s.line = java.util.Arrays.copyOf(s.line, d * 2);
            s.file = java.util.Arrays.copyOf(s.file, d * 2);
            s.name = java.util.Arrays.copyOf(s.name, d * 2);
        }
        s.file[d] = file;
        s.name[d] = name;
        s.line[d] = 0;
        return d;
    }
    public static void out(int d) { if (Thread.currentThread() != now) thread(); st.n = d - 1; }
    public static boolean at(int d, int line) {
        if (Thread.currentThread() != now) thread();
        Stack s = st;
        s.n = d;
        s.line[d] = line;
        if (!debug) return false;
        if (!fast) return true;
        if (d <= fastRaw) return true;
        if (line >= fastLines.length || !fastLines[line]) return false;
        boolean[] f = fastFiles.get(s.file[d]);
        return f != null && line < f.length && f[line];
    }

    private static Object[] vars;
    private static Object self;
    private static String cls;
    private static boolean changed;

    public static Object[] stop(Object[] v, Object me, String c) {
        fast = false;
        vars = v;
        self = me;
        cls = c;
        classes.add(c);
        changed = false;
        debug = false;                 // the methods called to show the values aren't debugged
        Stack s = st;
        int depth = s.n;
        String r = ask("L" + snapshot());
        while (true) {
            if (r.startsWith("eval:")) {
                String text;
                boolean failed = false;
                try { text = evaluate(r.substring(5)); }
                catch (Say e) { failed = true; text = e.getMessage(); }
                catch (Throwable e) { failed = true; text = e.toString(); }
                st = s;
                s.n = depth;
                r = ask("V[" + json(text) + "," + failed + "," + (failed ? "null" : snapshot()) + "]");
                continue;
            }
            if (r.equals("stop")) { exit(0); }
            if (r.startsWith("fast:")) {
                String[] p = r.split("\t");
                fastRaw = Integer.parseInt(p[1]);
                fastFiles.clear();
                int max = 1;
                for (int i = 2; i + 1 < p.length; i += 2) for (String x : p[i + 1].split(",")) max = Math.max(max, Integer.parseInt(x) + 1);
                fastLines = new boolean[max];
                for (int i = 2; i + 1 < p.length; i += 2) {
                    String name = p[i].substring(p[i].lastIndexOf('/') + 1);
                    boolean[] f = fastFiles.get(name);
                    if (f == null) fastFiles.put(name, f = new boolean[max]);
                    for (String x : p[i + 1].split(",")) { int k = Integer.parseInt(x); f[k] = true; fastLines[k] = true; }
                }
                fast = true;
            }
            break;
        }
        debug = true;
        s.n = depth;
        return changed ? vars : null;
    }

    private static String snapshot() {
        Stack s = st;
        StringBuilder b = new StringBuilder("{\"file\":").append(json(s.file[s.n])).append(",\"line\":").append(s.line[s.n])
            .append(",\"func\":").append(json(s.name[s.n])).append(",\"depth\":").append(s.n).append(",\"raw\":").append(s.n).append(",\"locals\":[");
        boolean first = true;
        if (self != null) {
            b.append('[').append(json("this")).append(',').append(json(simple(self))).append(',').append(json(show(self, 0))).append(']');
            first = false;
        }
        list(b, vars, "", first);
        b.append("],\"globals\":[");
        first = true;
        for (String c : classes) {
            Object[] g = program.statics(c);
            if (g == null || g.length == 0) continue;
            list(b, g, c.equals(cls) ? "" : c.substring(c.lastIndexOf('/') + 1).replace('$', '.') + ".", first);
            first = false;
        }
        b.append("],\"stack\":[");
        for (int i = s.n, k = 0; i > 0 && k < 100; i--, k++) {
            if (k > 0) b.append(',');
            b.append('[').append(json(s.name[i])).append(',').append(s.line[i]).append(',').append(json(s.file[i])).append(']');
        }
        return b.append("]}").toString();
    }
    private static void list(StringBuilder b, Object[] v, String before, boolean first) {
        for (int i = 0; i + 1 < v.length; i += 2) {
            String d = (String) v[i];
            int k = d.lastIndexOf(' ');
            String type = d.substring(0, k);
            type = type.substring(type.lastIndexOf('.') + 1).replace('$', '.');
            if (!first) b.append(',');
            first = false;
            b.append('[').append(json(before + d.substring(k + 1))).append(',').append(json(type)).append(',').append(json(show(v[i + 1], 0))).append(']');
        }
    }
    private static String simple(Object o) {
        String n = o.getClass().getName();
        return n.substring(n.lastIndexOf('.') + 1).replace('$', '.');
    }

    private static final IdentityHashMap<Object, Object> open = new IdentityHashMap<>();
    static String show(Object o, int depth) {
        if (o == null) return "null";
        if (o instanceof String s) return quote(s.length() > 300 ? s.substring(0, 300) + "…" : s, '"');
        if (o instanceof Character c) return quote(String.valueOf(c), '\'');
        if (o instanceof Number || o instanceof Boolean || o instanceof Enum<?>) return o.toString();
        if (depth > 3 || open.containsKey(o)) return "…";
        open.put(o, o);
        try {
            StringBuilder b = new StringBuilder();
            if (o.getClass().isArray()) {
                int n = Array.getLength(o);
                b.append('[');
                for (int i = 0; i < n; i++) {
                    if (i > 0) b.append(", ");
                    if (i == 50) { b.append("… ").append(n).append(" in all"); break; }
                    b.append(show(Array.get(o, i), depth + 1));
                }
                return b.append(']').toString();
            }
            if (o instanceof Collection<?> c) {
                b.append('[');
                int i = 0;
                for (Object x : c) {
                    if (i > 0) b.append(", ");
                    if (i++ == 50) { b.append("… ").append(c.size()).append(" in all"); break; }
                    b.append(show(x, depth + 1));
                }
                return b.append(']').toString();
            }
            if (o instanceof Map<?, ?> m) {
                b.append('{');
                int i = 0;
                for (Map.Entry<?, ?> e : m.entrySet()) {
                    if (i > 0) b.append(", ");
                    if (i++ == 50) { b.append("… ").append(m.size()).append(" in all"); break; }
                    b.append(show(e.getKey(), depth + 1)).append('=').append(show(e.getValue(), depth + 1));
                }
                return b.append('}').toString();
            }
            String s = String.valueOf(o.toString());
            String cn = o.getClass().getName();
            if (!(s.startsWith(cn + "@") || s.startsWith("@") || s.isEmpty() && o instanceof Obj)) return s.length() > 500 ? s.substring(0, 500) + "…" : s;
            if (!(o instanceof Obj)) return simple(o);
            Object[] f = ((Obj) o).$idleF();
            b.append(simple(o)).append('{');
            for (int i = 0; i + 1 < f.length; i += 2) {
                if (i > 0) b.append(", ");
                String d = (String) f[i];
                b.append(d.substring(d.lastIndexOf(' ') + 1)).append('=').append(show(f[i + 1], depth + 1));
            }
            return b.append('}').toString();
        } catch (Throwable e) {
            return "(" + e + ")";
        } finally { open.remove(o); }
    }
    private static String quote(String s, char q) {
        return q + s.replace("\\", "\\\\").replace("\n", "\\n").replace("\t", "\\t").replace("\r", "\\r").replace(String.valueOf(q), "\\" + q) + q;
    }
    static String json(String s) {
        StringBuilder b = new StringBuilder("\"");
        for (int i = 0; i < s.length(); i++) {
            char c = s.charAt(i);
            if (c == '"' || c == '\\') b.append('\\').append(c);
            else if (c < 32) b.append("\\u00").append(c < 16 ? '0' : '1').append("0123456789abcdef".charAt(c & 15));
            else b.append(c);
        }
        return b.append('"').toString();
    }

    public static Object[] join(Object[] a, Object[] b) {
        if (a == null || a.length == 0) return b;
        Object[] r = java.util.Arrays.copyOf(a, a.length + b.length);
        System.arraycopy(b, 0, r, a.length, b.length);
        return r;
    }

    /** Is it a call of this method? The arguments become of the types it wants. */
    public static boolean is(String name, Object[] args, String method, String types) {
        if (!name.equals(method)) return false;
        String[] t = types.isEmpty() ? new String[0] : types.split(" ");
        if (t.length != args.length) return false;
        Object[] r = new Object[t.length];
        for (int i = 0; i < t.length; i++) {
            Object x = to(t[i], args[i]);
            if (x == NO) return false;
            r[i] = x;
        }
        System.arraycopy(r, 0, args, 0, r.length);
        return true;
    }
    private static final String ORDER = "BSIJFD";
    private static Object to(String t, Object v) {
        if (t.length() > 1) {
            if (v == null || t.startsWith("[")) return v;
            if (t.equals("java.lang.String")) return v instanceof String ? v : NO;
            if (t.equals("java.lang.Integer") || t.equals("java.lang.Double") || t.equals("java.lang.Long") || t.equals("java.lang.Boolean")
                || t.equals("java.lang.Character")) return v.getClass().getName().equals(t) ? v : NO;
            return v;
        }
        char c = t.charAt(0);
        if (c == 'Z') return v instanceof Boolean ? v : NO;
        if (c == 'C') return v instanceof Character ? v : NO;
        if (v instanceof Character ch) v = (int) ch;
        if (!(v instanceof Number n)) return NO;
        char from = v instanceof Double ? 'D' : v instanceof Float ? 'F' : v instanceof Long ? 'J' : 'I';
        if (ORDER.indexOf(from) > ORDER.indexOf(c) && !(from == 'I')) return NO;
        return num(c, n);
    }
    private static Object num(char c, Number n) {
        switch (c) {
            case 'B': return n.byteValue();
            case 'S': return n.shortValue();
            case 'I': return n.intValue();
            case 'J': return n.longValue();
            case 'F': return n.floatValue();
            default: return n.doubleValue();
        }
    }

    // --- expressions of WATCH and of the debug console: a small Java, on the values
    static final class Say extends RuntimeException { Say(String s) { super(s); } }

    private static String evaluate(String src) {
        Object v = new Eval(src).all();
        return v == VOID ? "" : show(v, 0);
    }
    static Object field(Object o, String name) {
        if (o instanceof Obj x) {
            Object[] f = x.$idleF();
            for (int i = f.length - 2; i >= 0; i -= 2) if (((String) f[i]).endsWith(" " + name)) return f[i + 1];
        }
        return NO;
    }
    static Object stat(String c, String name) {
        Object[] f = program.statics(c);
        if (f != null) for (int i = 0; i + 1 < f.length; i += 2) if (((String) f[i]).endsWith(" " + name)) return f[i + 1];
        return NO;
    }
    static Object variable(String name) {
        for (int i = vars.length - 2; i >= 0; i -= 2) if (((String) vars[i]).endsWith(" " + name)) return vars[i + 1];
        if (name.equals("this") && self != null) return self;
        Object v = self == null ? NO : field(self, name);
        return v == NO ? stat(cls, name) : v;
    }
    static void assign(String name, Object v) {
        for (int i = vars.length - 2; i >= 0; i -= 2) {
            String d = (String) vars[i];
            if (!d.endsWith(" " + name)) continue;
            Object x = fit(d, v);
            vars[i + 1] = x;
            changed = true;
            return;
        }
        if (self instanceof Obj && put(self, name, v)) return;
        if (put(cls, name, v)) return;
        throw new Say(variable(name) == NO ? "cannot find symbol: " + name : "cannot assign a value to final variable " + name);
    }
    /** where: an object, or the name of a class. */
    static boolean put(Object where, String name, Object v) {
        Object[] f = where instanceof String c ? program.statics(c) : where instanceof Obj o ? o.$idleF() : null;
        if (f == null) return false;
        for (int i = f.length - 2; i >= 0; i -= 2) {
            String d = (String) f[i];
            if (!d.endsWith(" " + name)) continue;
            Object x = fit(d, v);
            return where instanceof String c ? program.put(c, name, x) : ((Obj) where).$idleP(name, x);
        }
        return false;
    }
    private static Object fit(String d, Object v) {
        String t = d.substring(0, d.lastIndexOf(' '));
        int k = " byte short int long float double boolean char ".indexOf(" " + t + " ");
        Object x = v;
        if (k >= 0) x = to(t.equals("long") ? "J" : t.equals("boolean") ? "Z" : t.substring(0, 1).toUpperCase(), v);
        else if (v != null && (t.equals("java.lang.String") && !(v instanceof String) || t.endsWith("[]") && !v.getClass().isArray())) x = NO;
        if (x == NO) throw new Say("incompatible types: " + show(v, 0) + " can't be put in " + t + d.substring(d.lastIndexOf(' ')));
        return x;
    }

    static final class Eval {
        final String s;
        int p;
        Object place, key;                   // the last element or field read: where = puts the value
        Eval(String s) { this.s = s.trim().endsWith(";") ? s.trim().substring(0, s.trim().length() - 1) : s.trim(); }
        Object all() {
            // name = value, name += value, name++
            int i = 0;
            while (i < s.length() && Character.isJavaIdentifierPart(s.charAt(i))) i++;
            if (i > 0 && !Character.isDigit(s.charAt(0))) {
                String name = s.substring(0, i), rest = s.substring(i).trim();
                if (rest.equals("++") || rest.equals("--")) {
                    Object v = variable(name);
                    if (v == NO) throw new Say("cannot find symbol: " + name);
                    assign(name, op(rest.substring(1), v, 1));
                    return v;
                }
                if (rest.startsWith("=") && !rest.startsWith("==")) {
                    Object v = new Eval(rest.substring(1)).all();
                    assign(name, v);
                    return variable(name);
                }
                if (rest.length() > 2 && rest.charAt(1) == '=' && "+-*/%".indexOf(rest.charAt(0)) >= 0) {
                    Object v = variable(name);
                    if (v == NO) throw new Say("cannot find symbol: " + name);
                    Object r = op(rest.substring(0, 1), v, new Eval(rest.substring(2)).all());
                    if (v instanceof Number && r instanceof Number n) {
                        r = num(v instanceof Integer ? 'I' : v instanceof Long ? 'J' : v instanceof Float ? 'F' : v instanceof Short ? 'S' : v instanceof Byte ? 'B' : 'D', n);
                    }
                    assign(name, r);
                    return variable(name);
                }
            }
            Object v = ternary();
            skip();
            if (s.startsWith("=", p) && !s.startsWith("==", p) && place != null) {       // v[1] = x, a.b = x
                Object o = place, k = key;
                Object x = new Eval(s.substring(p + 1)).all();
                if (k instanceof String n) { if (!put(o, n, x)) throw new Say("cannot assign a value to final variable " + n); return x; }
                int i2 = (Integer) k;
                if (o instanceof int[] y) y[i2] = (Integer) fit("int x", x);
                else if (o instanceof double[] y) y[i2] = (Double) fit("double x", x);
                else if (o instanceof long[] y) y[i2] = (Long) fit("long x", x);
                else if (o instanceof float[] y) y[i2] = (Float) fit("float x", x);
                else if (o instanceof char[] y) y[i2] = (Character) fit("char x", x);
                else if (o instanceof short[] y) y[i2] = (Short) fit("short x", x);
                else if (o instanceof byte[] y) y[i2] = (Byte) fit("byte x", x);
                else if (o instanceof boolean[] y) y[i2] = (Boolean) fit("boolean x", x);
                else if (o instanceof String[] y) y[i2] = (String) fit("java.lang.String x", x);
                else if (o instanceof Object[] y) y[i2] = x;
                return x;
            }
            if (p < s.length()) throw new Say("not understood here: " + s.substring(p));
            return v;
        }
        void skip() { while (p < s.length() && s.charAt(p) <= ' ') p++; }
        boolean eat(String t) {
            skip();
            if (!s.startsWith(t, p)) return false;
            p += t.length();
            return true;
        }
        void need(String t) { if (!eat(t)) throw new Say("'" + t + "' expected"); }
        Object ternary() {
            Object c = binary(0);
            if (!eat("?")) return c;
            Object a = ternary();
            need(":");
            Object b = ternary();
            return bool(c) ? a : b;
        }
        static final String[][] LEVELS = { { "||" }, { "&&" }, { "|" }, { "^" }, { "&" }, { "==", "!=" }, { "<=", ">=", "<", ">", "instanceof" },
            { ">>>", "<<", ">>" }, { "+", "-" }, { "*", "/", "%" } };
        Object binary(int l) {
            if (l == LEVELS.length) return unary();
            Object a = binary(l + 1);
            next:
            while (true) {
                skip();
                for (String t : LEVELS[l]) {
                    if (!s.startsWith(t, p)) continue;
                    String two = s.substring(p, Math.min(p + 2, s.length()));
                    if (t.length() == 1 && (two.equals("||") || two.equals("&&") || two.equals("<<") || two.equals(">>") && l == 6)) continue;
                    p += t.length();
                    if (t.equals("instanceof")) {
                        skip();
                        String n = word();
                        while (eat(".")) n = word();
                        String c = a == null ? "" : a.getClass().getName();
                        if (a != null && !(c.endsWith("." + n) || c.endsWith("$" + n) || c.equals(n))) throw new Say("instanceof only knows the class of the object itself: it is " + c);
                        a = a != null;
                        continue next;
                    }
                    Object b = binary(l + 1);
                    a = t.equals("&&") ? (Object) (bool(a) && bool(b)) : t.equals("||") ? (Object) (bool(a) || bool(b)) : op(t, a, b);
                    continue next;
                }
                return a;
            }
        }
        Object unary() {
            skip();
            if (eat("!")) return !bool(unary());
            if (eat("~")) { Object v = unary(); return v instanceof Long x ? (Object) ~x : (Object) ~(Integer) op("+", v, 0); }
            if (eat("-")) { Object v = unary(); return op("-", v instanceof Double || v instanceof Float ? (Object) (-0.0) : (Object) 0, v); }
            if (eat("+")) return op("+", 0, unary());
            int from = p;
            if (eat("(")) {                                  // (int) x
                skip();
                int q = p;
                while (q < s.length() && Character.isJavaIdentifierPart(s.charAt(q))) q++;
                String t = s.substring(p, q);
                int k = "byte short int long float double char".indexOf(t);
                if (k >= 0 && t.length() > 2) {
                    p = q;
                    need(")");
                    Object v = unary();
                    if (v instanceof Character c) v = (int) c;
                    if (!(v instanceof Number n)) throw new Say("incompatible types");
                    if (t.equals("char")) return (char) n.intValue();
                    return num(t.equals("long") ? 'J' : t.toUpperCase().charAt(0), n);
                }
                p = from;
            }
            return postfix(primary());
        }
        String word() {
            skip();
            int q = p;
            while (p < s.length() && Character.isJavaIdentifierPart(s.charAt(p))) p++;
            if (q == p) throw new Say(p < s.length() ? "not understood here: " + s.substring(p) : "the expression isn't finished");
            return s.substring(q, p);
        }
        Object[] args() {
            List<Object> l = new ArrayList<>();
            if (!eat(")")) {
                do l.add(ternary()); while (eat(","));
                need(")");
            }
            return l.toArray();
        }
        Object primary() {
            skip();
            if (p >= s.length()) throw new Say("the expression isn't finished");
            char c = s.charAt(p);
            if (c == '(') { p++; Object v = ternary(); need(")"); return v; }
            if (c == '"' || c == '\'') {
                StringBuilder b = new StringBuilder();
                for (p++; ; p++) {
                    if (p >= s.length()) throw new Say("unclosed string literal");
                    char x = s.charAt(p);
                    if (x == c) break;
                    if (x == '\\') { x = s.charAt(++p); x = x == 'n' ? '\n' : x == 't' ? '\t' : x == 'r' ? '\r' : x == '0' ? 0 : x; }
                    b.append(x);
                }
                p++;
                return c == '"' ? (Object) b.toString() : (Object) b.charAt(0);
            }
            if (Character.isDigit(c) || c == '.') {
                int q = p;
                boolean hex = s.startsWith("0x", p);
                while (p < s.length() && (Character.isLetterOrDigit(s.charAt(p)) || s.charAt(p) == '_' || s.charAt(p) == '.'
                    || !hex && (s.charAt(p) == '-' || s.charAt(p) == '+') && "eE".indexOf(s.charAt(p - 1)) >= 0)) p++;
                String n = s.substring(q, p).replace("_", "").toLowerCase();
                if (hex) return n.endsWith("l") ? (Object) Long.parseLong(n.substring(2, n.length() - 1), 16) : (Object) (int) Long.parseLong(n.substring(2), 16);
                if (n.endsWith("l")) return Long.parseLong(n.substring(0, n.length() - 1));
                if (n.endsWith("f")) return Float.parseFloat(n.substring(0, n.length() - 1));
                if (n.endsWith("d")) return Double.parseDouble(n.substring(0, n.length() - 1));
                if (n.indexOf('.') >= 0 || n.indexOf('e') >= 0) return Double.parseDouble(n);
                return Integer.parseInt(n);
            }
            String w = word();
            if (w.equals("true")) return true;
            if (w.equals("false")) return false;
            if (w.equals("null")) return null;
            if (w.equals("new")) throw new Say("new isn't available in the debugger");
            if (eat("(")) {
                Object[] a = args();
                Object r = self instanceof Obj o ? o.$idleC(w, a) : NO;
                if (r == NO) r = program.call(cls, w, a);
                if (r == NO) throw new Say("cannot find symbol: method " + w + " with " + a.length + " arguments");
                return r;
            }
            Object v = variable(w);
            if (v != NO) return v;
            // Class.something
            if (eat(".")) {
                String m = word();
                if (eat("(")) {
                    Object[] a = args();
                    Object r = known(w, m, a);
                    if (r != NO) return r;
                    for (String c2 : classes) if (named(c2, w)) r = program.call(c2, m, a);
                    if (r == NO) r = program.call(w, m, a);
                    if (r != NO) return r;
                    throw new Say("cannot find symbol: " + w + "." + m);
                }
                if (w.equals("Integer")) return m.equals("MAX_VALUE") ? Integer.MAX_VALUE : Integer.MIN_VALUE;
                if (w.equals("Math")) return m.equals("PI") ? Math.PI : Math.E;
                for (String c2 : classes) if (named(c2, w)) { v = stat(c2, m); place = c2; }
                if (v == NO) { v = stat(w, m); place = w; }
                key = m;
                if (v != NO) return v;
                throw new Say("cannot find symbol: " + w + "." + m);
            }
            throw new Say("cannot find symbol: " + w);
        }
        static boolean named(String c, String w) { return c.equals(w) || c.endsWith("/" + w) || c.endsWith("$" + w); }
        Object postfix(Object v) {
            while (true) {
                if (eat("[")) {
                    Object i = ternary();
                    need("]");
                    if (v == null) throw new NullPointerException();
                    if (!v.getClass().isArray()) throw new Say("array required");
                    int k = ((Number) op("+", i, 0)).intValue(), n = Array.getLength(v);
                    if (k < 0 || k >= n) bad(k, n);
                    place = v;
                    key = k;
                    v = Array.get(v, k);
                } else if (eat(".")) {
                    String m = word();
                    if (v == null) throw new NullPointerException();
                    if (eat("(")) {
                        Object[] a = args();
                        Object r = v instanceof Obj o ? o.$idleC(m, a) : NO;
                        if (r == NO) r = library(v, m, a);
                        if (r == NO) throw new Say("the debugger can't call " + m + " on a " + simple(v));
                        v = r;
                    } else if (m.equals("length") && v.getClass().isArray()) v = Array.getLength(v);
                    else {
                        Object r = field(v, m);
                        if (r == NO) throw new Say("cannot find symbol: " + m);
                        place = v;
                        key = m;
                        v = r;
                    }
                } else return v;
            }
        }
        static boolean bool(Object v) {
            if (v instanceof Boolean b) return b;
            throw new Say("incompatible types: " + show(v, 0) + " isn't a boolean");
        }
        static Object op(String t, Object a, Object b) {
            if (t.equals("+") && (a instanceof String || b instanceof String)) return String.valueOf(a) + b;
            boolean same = t.equals("==") || t.equals("!=");
            if (a instanceof Character c) a = (int) c;
            if (b instanceof Character c) b = (int) c;
            if (!(a instanceof Number x) || !(b instanceof Number y)) {
                if (same) return (a instanceof Boolean ? a.equals(b) : a == b) == t.equals("==");
                if (a instanceof Boolean p && b instanceof Boolean q) {
                    if (t.equals("&")) return p & q;
                    if (t.equals("|")) return p | q;
                    if (t.equals("^")) return p ^ q;
                }
                throw new Say("bad operand types for " + t);
            }
            if (a instanceof Double || b instanceof Double || a instanceof Float || b instanceof Float) {
                double d = x.doubleValue(), e = y.doubleValue();
                boolean f = !(a instanceof Double || b instanceof Double);
                switch (t) {
                    case "+": return f ? (Object) (float) (d + e) : (Object) (d + e);
                    case "-": return f ? (Object) (float) (d - e) : (Object) (d - e);
                    case "*": return f ? (Object) (float) (d * e) : (Object) (d * e);
                    case "/": return f ? (Object) (float) (d / e) : (Object) (d / e);
                    case "%": return f ? (Object) (float) (d % e) : (Object) (d % e);
                    case "==": return d == e;
                    case "!=": return d != e;
                    case "<": return d < e;
                    case ">": return d > e;
                    case "<=": return d <= e;
                    case ">=": return d >= e;
                    default: throw new Say("bad operand types for " + t);
                }
            }
            long d = x.longValue(), e = y.longValue(), r;
            boolean l = a instanceof Long || b instanceof Long && !t.endsWith("<") && !t.endsWith(">>");
            switch (t) {
                case "+": r = d + e; break;
                case "-": r = d - e; break;
                case "*": r = d * e; break;
                case "/": r = div(d, e); break;
                case "%": r = rem(d, e); break;
                case "&": r = d & e; break;
                case "|": r = d | e; break;
                case "^": r = d ^ e; break;
                case "<<": r = l ? d << e : (int) d << (int) e; break;
                case ">>": r = l ? d >> e : (int) d >> (int) e; break;
                case ">>>": r = l ? d >>> e : (int) d >>> (int) e; break;
                case "==": return d == e;
                case "!=": return d != e;
                case "<": return d < e;
                case ">": return d > e;
                case "<=": return d <= e;
                case ">=": return d >= e;
                default: throw new Say("bad operand types for " + t);
            }
            return l ? (Object) r : (Object) (int) r;
        }
        static double d(Object o) { return ((Number) op("+", o, 0)).doubleValue(); }
        static int i(Object o) { return ((Number) op("+", o, 0)).intValue(); }
        static Object known(String c, String m, Object[] a) {
            if (c.equals("Math")) {
                boolean whole = a.length > 0 && !(a[0] instanceof Double || a[0] instanceof Float) && (a.length < 2 || !(a[1] instanceof Double || a[1] instanceof Float));
                if (a.length == 1) {
                    double x = d(a[0]);
                    switch (m) {
                        case "abs": return whole ? op(x < 0 ? "-" : "+", 0, a[0]) : (Object) Math.abs(x);
                        case "sqrt": return Math.sqrt(x);
                        case "sin": return Math.sin(x);
                        case "cos": return Math.cos(x);
                        case "tan": return Math.tan(x);
                        case "log": return Math.log(x);
                        case "log10": return Math.log10(x);
                        case "exp": return Math.exp(x);
                        case "floor": return Math.floor(x);
                        case "ceil": return Math.ceil(x);
                        case "round": return Math.round(x);
                        default: return NO;
                    }
                }
                if (a.length == 2) {
                    double x = d(a[0]), y = d(a[1]);
                    switch (m) {
                        case "max": return whole ? (x >= y ? a[0] : a[1]) : (Object) Math.max(x, y);
                        case "min": return whole ? (x <= y ? a[0] : a[1]) : (Object) Math.min(x, y);
                        case "pow": return Math.pow(x, y);
                        case "hypot": return Math.hypot(x, y);
                        case "atan2": return Math.atan2(x, y);
                        default: return NO;
                    }
                }
            }
            if (c.equals("Arrays") && m.equals("toString") && a.length == 1) return show(a[0], 0);
            if (c.equals("String") && m.equals("valueOf") && a.length == 1) return a[0] instanceof char[] x ? new String(x) : String.valueOf(a[0]);
            if (c.equals("Integer") && m.equals("parseInt") && a.length == 1) return Integer.parseInt((String) a[0]);
            if (c.equals("Double") && m.equals("parseDouble") && a.length == 1) return Double.parseDouble((String) a[0]);
            return NO;
        }
        static Object library(Object v, String m, Object[] a) {
            int n = a.length;
            Object x = n > 0 ? a[0] : null;
            if (n == 0 && m.equals("toString")) return v.toString();
            if (n == 0 && m.equals("hashCode")) return v.hashCode();
            if (n == 1 && m.equals("equals")) return v.equals(x);
            if (v instanceof CharSequence s) {
                String t = s.toString();
                switch (m + n) {
                    case "length0": return t.length();
                    case "isEmpty0": return t.isEmpty();
                    case "isBlank0": return t.isBlank();
                    case "trim0": return t.trim();
                    case "strip0": return t.strip();
                    case "toUpperCase0": return t.toUpperCase();
                    case "toLowerCase0": return t.toLowerCase();
                    case "toCharArray0": return t.toCharArray();
                    case "charAt1": return t.charAt(i(x));
                    case "substring1": return t.substring(i(x));
                    case "substring2": return t.substring(i(x), i(a[1]));
                    case "contains1": return t.contains((CharSequence) x);
                    case "startsWith1": return t.startsWith((String) x);
                    case "endsWith1": return t.endsWith((String) x);
                    case "indexOf1": return x instanceof Character c ? t.indexOf(c) : t.indexOf((String) x);
                    case "lastIndexOf1": return x instanceof Character c ? t.lastIndexOf(c) : t.lastIndexOf((String) x);
                    case "equalsIgnoreCase1": return t.equalsIgnoreCase((String) x);
                    case "compareTo1": return t.compareTo((String) x);
                    case "repeat1": return t.repeat(i(x));
                    case "split1": return t.split((String) x);
                    case "replace2": return x instanceof Character c ? t.replace(c, (Character) a[1]) : t.replace((String) x, (String) a[1]);
                    default: return NO;
                }
            }
            if (v instanceof Collection<?> c) {
                switch (m + n) {
                    case "size0": return c.size();
                    case "isEmpty0": return c.isEmpty();
                    case "contains1": return c.contains(x);
                    default:
                }
                if (v instanceof List<?> l) {
                    if (m.equals("get") && n == 1) return l.get(i(x));
                    if (m.equals("indexOf") && n == 1) return l.indexOf(x);
                }
                if (v instanceof java.util.Queue<?> q && n == 0 && m.equals("peek")) return q.peek();
                if (v instanceof java.util.Stack<?> q && n == 0 && m.equals("peek")) return q.peek();
                return NO;
            }
            if (v instanceof Map<?, ?> k) {
                switch (m + n) {
                    case "size0": return k.size();
                    case "isEmpty0": return k.isEmpty();
                    case "get1": return k.get(x);
                    case "containsKey1": return k.containsKey(x);
                    case "containsValue1": return k.containsValue(x);
                    case "keySet0": return k.keySet();
                    case "values0": return k.values();
                    default: return NO;
                }
            }
            if (v instanceof Enum<?> e && n == 0) { if (m.equals("name")) return e.name(); if (m.equals("ordinal")) return e.ordinal(); }
            if (v instanceof Number k && n == 0) { if (m.equals("intValue")) return k.intValue(); if (m.equals("doubleValue")) return k.doubleValue(); }
            if (v instanceof Throwable t && n == 0 && m.equals("getMessage")) return t.getMessage();
            if (v instanceof Map.Entry<?, ?> e && n == 0) { if (m.equals("getKey")) return e.getKey(); if (m.equals("getValue")) return e.getValue(); }
            return NO;
        }
    }
}
