package java.util.concurrent;

import java.util.AbstractQueue;
import java.util.Collection;
import java.util.Iterator;
import java.util.LinkedList;

public class LinkedBlockingQueue<E> extends AbstractQueue<E> implements BlockingQueue<E> {
    private final LinkedList<E> list = new LinkedList<>();
    private final int capacity;
    public LinkedBlockingQueue() { this(Integer.MAX_VALUE); }
    public LinkedBlockingQueue(int capacity) { if (capacity <= 0) throw new IllegalArgumentException(); this.capacity = capacity; }
    public LinkedBlockingQueue(Collection<? extends E> c) { this(); addAll(c); }
    @Override public synchronized void put(E e) throws InterruptedException {
        if (e == null) throw new NullPointerException();
        while (list.size() >= capacity) wait();
        list.add(e);
        notifyAll();
    }
    @Override public synchronized boolean offer(E e) {
        if (e == null) throw new NullPointerException();
        if (list.size() >= capacity) return false;
        list.add(e);
        notifyAll();
        return true;
    }
    @Override public synchronized boolean offer(E e, long time, TimeUnit unit) throws InterruptedException {
        long end = System.currentTimeMillis() + unit.toMillis(time);
        while (list.size() >= capacity) {
            long left = end - System.currentTimeMillis();
            if (left <= 0) return false;
            wait(left);
        }
        return offer(e);
    }
    @Override public synchronized E take() throws InterruptedException {
        while (list.isEmpty()) wait();
        return poll();
    }
    @Override public synchronized E poll() {
        E e = list.pollFirst();
        if (e != null) notifyAll();
        return e;
    }
    @Override public synchronized E poll(long time, TimeUnit unit) throws InterruptedException {
        long end = System.currentTimeMillis() + unit.toMillis(time);
        while (list.isEmpty()) {
            long left = end - System.currentTimeMillis();
            if (left <= 0) return null;
            wait(left);
        }
        return poll();
    }
    @Override public synchronized E peek() { return list.peekFirst(); }
    @Override public int remainingCapacity() { return capacity - list.size(); }
    @Override public int drainTo(Collection<? super E> c) { return drainTo(c, Integer.MAX_VALUE); }
    @Override public synchronized int drainTo(Collection<? super E> c, int max) {
        int n = 0;
        while (n < max && !list.isEmpty()) { c.add(list.removeFirst()); n++; }
        if (n > 0) notifyAll();
        return n;
    }
    @Override public Iterator<E> iterator() { return list.iterator(); }
    @Override public int size() { return list.size(); }
    @Override public String toString() { return list.toString(); }
}
