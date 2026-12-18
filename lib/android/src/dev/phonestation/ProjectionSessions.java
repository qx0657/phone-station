package dev.phonestation;

import java.util.Optional;
import java.util.UUID;
import java.util.function.LongSupplier;

/** 标准模式投屏的会话状态。停止和释放都核对同一次占用，确认之前不是正在采集。 */
final class ProjectionSessions implements DeskContract.Projection {
    static final long VERIFY_STOP_MS = 3_000L;
    static final String INTENT_PREFIX = "phonestation://projection/";

    enum Arrival { BEGIN, IGNORE }

    private static final Object LOCK = new Object();
    private static final ProjectionSessions INSTANCE = new ProjectionSessions();
    private static LongSupplier clock = System::currentTimeMillis;
    private static Slot slot;

    private static final class Slot {
        final String id;
        final UUID instance;
        DeskContract.Use phase;
        boolean resourceHeld;
        boolean stopClaimed;
        boolean consentClaimed;
        long stopAt = -1L;
        Runnable hook;

        Slot(String id, UUID instance) {
            this.id = id;
            this.instance = instance;
            this.phase = DeskContract.Use.CONFIRMING;
        }

        DeskContract.SessionKey key() {
            return new DeskContract.SessionKey(DeskContract.Media.PROJECTION, id, instance);
        }
    }

    private ProjectionSessions() {}

    static DeskContract.Projection projection() {
        return INSTANCE;
    }

    static void clock(LongSupplier supplier) {
        synchronized (LOCK) {
            clock = supplier == null ? System::currentTimeMillis : supplier;
        }
    }

    static void confirming(String id) {
        if (id == null || id.isEmpty()) {
            return;
        }
        UUID adopted = ProjectionHandoff.instanceFor(id);
        synchronized (LOCK) {
            beginLocked(id, now(), adopted);
        }
    }

    static void capturing(String id) {
        synchronized (LOCK) {
            if (!idMatches(id)) {
                return;
            }
            if (slot.phase == DeskContract.Use.STOPPING || slot.phase == DeskContract.Use.VERIFY_STOP || terminal(slot.phase)) {
                return;
            }
            slot.resourceHeld = true;
            slot.phase = DeskContract.Use.ACTIVE;
        }
    }

    static void denied(String id) {
        finishTerminal(id, DeskContract.Use.DENIED);
    }

    static void failed(String id) {
        finishTerminal(id, DeskContract.Use.FAILED);
    }

    /** 释放证据。身份不符时不动当前会话。 */
    static void stopped(String id) {
        synchronized (LOCK) {
            if (!idMatches(id)) {
                return;
            }
            slot.resourceHeld = false;
            slot.stopClaimed = true;
            slot.phase = DeskContract.Use.STOPPED;
        }
    }

    /** 通知点击和自动拉起共用一次领取。第二次，或不是当前确认中的实例，返回 false 且不改状态。 */
    static boolean claimConsent(String id, UUID instance) {
        synchronized (LOCK) {
            if (!sameInstance(id, instance) || slot.phase != DeskContract.Use.CONFIRMING || slot.stopClaimed || slot.consentClaimed) {
                return false;
            }
            slot.consentClaimed = true;
            return true;
        }
    }

    /** 空 Intent、过期轮次或别的实例不能开始，也不能借机关掉当前会话。 */
    static Arrival acceptStart(String id, UUID instance) {
        synchronized (LOCK) {
            if (!sameInstance(id, instance) || slot.stopClaimed) {
                return Arrival.IGNORE;
            }
            if (slot.phase == DeskContract.Use.CONFIRMING || slot.phase == DeskContract.Use.STARTING) {
                return Arrival.BEGIN;
            }
            return Arrival.IGNORE;
        }
    }

    /** 只有当前仍在启动、采集、停止或待核对的实例可以响应 onStop 和停止通知。 */
    static boolean acceptOwnerStop(String id, UUID instance) {
        synchronized (LOCK) {
            if (!sameInstance(id, instance)) {
                return false;
            }
            return slot.phase == DeskContract.Use.STARTING
                    || slot.phase == DeskContract.Use.ACTIVE
                    || slot.phase == DeskContract.Use.STOPPING
                    || slot.phase == DeskContract.Use.VERIFY_STOP;
        }
    }

