package java.util;

public final class StringJoiner {
    private final String prefix, delimiter, suffix;
    private StringBuilder text;
    private String empty;
    public StringJoiner(CharSequence delimiter) { this(delimiter, "", ""); }
    public StringJoiner(CharSequence delimiter, CharSequence prefix, CharSequence suffix) {
        this.prefix = prefix.toString();
        this.delimiter = delimiter.toString();
        this.suffix = suffix.toString();
        empty = this.prefix + this.suffix;
    }
    public StringJoiner setEmptyValue(CharSequence v) { empty = v.toString(); return this; }
    public StringJoiner add(CharSequence s) {
        if (text == null) text = new StringBuilder(); else text.append(delimiter);
        text.append(String.valueOf(s));
        return this;
    }
    public StringJoiner merge(StringJoiner o) { if (o.text != null) add(o.text.toString()); return this; }
    public int length() { return toString().length(); }
    @Override public String toString() { return text == null ? empty : prefix + text + suffix; }
}
