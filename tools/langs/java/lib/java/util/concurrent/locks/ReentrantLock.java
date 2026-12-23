package java.util.concurrent.locks;

import java.util.LinkedList;
import java.util.concurrent.TimeUnit;

public class ReentrantLock implements Lock {
    private Thread owner;
    private int holds;
    public ReentrantLock() { }
    public ReentrantLock(boolean fair) { }
    @Override public void lock() {
        while (true) { try { lockInterruptibly(); return; } catch (InterruptedException e) { } }
    }
    @Override public synchronized void lockInterruptibly() throws InterruptedException {
        Thread t = Thread.currentThread();
        while (owner != null && owner != t) wait();
        owner = t;
        holds++;
    }
    @Override public synchronized boolean tryLock() {
        Thread t = Thread.currentThread();
        if (owner != null && owner != t) return false;
        owner = t;
        holds++;
        return true;
    }
    @Override public synchronized boolean tryLock(long time, TimeUnit unit) throws InterruptedException {
        long end = System.currentTimeMillis() + unit.toMillis(time);
        while (!tryLock()) {
            long left = end - System.currentTimeMillis();
            if (left <= 0) return false;
            wait(left);
        }
        return true;
    }
    @Override public synchronized void unlock() {
        if (owner != Thread.currentThread()) throw new IllegalMonitorStateException();
        if (--holds == 0) { owner = null; notifyAll(); }
    }
    public boolean isLocked() { return owner != null; }
    public boolean isHeldByCurrentThread() { return owner == Thread.currentThread(); }
    public int getHoldCount() { return isHeldByCurrentThread() ? holds : 0; }
    @Override public Condition newCondition() { return new Waiting(this); }

    private static final class Waiting implements Condition {
        private final ReentrantLock lock;
        private final LinkedList<boolean[]> queue = new LinkedList<>();
        Waiting(ReentrantLock lock) { this.lock = lock; }
        @Override public void await() throws InterruptedException { await(-1); }
        @Override public boolean await(long time, TimeUnit unit) throws InterruptedException { return await(Math.max(1, unit.toMillis(time))); }
        private boolean await(long ms) throws InterruptedException {
            boolean[] told = { false };
            queue.add(told);
            int n;
            synchronized (lock) {
                if (lock.owner != Thread.currentThread()) throw new IllegalMonitorStateException();
                n = lock.holds;
                lock.holds = 0;
                lock.owner = null;
                lock.notifyAll();
            }
            try {
                synchronized (told) { if (!told[0]) { if (ms < 0) told.wait(); else told.wait(ms); } }
            } finally {
                queue.remove(told);
                lock.lock();
                lock.holds = n;
            }
            return told[0];
        }
        @Override public void signal() {
            if (!lock.isHeldByCurrentThread()) throw new IllegalMonitorStateException();
            boolean[] t = queue.pollFirst();
            if (t != null) synchronized (t) { t[0] = true; t.notifyAll(); }
        }
        @Override public void signalAll() { while (!queue.isEmpty()) signal(); }
    }
}
