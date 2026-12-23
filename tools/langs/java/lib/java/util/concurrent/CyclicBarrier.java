package java.util.concurrent;

public class CyclicBarrier {
    private final int parties;
    private final Runnable action;
    private int waiting, turn;
    public CyclicBarrier(int parties) { this(parties, null); }
    public CyclicBarrier(int parties, Runnable action) { this.parties = parties; this.action = action; }
    public int getParties() { return parties; }
    public synchronized int await() throws InterruptedException {
        int t = turn, index = parties - ++waiting;
        if (index == 0) {
            if (action != null) action.run();
            waiting = 0;
            turn++;
            notifyAll();
            return 0;
        }
        while (t == turn) wait();
        return index;
    }
}