    /** 先按身份请求停止。只有资源已经不在手并且阶段是已停止时才返回 stopped。 */
    static String closeNow(String id) {
        requestStop(id);
        synchronized (LOCK) {
            if (!idMatches(id)) {
                return "";
            }
            if (slot.phase == DeskContract.Use.STOPPED && !slot.resourceHeld) {
                return "stopped";
            }
            return legacy(slot.phase);
        }
    }

    static String intentData(UUID instance) {
        if (instance == null) {
            throw new IllegalArgumentException("projection");
        }
        return INTENT_PREFIX + instance;
    }

    static UUID parseInstance(String data) {
        if (data == null || !data.startsWith(INTENT_PREFIX)) {
            return null;
        }
        try {
            return UUID.fromString(data.substring(INTENT_PREFIX.length()));
        } catch (IllegalArgumentException error) {
            return null;
        }
    }

    static void stopActive() {
        String id = activeId();
        if (!id.isEmpty()) {
            requestStop(id);
        }
    }

    static void requestStop(String id) {
        DeskContract.SessionKey key;
        Runnable hook;
        synchronized (LOCK) {
            if (!idMatches(id)) {
                return;
            }
            key = slot.key();
            hook = claimLocked();
        }
        runHook(key, hook);
    }

    static DeskContract.StopResult stop(DeskContract.SessionKey expected) {
        Runnable hook;
        DeskContract.StopResult result;
        synchronized (LOCK) {
            if (!same(expected)) {
                return DeskContract.StopResult.STALE;
            }
            if (slot.stopClaimed) {
                return DeskContract.StopResult.ALREADY_REQUESTED;
            }
            boolean held = slot.resourceHeld;
            boolean hadHook = slot.hook != null;
            hook = claimLocked();
            if (!held && slot.phase == DeskContract.Use.STOPPED) {
                result = DeskContract.StopResult.ACCEPTED;
            } else if (held && !hadHook) {
                slot.phase = DeskContract.Use.VERIFY_STOP;
                result = DeskContract.StopResult.NO_HOOK;
                hook = null;
            } else {
                result = DeskContract.StopResult.ACCEPTED;
            }
        }
        if (hook != null) {
            try {
                hook.run();
            } catch (RuntimeException error) {
                synchronized (LOCK) {
                    if (same(expected)) {
                        slot.phase = DeskContract.Use.VERIFY_STOP;
                    }
                }
                return DeskContract.StopResult.UNVERIFIED;
            }
        }
        return result;
    }

    /** 按渲染期会话停止。空身份直接过期，不调用停止。 */
    static SharingStopContract.ProjectionStopReport stopReport(DeskContract.SessionKey expected) {
        if (expected == null) {
            return new SharingStopContract.ProjectionStopReport(DeskContract.StopResult.STALE, usage().phase());
        }
        DeskContract.StopResult result = stop(expected);
        DeskContract.Use phase;
        synchronized (LOCK) {
            phase = usage().phase();
        }
        return new SharingStopContract.ProjectionStopReport(result, phase);
    }

    static void hook(Runnable value) {
        synchronized (LOCK) {
            if (slot != null && !terminal(slot.phase)) {
                slot.hook = value;
            }
        }
    }

    static void unhook(Runnable value) {
        synchronized (LOCK) {
            if (slot != null && slot.hook == value) {
                slot.hook = null;
            }
        }
    }

    static boolean stopRequested(String id) {
        synchronized (LOCK) {
            if (slot == null || id == null || !id.equals(slot.id)) {
                return true;
            }
            return slot.stopClaimed || slot.phase == DeskContract.Use.STOPPED
                    || slot.phase == DeskContract.Use.DENIED || slot.phase == DeskContract.Use.FAILED;
        }
    }

    static String activeId() {
        synchronized (LOCK) {
            if (slot == null || quiet(slot.phase)) {
                return "";
            }
            return slot.id;
        }
    }

