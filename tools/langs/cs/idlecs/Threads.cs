// Threads, waits and timers with only one thread, the one of the page. A new thread is put in a list; when a thread waits
// (Join, Wait, a lock, a sleep of the main one…) the others run on top of it: first the work of the thread pool and the timers,
// then the threads that haven't started. A thread that has started must end before the ones below it go on, so two threads
// that wait for each other in turns can't go on: async/await has no such limit.
using System; using System.Collections.Generic; using System.Linq; using System.Reflection; using System.Runtime.CompilerServices; using System.Threading;
namespace IdleCS;

static class Threads {
    const BindingFlags S = BindingFlags.Static | BindingFlags.NonPublic | BindingFlags.Public, I = BindingFlags.Instance | BindingFlags.NonPublic | BindingFlags.Public;
    static readonly Assembly core = typeof(object).Assembly;
    delegate int Many(ReadOnlySpan<IntPtr> handles, bool all, int ms);
    static Func<bool> dispatch; static Func<long> due; static Func<IntPtr, int, bool, int> one; static Many many; static Func<IntPtr, IntPtr, int, int> signal;
    static Action<Thread> body; static Func<Thread, bool> alive; static Func<Thread, ThreadState> state; static readonly FieldInfo small = typeof(Thread).GetField("small_id", I); static FieldInfo current, scheduled, isScheduled, dueTime; static MethodInfo fire;

    static readonly List<Thread> waiting = []; static readonly HashSet<Thread> running = [], done = [];
    static readonly ConditionalWeakTable<object, int[]> pulses = [];
    static int sleeps; static bool warned;

    internal static void Start(Action<string, Delegate> set) {
        T D<T>(string type, string name, BindingFlags f = S) where T : Delegate => core.GetType("System.Threading." + type).GetMethods(f).Single(m => m.Name == name && Fits(m, typeof(T), f)).CreateDelegate<T>();
        dispatch = D<Func<bool>>("ThreadPoolWorkQueue", "Dispatch");
        var q = core.GetType("System.Threading.TimerQueue");
        isScheduled = q.GetField("_isScheduled", I); dueTime = q.GetField("_scheduledDueTimeMs", I); fire = q.GetMethod("FireNextTimers", I);
        due = D<Func<long>>("TimerQueue", "ShortestDueTime");
        one = D<Func<IntPtr, int, bool, int>>("WaitHandle", "WaitOneCore$old");
        many = D<Many>("WaitHandle", "WaitMultipleIgnoringSyncContextCore");
        signal = D<Func<IntPtr, IntPtr, int, int>>("WaitHandle", "SignalAndWaitCore$old");
        body = D<Action<Thread>>("Thread", "StartCallback", I);
        alive = D<Func<Thread, bool>>("Thread", "get_IsAlive$old", I);
        state = D<Func<Thread, ThreadState>>("Thread", "get_ThreadState$old", I);
        current = typeof(Thread).GetField("t_currentThread", S);
        scheduled = core.GetType("System.Threading.TimerQueue").GetField("s_scheduledTimers", S);
        set("MonitorWait", (Func<int, object, bool>)MonitorWait);
        set("MonitorPulse", (Action<object>)Pulse); set("MonitorPulseAll", (Action<object>)Pulse);
        set("WaitOne", (Func<IntPtr, int, bool, int>)((h, ms, t) => { int r = one(h, 0, t); return r != 258 || ms == 0 ? r : Until(ms, () => (r = one(h, 0, t)) != 258) ? r : 258; }));
        set("WaitMany", (Func<IntPtr[], bool, int, int>)((h, all, ms) => { int r = 258; return Until(ms, () => (r = many(h, all, 0)) != 258) ? r : 258; }));
        set("SignalAndWait", (Func<IntPtr, IntPtr, int, int>)((a, b, ms) => { int r = signal(a, b, 0); return r != 258 || ms == 0 ? r : Until(ms, () => (r = one(b, 0, false)) != 258) ? r : 258; }));
        set("ThreadStart", (Action<Thread>)(t => { waiting.Add(t); sleeps = 0; }));
        set("ThreadJoin", (Func<Thread, int, bool>)Join);
        set("ThreadAlive", (Func<Thread, bool>)(t => waiting.Contains(t) || running.Contains(t) || !done.Contains(t) && alive(t)));
        set("ThreadState", (Func<Thread, ThreadState>)(t => done.Contains(t) ? ThreadState.Stopped : waiting.Contains(t) || running.Contains(t) ? (t.IsBackground ? ThreadState.Background : ThreadState.Running) : state(t)));
        set("Sleep", (Action<int>)Sleep);
        set("ThreadYield", (Func<bool>)(() => { Check(); return Work(false); }));
    }
    static bool Fits(MethodInfo m, Type d, BindingFlags f) => m.GetParameters().Length == d.GetMethod("Invoke").GetParameters().Length - (f == I ? 1 : 0);
    static void Check() { if (Host.Exiting) throw new Host.ExitException(); }

