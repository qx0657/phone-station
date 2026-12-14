package dev.phonestation;

import java.util.List;
import java.util.concurrent.ArrayBlockingQueue;
import java.util.concurrent.Callable;
import java.util.concurrent.CancellationException;
import java.util.concurrent.CopyOnWriteArrayList;
import java.util.concurrent.ExecutionException;
import java.util.concurrent.FutureTask;
import java.util.concurrent.RejectedExecutionException;
import java.util.concurrent.ScheduledFuture;
import java.util.concurrent.ScheduledThreadPoolExecutor;
import java.util.concurrent.ThreadPoolExecutor;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.TimeoutException;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.concurrent.atomic.AtomicLong;
import java.util.concurrent.atomic.AtomicReference;
import java.util.function.Consumer;
import java.nio.charset.StandardCharsets;

/** One page thread, eight queued reads, and one deadline per accepted read. */
public final class MediaPages {
    private static final AtomicReference<Thread> WORKER = new AtomicReference<>();
    private static final AtomicLong CLOCK_OFFSET = new AtomicLong();
    private static final CopyOnWriteArrayList<PageBudget> ACTIVE = new CopyOnWriteArrayList<>();
    static final long LINK_BUDGET_NANOS = TimeUnit.SECONDS.toNanos(45);
    private static final ThreadLocal<PageBudget> BOUND = new ThreadLocal<>();
    private static final ThreadPoolExecutor EXECUTOR = new ThreadPoolExecutor(
            1, 1, 0L, TimeUnit.MILLISECONDS, new ArrayBlockingQueue<>(8),
            runnable -> {
                Thread thread = new Thread(() -> {
                    WORKER.set(Thread.currentThread());
                    runnable.run();
                }, "media-page");
                thread.setDaemon(true);
                return thread;
            },
            new ThreadPoolExecutor.AbortPolicy());
    private static final ScheduledThreadPoolExecutor CLOCK = new ScheduledThreadPoolExecutor(1, runnable -> {
        Thread thread = new Thread(runnable, "media-page-clock");
        thread.setDaemon(true);
        return thread;
    });

    static {
        CLOCK.setRemoveOnCancelPolicy(true);
    }

    private MediaPages() {}

    /** In-process queue probe. The link uses {@link #submit}. */
    public static void execute(Runnable job) {
        EXECUTOR.execute(job);
    }

    /**
     * Queue one gallery read and return to the caller. Busy, timeout, cancellation, and a gallery
     * fault are already encoded tool errors. Only an unexpected failure is reported through {@code failed}.
     * The returned cancel is idempotent and does not send a second result.
     */
    public static Runnable submit(Callable<byte[]> work, Consumer<byte[]> complete, Consumer<Exception> failed) {
        if (work == null || complete == null || failed == null) {
            throw new IllegalArgumentException("submit");
        }
        AtomicBoolean settled = new AtomicBoolean();
        PageBudget budget = new PageBudget(now() + LINK_BUDGET_NANOS);
        FutureTask<byte[]> task = new FutureTask<>(() -> {
            Thread.interrupted();
            BOUND.set(budget);
            try {
                budget.check();
                byte[] value = work.call();
                settle(budget);
                finishSubmit(settled, complete, value);
                return value;
            } catch (GalleryContract.Fault fault) {
                finishSubmit(settled, complete, galleryError(fault.code));
                return null;
            } catch (Exception error) {
                finishFailed(settled, failed, error);
                return null;
            } finally {
                BOUND.remove();
                Thread.interrupted();
                ACTIVE.remove(budget);
            }
        });
        ACTIVE.add(budget);
        try {
            EXECUTOR.execute(task);
        } catch (RejectedExecutionException rejected) {
            ACTIVE.remove(budget);
            finishSubmit(settled, complete, galleryError(GalleryContract.Code.BUSY));
            return () -> { };
        }
        long delay = Math.max(0L, budget.deadlineNanos() - System.nanoTime());
        ScheduledFuture<?> timer = CLOCK.schedule(() -> budget.due(), delay, TimeUnit.NANOSECONDS);
        budget.onDue = () -> {
            timer.cancel(false);
            if (!settled.compareAndSet(false, true)) {
                return;
            }
            budget.expire(task);
            ACTIVE.remove(budget);
            try {
                complete.accept(galleryError(GalleryContract.Code.TIMEOUT));
            } catch (RuntimeException ignored) {
                // The connection is already gone.
            }
        };
        return () -> {
            if (!settled.compareAndSet(false, true)) {
                return;
            }
            timer.cancel(false);
            budget.cancel(task);
            ACTIVE.remove(budget);
            try {
                complete.accept(galleryError(GalleryContract.Code.CANCELLED));
            } catch (RuntimeException ignored) {
                // A second cancel does not send another result.
            }
        };
    }

