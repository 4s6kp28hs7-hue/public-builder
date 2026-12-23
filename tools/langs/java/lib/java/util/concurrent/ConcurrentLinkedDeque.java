package java.util.concurrent;

import java.util.Collection;
import java.util.LinkedList;

public class ConcurrentLinkedDeque<E> extends LinkedList<E> {
    public ConcurrentLinkedDeque() { }
    public ConcurrentLinkedDeque(Collection<? extends E> c) { super(c); }
}