    internal static void Reset() {
        waiting.Clear(); running.Clear(); done.Clear(); sleeps = 0; warned = false;
        (scheduled.GetValue(null) as System.Collections.IList)?.Clear();
        // what the last program left in the thread pool is thrown away
        try {
            var q = typeof(ThreadPool).GetField("s_workQueue", S).GetValue(null); var t = q.GetType();
            var tl = t.GetMethod("GetOrCreateThreadLocals", I).Invoke(q, null); var take = t.GetMethod("Dequeue", I);
            while (take.Invoke(q, [tl, false]) != null) { }
        } catch (Exception e) when (e is TargetInvocationException or NullReferenceException) { }
    }
    static long Now => Environment.TickCount64;

    // one round of what is ready: true if something was done
    static bool Work(bool start) {
        bool any = false;
        if (ThreadPool.PendingWorkItemCount > 0) {
            var me = Thread.CurrentThread;
            try { dispatch(); } finally { current.SetValue(null, me); }
            Check(); any = true;
        }
        if (due() <= Now) {
            // (not PumpTimerQueue of .NET: it can't be called again by what a timer runs)
            var l = (System.Collections.IList)scheduled.GetValue(null);
            for (int i = 0; i < l.Count; i++) {
                var t = l[i];
                if ((long)dueTime.GetValue(t) > Now) continue;
                isScheduled.SetValue(t, false); l.RemoveAt(i);
                try { fire.Invoke(t, BindingFlags.DoNotWrapExceptions, null, null, null); } catch (Exception e) when (!Host.Exiting && !Trace.IsExit(e)) { D.Off(); Trace.Report(e); Host.Exit(134); }
                break;
            }
            Check(); any = true;
        }
        if (!any && start && waiting.Count > 0) { Go(waiting[0]); any = true; }
        return any;
    }
    static void Go(Thread t) {
        waiting.Remove(t); running.Add(t);
        var me = Thread.CurrentThread;
        current.SetValue(null, t);
        small.SetValue(t, small.GetValue(me));            // for the locks it's always the same thread
        try { body(t); }
        catch (Exception e) when (!Host.Exiting && !Trace.IsExit(e)) { D.Off(); Trace.Report(e); current.SetValue(null, me); Host.Exit(134); }
        finally { current.SetValue(null, me); running.Remove(t); done.Add(t); }
        Check();
    }
    static void Idle(long until) {           // nothing to do before a timer or the end of the wait
        Host.Flush();
        long end = Math.Min(until, due());
        while (Now < end) Thread.SpinWait(200);
    }
    static bool Until(int ms, Func<bool> ready) {
        Check();
        long end = ms < 0 ? long.MaxValue : Now + ms;
        for (;;) {
            if (ready()) return true;
            if (Now >= end) return false;
            if (Work(true)) continue;
            if (end == long.MaxValue && due() == long.MaxValue)
                throw new InvalidOperationException(running.Count > 0
                    ? "These threads wait for each other. In Idle Pro threads run one at a time, and one that waits goes on only when the ones started after it have ended: use async/await (Task, SemaphoreSlim.WaitAsync, Channel) instead."
                    : "The program waits for something that can't happen any more: nothing else is running (a deadlock).");
            Idle(end);
        }
    }
    static void Pulse(object o) { if (!Monitor.IsEntered(o)) throw new SynchronizationLockException(); pulses.GetOrCreateValue1(o)[0]++; }
    static int[] GetOrCreateValue1(this ConditionalWeakTable<object, int[]> t, object o) => t.GetValue(o, _ => new int[1]);
    static bool MonitorWait(int ms, object o) {
        if (ms < -1) throw new ArgumentOutOfRangeException("millisecondsTimeout");
        if (!Monitor.IsEntered(o)) throw new SynchronizationLockException();
        var p = pulses.GetOrCreateValue1(o); int was = p[0];
        return Until(ms, () => p[0] != was);
    }
    static bool Join(Thread t, int ms) {
        if (!waiting.Contains(t) && !running.Contains(t) && !done.Contains(t)) throw new ThreadStateException("Thread has not been started.");
        if (waiting.Contains(t) && ms != 0) { Go(t); return true; }
        return Until(ms, () => done.Contains(t));
    }
    static void Sleep(int ms) {
        Check();
        long end = ms < 0 ? long.MaxValue : Now + ms;
        // the main thread that looks again and again if another one has finished: that one has to run now
        bool start = running.Count == 0 && ++sleeps >= 3 && waiting.Count > 0;
        if (running.Count > 0 && !warned && ++sleeps > 200) { warned = true; Host.Info("A thread sleeps in a loop and the others wait for its end: in Idle Pro threads run one at a time (async/await and Task.Delay do run together)."); }
        do { if (!Work(start)) Idle(end); } while (Now < end);
        Host.Flush();
    }
    // the main one has ended: the others, except the ones in the background
    internal static void Finish() { for (;;) { var t = waiting.FirstOrDefault(x => !x.IsBackground); if (t == null) return; Go(t); } }
}