    /** Moves the link deadline clock. Pending reads whose 45 second budget is due end once. */
    static void advance(long nanos) {
        if (nanos < 0) {
            throw new IllegalArgumentException("clock");
        }
        CLOCK_OFFSET.addAndGet(nanos);
        for (PageBudget budget : ACTIVE) {
            Runnable due = budget.onDue;
            if (due != null && now() >= budget.deadlineNanos()) {
                CLOCK.execute(due);
            }
        }
    }

    static void resetClock() {
        CLOCK_OFFSET.set(0);
    }

    /** Small tool error used when a finished frame is larger than the link allows. */
    public static byte[] resultTooLarge() {
        return galleryError(GalleryContract.Code.RESULT_TOO_LARGE);
    }

    private static long now() {
        return System.nanoTime() + CLOCK_OFFSET.get();
    }

    private static byte[] galleryError(GalleryContract.Code code) {
        return McpProtocol.toolError(new GalleryContract.Fault(code)).emit().getBytes(StandardCharsets.UTF_8);
    }

    private static void finishSubmit(AtomicBoolean settled, Consumer<byte[]> complete, byte[] body) {
        if (!settled.compareAndSet(false, true)) {
            return;
        }
        try {
            complete.accept(body);
        } catch (RuntimeException ignored) {
            // One result was already chosen.
        }
    }

    private static void finishFailed(AtomicBoolean settled, Consumer<Exception> failed, Exception error) {
        if (!settled.compareAndSet(false, true)) {
            return;
        }
        try {
            failed.accept(error);
        } catch (RuntimeException ignored) {
            // The connection records the failure once.
        }
    }

    static boolean onWorker() {
        return Thread.currentThread() == WORKER.get();
    }

    static Thread worker() {
        return WORKER.get();
    }

    static int scheduledDeadlines() {
        return CLOCK.getQueue().size();
    }

    static PageBudget budget(long deadlineNanos) {
        return new PageBudget(deadlineNanos);
    }

    static PageBudget legacyBudget() {
        return budget(System.nanoTime() + TimeUnit.MINUTES.toNanos(10));
    }

    static PageBudget current() {
        return BOUND.get();
    }

    /** True when this thread has no ticket, or the ticket can still publish. */
    static boolean accepting() {
        PageBudget budget = BOUND.get();
        return budget == null || budget.accepting();
    }

    static void abandon() {
        PageBudget budget = BOUND.get();
        if (budget != null) {
            budget.abandoned = true;
        }
    }

    static <T> T call(PageBudget budget, Callable<T> work) {
        if (budget == null || work == null) {
            throw new GalleryContract.Fault(GalleryContract.Code.INVALID_REQUEST);
        }
        if (onWorker()) {
            budget.check();
            return invoke(work);
        }
        long remaining = budget.deadlineNanos() - System.nanoTime();
        if (remaining <= 0) {
            budget.expire(null);
            throw new GalleryContract.Fault(GalleryContract.Code.TIMEOUT);
        }
        FutureTask<T> task = new FutureTask<>(() -> {
            Thread.interrupted();
            BOUND.set(budget);
            try {
                budget.check();
                T value = invoke(work);
                settle(budget);
                return value;
            } finally {
                BOUND.remove();
                Thread.interrupted();
            }
        });
        ScheduledFuture<?> timer = null;
        try {
            EXECUTOR.execute(task);
            timer = CLOCK.schedule(() -> budget.expire(task), remaining, TimeUnit.NANOSECONDS);
            return task.get(remaining + TimeUnit.SECONDS.toNanos(2), TimeUnit.NANOSECONDS);
        } catch (RejectedExecutionException rejected) {
            throw new GalleryContract.Fault(GalleryContract.Code.BUSY);
        } catch (CancellationException cancelled) {
            if (budget.state.get() == State.CANCELLED) {
                throw new GalleryContract.Fault(GalleryContract.Code.CANCELLED);
            }
            if (budget.state.get() == State.PENDING) {
                budget.expire(null);
            }
            throw new GalleryContract.Fault(GalleryContract.Code.TIMEOUT);
        } catch (TimeoutException timeout) {
            budget.expire(task);
            throw new GalleryContract.Fault(GalleryContract.Code.TIMEOUT);
        } catch (InterruptedException interrupted) {
            Thread.currentThread().interrupt();
            budget.cancel(task);
            throw new GalleryContract.Fault(GalleryContract.Code.CANCELLED);
        } catch (ExecutionException error) {
            Throwable cause = error.getCause();
            if (cause instanceof RuntimeException runtime) {
                throw runtime;
            }
            if (cause instanceof Error failure) {
                throw failure;
            }
            throw new GalleryContract.Fault(GalleryContract.Code.SOURCE_UNAVAILABLE);
        } finally {
            if (timer != null) {
                timer.cancel(false);
            }
        }
    }

