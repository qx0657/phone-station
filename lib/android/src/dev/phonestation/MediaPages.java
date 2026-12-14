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
import java.util.concurrent.atomic.AtomicReference;

/** One page thread, eight queued reads, and one deadline per accepted read. */
public final class MediaPages {
    private static final AtomicReference<Thread> WORKER = new AtomicReference<>();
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

    public static void execute(Runnable job) {
        EXECUTOR.execute(job);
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
        int claims;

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