    static String activeState() {
        synchronized (LOCK) {
            if (slot == null || quiet(slot.phase)) {
                return "";
            }
            return legacy(slot.phase);
        }
    }

    static boolean owns(String id) {
        synchronized (LOCK) {
            return idMatches(id) && slot.phase != DeskContract.Use.STOPPED;
        }
    }

    static Json status(String id) {
        synchronized (LOCK) {
            if (!idMatches(id) || slot.phase == DeskContract.Use.STOPPED) {
                return null;
            }
            return Json.obj().put("sessionId", id).put("state", legacy(slot.phase)).put("path", "projection");
        }
    }

    static UUID instanceFor(String id) {
        synchronized (LOCK) {
            if (!idMatches(id) || quiet(slot.phase)) {
                return null;
            }
            return slot.instance;
        }
    }

    static DeskContract.SessionKey keyFor(String id) {
        synchronized (LOCK) {
            if (!idMatches(id)) {
                return null;
            }
            return slot.key();
        }
    }

    /** 从认领停止起满 3 秒仍无释放证据时改为待核对。计时本身不释放资源。 */
    static void poll() {
        synchronized (LOCK) {
            if (slot == null || slot.phase != DeskContract.Use.STOPPING || slot.stopAt < 0) {
                return;
            }
            long elapsed = now() - slot.stopAt;
            if (elapsed >= VERIFY_STOP_MS) {
                slot.phase = DeskContract.Use.VERIFY_STOP;
            }
        }
    }

    static DeskContract.Usage usage() {
        synchronized (LOCK) {
            if (slot == null) {
                return new DeskContract.Usage(DeskContract.Media.PROJECTION, Optional.empty(),
                        DeskContract.Use.IDLE, Optional.empty(), false);
            }
            boolean canStop = !slot.stopClaimed && !terminal(slot.phase) && slot.phase != DeskContract.Use.IDLE;
            return new DeskContract.Usage(DeskContract.Media.PROJECTION, Optional.of(slot.key()),
                    slot.phase, Optional.empty(), canStop);
        }
    }

    static void reset() {
        synchronized (LOCK) {
            slot = null;
            clock = System::currentTimeMillis;
        }
    }

    @Override
    public Optional<DeskContract.SessionKey> begin(String id, long elapsedMillis) {
        synchronized (LOCK) {
            if (elapsedMillis < 0) {
                return Optional.empty();
            }
            Slot created = beginLocked(id, elapsedMillis, null);
            return created == null ? Optional.empty() : Optional.of(created.key());
        }
    }

    @Override
    public boolean attach(DeskContract.SessionKey expected, Runnable release) {
        synchronized (LOCK) {
            if (!same(expected) || blocked()) {
                return false;
            }
            if (slot.phase != DeskContract.Use.CONFIRMING && slot.phase != DeskContract.Use.STARTING) {
                return false;
            }
            slot.resourceHeld = true;
            slot.phase = DeskContract.Use.STARTING;
            if (slot.hook == null) {
                slot.hook = release;
            }
            return true;
        }
    }

    @Override
    public boolean advance(DeskContract.SessionKey expected, DeskContract.Use next, long elapsedMillis) {
        synchronized (LOCK) {
            if (!same(expected) || next == null || elapsedMillis < 0) {
                return false;
            }
            if (next == DeskContract.Use.STOPPED && slot.resourceHeld) {
                return false;
            }
            if (slot.phase == DeskContract.Use.STOPPING && next == DeskContract.Use.VERIFY_STOP) {
                if (elapsedMillis - slot.stopAt >= VERIFY_STOP_MS) {
                    slot.phase = DeskContract.Use.VERIFY_STOP;
                    return true;
                }
                return false;
            }
            if (slot.phase == DeskContract.Use.CONFIRMING && next == DeskContract.Use.STARTING) {
                slot.phase = next;
                return true;
            }
            if (slot.phase == DeskContract.Use.STARTING && next == DeskContract.Use.ACTIVE) {
                slot.resourceHeld = true;
                slot.phase = next;
                return true;
            }
            return false;
        }
    }