    private static <T> T invoke(Callable<T> work) {
        try {
            return work.call();
        } catch (RuntimeException | Error error) {
            throw error;
        } catch (Exception error) {
            throw new GalleryContract.Fault(GalleryContract.Code.SOURCE_UNAVAILABLE);
        }
    }

    private static void settle(PageBudget budget) {
        if (budget.abandoned) {
            budget.finish(State.FAILED);
            return;
        }
        if (budget.state.get() == State.PENDING) {
            budget.claimSuccess();
        }
    }

    enum State { PENDING, SUCCESS, FAILED, TIMEOUT, CANCELLED }

    static final class PageBudget implements GalleryContract.Budget {
        private final long deadlineNanos;
        private final AtomicReference<State> state = new AtomicReference<>(State.PENDING);
        private final List<Runnable> hooks = new CopyOnWriteArrayList<>();
        private final AtomicBoolean delivered = new AtomicBoolean();
        volatile boolean abandoned;
        volatile Runnable onDue;
        int claims;

        void due() {
            Runnable run = onDue;
            if (run != null) {
                run.run();
            }
        }

        PageBudget(long deadlineNanos) {
            this.deadlineNanos = deadlineNanos;
        }

        public long deadlineNanos() {
            return deadlineNanos;
        }

        boolean accepting() {
            return !abandoned && state.get() == State.PENDING && System.nanoTime() < deadlineNanos;
        }

        boolean succeeded() {
            return state.get() == State.SUCCESS;
        }

        public void check() {
            State now = state.get();
            if (now == State.CANCELLED) {
                throw new GalleryContract.Fault(GalleryContract.Code.CANCELLED);
            }
            if (now == State.TIMEOUT || System.nanoTime() >= deadlineNanos) {
                if (finish(State.TIMEOUT)) {
                    fire();
                }
                throw new GalleryContract.Fault(GalleryContract.Code.TIMEOUT);
            }
            if (now == State.FAILED) {
                throw new GalleryContract.Fault(GalleryContract.Code.CANCELLED);
            }
        }

        public void claimSuccess() {
            check();
            if (!finish(State.SUCCESS)) {
                check();
                throw new GalleryContract.Fault(GalleryContract.Code.BUSY);
            }
            claims++;
        }

        public GalleryContract.Registration onCancel(Runnable action) {
            if (action == null) {
                throw new GalleryContract.Fault(GalleryContract.Code.INVALID_REQUEST);
            }
            State now = state.get();
            if (now == State.CANCELLED || now == State.TIMEOUT) {
                action.run();
                return () -> { };
            }
            hooks.add(action);
            return () -> hooks.remove(action);
        }

        void expire(Runnable task) {
            if (task != null) {
                EXECUTOR.remove(task);
            }
            boolean won = finish(State.TIMEOUT);
            if (won) {
                fire();
            }
            if (task != null) {
                taskCancel(task);
            }
        }

        void cancel(Runnable task) {
            if (task != null) {
                EXECUTOR.remove(task);
            }
            boolean won = finish(State.CANCELLED);
            if (task != null) {
                taskCancel(task);
            }
            if (won) {
                fire();
            }
        }

        boolean deliver(Runnable send) {
            if (send == null || state.get() != State.SUCCESS) {
                return false;
            }
            if (!delivered.compareAndSet(false, true)) {
                return false;
            }
            send.run();
            return true;
        }

        private boolean finish(State next) {
            return state.compareAndSet(State.PENDING, next);
        }

        private void fire() {
            for (Runnable hook : hooks) {
                hook.run();
            }
        }

        private static void taskCancel(Runnable task) {
            if (task instanceof FutureTask<?> future) {
                future.cancel(false);
            }
        }
    }
}
