package java.util.concurrent;

public class Semaphore {
    private int permits;
    public Semaphore(int permits) { this.permits = permits; }
    public Semaphore(int permits, boolean fair) { this.permits = permits; }
    public void acquire() throws InterruptedException { acquire(1); }
    public synchronized void acquire(int n) throws InterruptedException { while (permits < n) wait(); permits -= n; }
    public synchronized boolean tryAcquire() { if (permits < 1) return false; permits--; return true; }
    public void release() { release(1); }
    public synchronized void release(int n) { permits += n; notifyAll(); }
    public synchronized int availablePermits() { return permits; }
}