    @Override
    public boolean detach(DeskContract.SessionKey expected, Runnable release) {
        synchronized (LOCK) {
            if (!same(expected)) {
                return false;
            }
        }
        try {
            if (release != null) {
                release.run();
            }
        } catch (RuntimeException error) {
            synchronized (LOCK) {
                if (same(expected)) {
                    slot.phase = DeskContract.Use.VERIFY_STOP;
                }
            }
            return false;
        }
        synchronized (LOCK) {
            if (!same(expected)) {
                return false;
            }
            slot.resourceHeld = false;
            slot.phase = DeskContract.Use.STOPPED;
            return true;
        }
    }

    private static Slot beginLocked(String id, long elapsedMillis, UUID preferred) {
        if (id == null || id.isEmpty() || elapsedMillis < 0) {
            return null;
        }
        if (slot != null && blocked()) {
            return null;
        }
        UUID instance = preferred != null ? preferred : UUID.randomUUID();
        if (slot != null && id.equals(slot.id) && slot.phase == DeskContract.Use.CONFIRMING && !slot.resourceHeld) {
            return slot;
        }
        slot = new Slot(id, instance);
        return slot;
    }

    private static boolean blocked() {
        if (slot == null) {
            return false;
        }
        if (slot.resourceHeld) {
            return true;
        }
        return slot.phase == DeskContract.Use.ACTIVE
                || slot.phase == DeskContract.Use.STARTING
                || slot.phase == DeskContract.Use.STOPPING
                || slot.phase == DeskContract.Use.VERIFY_STOP;
    }

    /** 锁内只认领。没有资源时直接结束；有资源时停在停止中。 */
    private static Runnable claimLocked() {
        if (slot.stopClaimed) {
            return null;
        }
        slot.stopClaimed = true;
        slot.stopAt = now();
        Runnable hook = slot.hook;
        slot.hook = null;
        if (!slot.resourceHeld) {
            slot.phase = DeskContract.Use.STOPPED;
            return hook;
        }
        slot.phase = DeskContract.Use.STOPPING;
        return hook;
    }

    private static void runHook(DeskContract.SessionKey key, Runnable hook) {
        if (hook == null) {
            return;
        }
        try {
            hook.run();
        } catch (RuntimeException error) {
            synchronized (LOCK) {
                if (same(key)) {
                    slot.phase = DeskContract.Use.VERIFY_STOP;
                }
            }
        }
    }

    private static void finishTerminal(String id, DeskContract.Use phase) {
        synchronized (LOCK) {
            if (!idMatches(id)) {
                return;
            }
            slot.stopClaimed = true;
            if (slot.resourceHeld) {
                slot.phase = DeskContract.Use.VERIFY_STOP;
                return;
            }
            slot.phase = phase;
        }
    }

    private static boolean idMatches(String id) {
        return slot != null && id != null && id.equals(slot.id);
    }

    private static boolean same(DeskContract.SessionKey expected) {
        return slot != null && expected != null && slot.key().equals(expected);
    }

    private static boolean sameInstance(String id, UUID instance) {
        return idMatches(id) && instance != null && instance.equals(slot.instance);
    }

    private static boolean terminal(DeskContract.Use phase) {
        return phase == DeskContract.Use.STOPPED || phase == DeskContract.Use.DENIED
                || phase == DeskContract.Use.FAILED || phase == DeskContract.Use.EXPIRED;
    }

    private static boolean quiet(DeskContract.Use phase) {
        return terminal(phase);
    }

    private static long now() {
        return clock.getAsLong();
    }

    private static String legacy(DeskContract.Use phase) {
        switch (phase) {
            case CONFIRMING: return "confirming";
            case STARTING: return "starting";
            case ACTIVE: return "capturing";
            case STOPPING: return "stopping";
            case VERIFY_STOP: return "verify";
            case STOPPED: return "stopped";
            case DENIED: return "denied";
            case FAILED: return "failed";
            case EXPIRED: return "expired";
            default: return "";
        }
    }
}
