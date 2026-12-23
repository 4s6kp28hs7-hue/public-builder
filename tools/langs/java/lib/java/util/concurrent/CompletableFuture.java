package java.util.concurrent;

import java.util.ArrayList;
import java.util.List;
import java.util.function.BiConsumer;
import java.util.function.BiFunction;
import java.util.function.Consumer;
import java.util.function.Function;
import java.util.function.Supplier;

public class CompletableFuture<T> implements Future<T> {
    private T value;
    private Throwable failed;
    private boolean done;
    private List<Runnable> after = new ArrayList<>();

    public static <U> CompletableFuture<U> supplyAsync(Supplier<U> s) { return supplyAsync(s, r -> new Thread(r).start()); }
    public static <U> CompletableFuture<U> supplyAsync(Supplier<U> s, Executor e) {
        CompletableFuture<U> f = new CompletableFuture<>();
        e.execute(() -> { try { f.complete(s.get()); } catch (Throwable x) { f.completeExceptionally(wrap(x)); } });
        return f;
    }
    public static CompletableFuture<Void> runAsync(Runnable r) { return supplyAsync(() -> { r.run(); return null; }); }
    public static CompletableFuture<Void> runAsync(Runnable r, Executor e) { return supplyAsync(() -> { r.run(); return null; }, e); }
    public static <U> CompletableFuture<U> completedFuture(U v) { CompletableFuture<U> f = new CompletableFuture<>(); f.complete(v); return f; }
    public static CompletableFuture<Void> allOf(CompletableFuture<?>... all) {
        CompletableFuture<Void> f = new CompletableFuture<>();
        int[] left = { all.length };
        Throwable[] bad = { null };
        if (all.length == 0) f.complete(null);
        for (CompletableFuture<?> x : all) x.whenDone(() -> {
            if (x.failed != null) bad[0] = x.failed;
            if (--left[0] == 0) { if (bad[0] != null) f.completeExceptionally(wrap(bad[0])); else f.complete(null); }
        });
        return f;
    }
    public static CompletableFuture<Object> anyOf(CompletableFuture<?>... all) {
        CompletableFuture<Object> f = new CompletableFuture<>();
        for (CompletableFuture<?> x : all) x.whenDone(() -> { if (x.failed != null) f.completeExceptionally(wrap(x.failed)); else f.complete(x.value); });
        return f;
    }
    private static Throwable wrap(Throwable e) { return e instanceof CompletionException ? e : new CompletionException(e); }
    private boolean end(T v, Throwable e) {
        List<Runnable> l;
        synchronized (this) {
            if (done) return false;
            value = v;
            failed = e;
            done = true;
            l = after;
            after = null;
            notifyAll();
        }
        for (Runnable r : l) r.run();
        return true;
    }
    private void whenDone(Runnable r) {
        synchronized (this) { if (!done) { after.add(r); return; } }
        r.run();
    }
    public boolean complete(T v) { return end(v, null); }
    public boolean completeExceptionally(Throwable e) { return end(null, e); }
    @Override public boolean cancel(boolean mayInterrupt) { return end(null, new CancellationException()); }
    @Override public boolean isCancelled() { return failed instanceof CancellationException; }
    @Override public boolean isDone() { return done; }
    public boolean isCompletedExceptionally() { return failed != null; }
    public T getNow(T other) { return done ? join() : other; }
    @Override public synchronized T get() throws InterruptedException, ExecutionException {
        while (!done) wait();
        return result();
    }
    @Override public synchronized T get(long time, TimeUnit unit) throws InterruptedException, ExecutionException, TimeoutException {
        long stop = System.currentTimeMillis() + unit.toMillis(time);
        while (!done) {
            long left = stop - System.currentTimeMillis();
            if (left <= 0) throw new TimeoutException();
            wait(left);
        }
        return result();
    }
    private T result() throws ExecutionException {
        if (failed instanceof CancellationException c) throw c;
        if (failed != null) throw new ExecutionException(failed instanceof CompletionException && failed.getCause() != null ? failed.getCause() : failed);
        return value;
    }
    public T join() {
        synchronized (this) { while (!done) { try { wait(); } catch (InterruptedException e) { } } }
        if (failed instanceof CancellationException c) throw c;
        if (failed != null) throw (CompletionException) wrap(failed);
        return value;
    }
    public <U> CompletableFuture<U> handle(BiFunction<? super T, Throwable, ? extends U> g) {
        CompletableFuture<U> f = new CompletableFuture<>();
        whenDone(() -> { try { f.complete(g.apply(value, failed)); } catch (Throwable x) { f.completeExceptionally(wrap(x)); } });
        return f;
    }
    public <U> CompletableFuture<U> thenApply(Function<? super T, ? extends U> g) {
        CompletableFuture<U> f = new CompletableFuture<>();
        whenDone(() -> {
            if (failed != null) { f.completeExceptionally(wrap(failed)); return; }
            try { f.complete(g.apply(value)); } catch (Throwable x) { f.completeExceptionally(wrap(x)); }
        });
        return f;
    }
    public <U> CompletableFuture<U> thenApplyAsync(Function<? super T, ? extends U> g) { return thenApply(g); }
    public CompletableFuture<Void> thenAccept(Consumer<? super T> g) { return thenApply(v -> { g.accept(v); return null; }); }
    public CompletableFuture<Void> thenRun(Runnable r) { return thenApply(v -> { r.run(); return null; }); }
    public <U> CompletableFuture<U> thenCompose(Function<? super T, ? extends CompletableFuture<U>> g) {
        CompletableFuture<U> f = new CompletableFuture<>();
        thenAccept(v -> {
            CompletableFuture<U> n = g.apply(v);
            n.whenDone(() -> { if (n.failed != null) f.completeExceptionally(wrap(n.failed)); else f.complete(n.value); });
        }).whenComplete((v, e) -> { if (e != null) f.completeExceptionally(e); });
        return f;
    }
    public <U, V> CompletableFuture<V> thenCombine(CompletableFuture<? extends U> o, BiFunction<? super T, ? super U, ? extends V> g) {
        return thenCompose(a -> o.thenApply(b -> (V) g.apply(a, b)));
    }
    public CompletableFuture<T> whenComplete(BiConsumer<? super T, ? super Throwable> g) {
        CompletableFuture<T> f = new CompletableFuture<>();
        whenDone(() -> {
            Throwable e = failed;
            try { g.accept(value, failed); } catch (Throwable x) { if (e == null) e = x; }
            if (e != null) f.completeExceptionally(wrap(e)); else f.complete(value);
        });
        return f;
    }
    public CompletableFuture<T> exceptionally(Function<Throwable, ? extends T> g) { return handle((v, e) -> e == null ? v : g.apply(e)); }
}
