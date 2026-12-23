package java.util.concurrent.locks;

/** One lock for both: the threads take turns anyway. */
public class ReentrantReadWriteLock implements ReadWriteLock {
    private final ReentrantLock lock = new ReentrantLock();
    public ReentrantReadWriteLock() { }
    public ReentrantReadWriteLock(boolean fair) { }
    @Override public Lock readLock() { return lock; }
    @Override public Lock writeLock() { return lock; }
}
