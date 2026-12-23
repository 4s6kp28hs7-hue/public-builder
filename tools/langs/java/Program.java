package idle;

/** The program: idle.Go, written by java.part.js, extends it. */
public abstract class Program {
    public abstract void go(String[] args) throws Throwable;
    /** A static method of a class of the program, by name. */
    public Object call(String cls, String name, Object[] args) { return Rt.NO; }
    /** Changes a static field. */
    public boolean put(String cls, String name, Object value) { return false; }
    /** The static fields of a class: "type name", value, … */
    public Object[] statics(String cls) { return null; }
}
