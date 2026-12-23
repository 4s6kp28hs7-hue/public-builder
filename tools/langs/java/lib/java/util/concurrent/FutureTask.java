package java.util.concurrent;

public class FutureTask<V> implements Future<V>, Runnable {
    private final Callable<V> task;
    private V value;
    private Throwable failed;
    private boolean done, cancelled;

    public FutureTask(Callable<V> task) { this.task = task; }
    public FutureTask(Runnable task, V value) { this.task = () -> { task.run(); return value; }; }
    @Override public void run() {
        if (done) return;
        V v = null;
        Throwable e = null;
        try { v = task.call(); } catch (Throwable x) { e = x; }
        synchronized (this) {
            if (done) return;
            value = v;
            failed = e;
            done = true;
            notifyAll();
        }
    }
    @Override public synchronized boolean cancel(boolean mayInterrupt) {
        if (done) return false;
        done = cancelled = true;
        notifyAll();
        return true;
    }
    @Override public boolean isCancelled() { return cancelled; }
    @Override public boolean isDone() { return done; }
    @Override public synchronized V get() throws InterruptedException, ExecutionException {
        while (!done) wait();
        return result();
    }
    @Override public synchronized V get(long time, TimeUnit unit) throws InterruptedException, ExecutionException, TimeoutException {
        long end = System.currentTimeMillis() + unit.toMillis(time);
        while (!done) {
            long left = end - System.currentTimeMillis();
            if (left <= 0) throw new TimeoutException();
            wait(left);
        }
        return result();
    }
    private V result() throws ExecutionException {
        if (cancelled) throw new CancellationException();
        if (failed != null) throw new ExecutionException(failed);
        return value;
    }
}
