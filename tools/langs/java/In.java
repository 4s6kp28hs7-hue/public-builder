package idle;

import org.teavm.jso.JSBody;

/** The keyboard, for System.in. */
public final class In {
    private In() { }
    @JSBody(params = "more", script = "return globalThis.idleJava.read(more);")
    public static native int next(boolean more);
    @JSBody(params = {}, script = "return globalThis.idleJava.left();")
    public static native int left();
}
