package java.util.concurrent;

import java.util.ArrayList;
import java.util.Collection;
import java.util.LinkedList;
import java.util.List;

public final class Executors {
    private Executors() { }
    private static int pools;

    public static ExecutorService newFixedThreadPool(int n) { return new Pool(n, null); }
    public static ExecutorService newFixedThreadPool(int n, ThreadFactory f) { return new Pool(n, f); }
    public static ExecutorService newCachedThreadPool() { return new Pool(Integer.MAX_VALUE, null); }
    public static ExecutorService newSingleThreadExecutor() { return new Pool(1, null); }
    public static ExecutorService newWorkStealingPool() { return new Pool(4, null); }
    public static ExecutorService newVirtualThreadPerTaskExecutor() { return new Pool(Integer.MAX_VALUE, null); }
    public static ScheduledExecutorService newScheduledThreadPool(int n) { return new Pool(n, null); }
    public static ScheduledExecutorService newSingleThreadScheduledExecutor() { return new Pool(1, null); }
    public static ThreadFactory defaultThreadFactory() { return Thread::new; }

    private static final class Timed<V> extends FutureTask<V> implements ScheduledFuture<V> {
        Timed(Callable<V> c) { super(c); }
    }

    private static final class Pool implements ScheduledExecutorService {
        private final int max, number = ++pools;
        private final ThreadFactory factory;
        private final LinkedList<Runnable> queue = new LinkedList<>();
        private int threads, idle, timers, made;
        private boolean off;
        Pool(int max, ThreadFactory factory) {
            if (max <= 0) throw new IllegalArgumentException();
            this.max = max;
            this.factory = factory;
        }
        @Override public synchronized void execute(Runnable r) {
            if (r == null) throw new NullPointerException();
            if (off) throw new RejectedExecutionException("the executor was shut down");
            add(r);
        }
        private synchronized void add(Runnable r) {
            queue.add(r);
            if (idle >= queue.size()) { notifyAll(); return; }
            if (threads >= max) return;
            threads++;
            Thread t = factory == null ? new Thread(this::work) : factory.newThread(this::work);
            if (factory == null) t.setName("pool-" + number + "-thread-" + ++made);
            t.start();
        }
        private void work() {
            while (true) {
                Runnable r;
                synchronized (this) {
                    while (queue.isEmpty()) {
                        if (off && timers == 0) { threads--; notifyAll(); return; }
                        idle++;
                        try { wait(); } catch (InterruptedException e) { } finally { idle--; }
                    }
                    r = queue.removeFirst();
                }
                try { r.run(); } catch (Throwable e) {
                    Thread t = Thread.currentThread();
                    Thread.UncaughtExceptionHandler h = t.getUncaughtExceptionHandler();
                    if (h != null) h.uncaughtException(t, e);
                }
            }
        }
        @Override public synchronized void shutdown() { off = true; notifyAll(); }
        @Override public synchronized List<Runnable> shutdownNow() {
            List<Runnable> l = new ArrayList<>(queue);
            queue.clear();
            shutdown();
            return l;
        }
        @Override public boolean isShutdown() { return off; }
        @Override public boolean isTerminated() { return off && threads == 0 && timers == 0; }
        @Override public synchronized boolean awaitTermination(long time, TimeUnit unit) throws InterruptedException {
            long end = System.currentTimeMillis() + unit.toMillis(time);
            while (!isTerminated()) {
                long left = end - System.currentTimeMillis();
                if (left <= 0) return false;
                wait(Math.min(left, 1000000000L));
            }
            return true;
        }
        @Override public <T> Future<T> submit(Callable<T> task) { FutureTask<T> f = new FutureTask<>(task); execute(f); return f; }
        @Override public <T> Future<T> submit(Runnable task, T result) { FutureTask<T> f = new FutureTask<>(task, result); execute(f); return f; }
        @Override public Future<?> submit(Runnable task) { return submit(task, null); }
        @Override public <T> List<Future<T>> invokeAll(Collection<? extends Callable<T>> tasks) throws InterruptedException {
            List<Future<T>> l = new ArrayList<>();
            for (Callable<T> t : tasks) l.add(submit(t));
            for (Future<T> f : l) { try { f.get(); } catch (ExecutionException | CancellationException e) { } }
            return l;
        }
        @Override public <T> T invokeAny(Collection<? extends Callable<T>> tasks) throws InterruptedException, ExecutionException {
            ExecutionException last = null;
            for (Callable<T> t : tasks) { try { return submit(t).get(); } catch (ExecutionException e) { last = e; } }
            throw last == null ? new ExecutionException(new IllegalArgumentException()) : last;
        }
        // period: 0 once, > 0 at a fixed rate, < 0 with a pause after every run
        private <V> ScheduledFuture<V> later(Callable<V> task, long delay, long period) {
            synchronized (this) { if (off) throw new RejectedExecutionException("the executor was shut down"); timers++; }
            Timed<V> all = new Timed<>(task);
            Thread t = new Thread(() -> {
                try {
                    Thread.sleep(delay);
                    if (period == 0) { if (!all.isDone()) add(all); return; }
                    while (!all.isDone() && !off) {
                        FutureTask<V> one = new FutureTask<>(task);
                        add(one);
                        if (period < 0) one.get();
                        Thread.sleep(Math.abs(period));
                    }
                } catch (InterruptedException | ExecutionException e) { all.cancel(false); }
                finally { synchronized (this) { timers--; notifyAll(); } }
            });
            t.start();
            return all;
        }
        @Override public ScheduledFuture<?> schedule(Runnable task, long delay, TimeUnit unit) { return later(() -> { task.run(); return null; }, unit.toMillis(delay), 0); }
        @Override public <V> ScheduledFuture<V> schedule(Callable<V> task, long delay, TimeUnit unit) { return later(task, unit.toMillis(delay), 0); }
        @Override public ScheduledFuture<?> scheduleAtFixedRate(Runnable task, long first, long period, TimeUnit unit) {
            return later(() -> { task.run(); return null; }, unit.toMillis(first), Math.max(1, unit.toMillis(period)));
        }
        @Override public ScheduledFuture<?> scheduleWithFixedDelay(Runnable task, long first, long delay, TimeUnit unit) {
            return later(() -> { task.run(); return null; }, unit.toMillis(first), -Math.max(1, unit.toMillis(delay)));
        }
    }
}
