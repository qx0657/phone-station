package dev.phonestation;

import java.io.IOException;
import java.io.InputStream;
import java.util.LinkedHashMap;
import java.util.Map;
import java.util.Optional;
import java.util.UUID;
import java.util.function.BooleanSupplier;
import java.util.function.LongSupplier;

/** 一次只确认一个目标。首写之前先落下待核对标记，丢失回执时不自动重发。 */
final class SendCoordinator implements SendContract.Coordinator {
    static final class SendFault extends IOException {
        final SendContract.Fault fault;

        SendFault(SendContract.Fault fault) {
            super(fault == null ? "send" : fault.name());
            this.fault = fault == null ? SendContract.Fault.READ_FAILED : fault;
        }
    }

    private final SendContract.Journal journal;
    private final SendContract.Delivery delivery;
    private final BooleanSupplier master;
    private final LongSupplier clock;
    private final Object lock = new Object();
    private final Map<UUID, SendContract.State> states = new LinkedHashMap<>();
    private final Map<UUID, SendContract.SourceHandle> handles = new LinkedHashMap<>();
    private boolean journalHealthy = true;

    SendCoordinator(SendContract.Journal journal, SendContract.Delivery delivery, BooleanSupplier master, LongSupplier clock) {
        if (journal == null || delivery == null || master == null || clock == null) {
            throw new IllegalArgumentException("coordinator");
        }
        this.journal = journal;
        this.delivery = delivery;
        this.master = master;
        this.clock = clock;
        SendContract.Recovery recovery = journal.read();
        journalHealthy = recovery.status() == SendContract.StoreResult.OK;
        if (recovery.status() == SendContract.StoreResult.OK) {
            for (SendContract.Pending entry : recovery.entries()) {
                states.put(entry.id(), state(entry.id(), SendContract.Source.PICKER, SendContract.Phase.VERIFY,
                        SendContract.Fault.NONE, Optional.empty(), Optional.empty(), true, true));
            }
        }
    }

    static SendContract.Fault fileFault(String leaf, long bytes) {
        if (!legalLeaf(leaf)) {
            return SendContract.Fault.BAD_NAME;
        }
        try {
            SharePaths.phoneDownload(leaf);
        } catch (IllegalArgumentException error) {
            return SendContract.Fault.BAD_NAME;
        }
        if (bytes < 0) {
            return SendContract.Fault.UNKNOWN_SIZE;
        }
        if (bytes > Integer.MAX_VALUE) {
            return SendContract.Fault.TOO_LARGE;
        }
        return SendContract.Fault.NONE;
    }

    static String restoreToken(UUID id) {
        if (id == null) {
            throw new IllegalArgumentException("operation");
        }
        return id.toString();
    }

    int unresolved() {
        SendContract.Recovery recovery = journal.read();
        if (recovery.status() != SendContract.StoreResult.OK) {
            return 0;
        }
        return recovery.entries().size();
    }

    SendContract.StoreResult journalStatus() {
        return journal.read().status();
    }

    @Override
    public SendContract.State begin(SendContract.Source source) {
        if (source == null) {
            throw new IllegalArgumentException("source");
        }
        synchronized (lock) {
            if (inFlight()) {
                return remember(state(UUID.randomUUID(), source, SendContract.Phase.NOT_SENT,
                        SendContract.Fault.BUSY, Optional.empty(), Optional.empty(), false, journalHealthy));
            }
            SendContract.Phase phase = source == SendContract.Source.EXTERNAL
                    ? SendContract.Phase.INSPECTING : SendContract.Phase.PICKING;
            return remember(state(UUID.randomUUID(), source, phase, SendContract.Fault.NONE,
                    Optional.empty(), Optional.empty(), false, journalHealthy));
        }
    }

    @Override
    public SendContract.State inspect(UUID id, SendContract.Source source, SendContract.SourceHandle handle) {
        synchronized (lock) {
            SendContract.State current = states.get(id);
            if (current == null || current.phase() == SendContract.Phase.CANCELLED) {
                closeQuiet(handle);
                return current == null ? lost(id, source) : current;
            }
            if (current.phase() != SendContract.Phase.PICKING && current.phase() != SendContract.Phase.INSPECTING
                    && current.phase() != SendContract.Phase.REVIEW) {
                closeQuiet(handle);
                return current;
            }
        }
        SendContract.FileInfo info;
        try {
            info = handle.inspect();
        } catch (SendFault fault) {
            closeQuiet(handle);
            return rememberFault(id, fault.fault);
        } catch (IOException error) {
            closeQuiet(handle);
            return rememberFault(id, SendContract.Fault.READ_FAILED);
        }
        SendContract.Fault named = fileFault(info.leaf(), info.bytes());
        if (named != SendContract.Fault.NONE) {
            closeQuiet(handle);
            return rememberFault(id, named);
        }
        synchronized (lock) {
            SendContract.State current = states.get(id);
            if (current == null || (current.phase() != SendContract.Phase.PICKING && current.phase() != SendContract.Phase.INSPECTING
                    && current.phase() != SendContract.Phase.REVIEW)) {
                closeQuiet(handle);
                return current == null ? lost(id, source) : current;
            }
            closeQuiet(handles.put(id, handle));
            return remember(state(id, current.source(), SendContract.Phase.REVIEW, SendContract.Fault.NONE,
                    Optional.of(info), current.target(), false, journalHealthy));
        }
    }

    @Override
    public SendContract.State choose(UUID id, SendContract.Target target) {
        synchronized (lock) {
            SendContract.State current = states.get(id);
            if (current == null) {
                return lost(id, SendContract.Source.PICKER);
            }
            if (current.phase() != SendContract.Phase.PICKING && current.phase() != SendContract.Phase.INSPECTING
                    && current.phase() != SendContract.Phase.REVIEW) {
                return current;
            }
            if (target == null) {
                return remember(state(id, current.source(), current.phase(), SendContract.Fault.NO_TARGET,
                        current.file(), Optional.empty(), false, journalHealthy));
            }
            return remember(state(id, current.source(), current.phase(), SendContract.Fault.NONE,
                    current.file(), Optional.of(target), false, journalHealthy));
        }
    }

    @Override
    public SendContract.State confirm(SendContract.Draft expected) {
        if (expected == null) {
            throw new IllegalArgumentException("draft");
        }
        synchronized (lock) {
            SendContract.State current = states.get(expected.id());
            if (current == null) {
                return lost(expected.id(), expected.source());
            }
            if (current.phase() != SendContract.Phase.REVIEW) {
                return current;
            }
            if (current.file().isEmpty() || !sameFile(current.file().get(), expected.file()) || current.source() != expected.source()) {
                return remember(state(expected.id(), current.source(), SendContract.Phase.REVIEW, SendContract.Fault.CHANGED,
                        current.file(), Optional.empty(), false, journalHealthy));
            }
            if (!master.getAsBoolean()) {
                return remember(state(expected.id(), current.source(), SendContract.Phase.REVIEW, SendContract.Fault.PAUSED,
                        current.file(), Optional.empty(), false, journalHealthy));
            }
            SendContract.Target chosen = current.target().orElse(null);
            if (chosen == null || !chosen.equals(expected.target())) {
                return remember(state(expected.id(), current.source(), SendContract.Phase.NOT_SENT, SendContract.Fault.NO_TARGET,
                        current.file(), Optional.empty(), false, journalHealthy));
            }
            if (!targetStillReady(chosen)) {
                return remember(state(expected.id(), current.source(), SendContract.Phase.REVIEW, SendContract.Fault.CHANGED,
                        current.file(), Optional.empty(), false, journalHealthy));
            }
            remember(state(expected.id(), current.source(), SendContract.Phase.OPENING, SendContract.Fault.NONE,
                    current.file(), Optional.of(chosen), false, journalHealthy));
        }
        return deliver(expected);
    }

    @Override
    public SendContract.State cancelBeforeSend(UUID id) {
        synchronized (lock) {
            SendContract.State current = states.get(id);
            if (current == null) {
                return lost(id, SendContract.Source.PICKER);
            }
            if (current.phase() == SendContract.Phase.OPENING || current.phase() == SendContract.Phase.SENDING
                    || current.phase() == SendContract.Phase.AWAITING) {
                return current;
            }
            if (current.phase() != SendContract.Phase.PICKING && current.phase() != SendContract.Phase.INSPECTING
                    && current.phase() != SendContract.Phase.REVIEW) {
                return current;
            }
            closeQuiet(handles.remove(id));
            return remember(state(id, current.source(), SendContract.Phase.CANCELLED, SendContract.Fault.NONE,
                    current.file(), current.target(), false, journalHealthy));
        }
    }

    @Override
    public Optional<SendContract.State> current(UUID id) {
        synchronized (lock) {
            return Optional.ofNullable(states.get(id));
        }
    }

    /** 进行中的核对或发送。终态不占这条。 */
    Optional<SendContract.State> inflight() {
        synchronized (lock) {
            for (SendContract.State state : states.values()) {
                switch (state.phase()) {
                    case PICKING:
                    case INSPECTING:
                    case REVIEW:
                    case OPENING:
                    case SENDING:
                    case AWAITING:
                        return Optional.of(state);
                    default:
                        break;
                }
            }
            return Optional.empty();
        }
    }

    /** 本人核对后只移除本地提醒。进行中的发送不能移除，失败时原标记还在。 */
    SendContract.State acknowledge(UUID id) {
        synchronized (lock) {
            SendContract.State current = states.get(id);
            if (current == null) {
                return lost(id, SendContract.Source.PICKER);
            }
            if (current.phase() == SendContract.Phase.OPENING || current.phase() == SendContract.Phase.SENDING
                    || current.phase() == SendContract.Phase.AWAITING || current.phase() == SendContract.Phase.PICKING
                    || current.phase() == SendContract.Phase.INSPECTING || current.phase() == SendContract.Phase.REVIEW) {
                return current;
            }
            SendContract.StoreResult resolved = journal.resolve(id);
            if (resolved != SendContract.StoreResult.OK) {
                journalHealthy = false;
                return remember(state(id, current.source(), current.phase(), current.fault(),
                        current.file(), current.target(), current.mayHaveSent(), false));
            }
            journalHealthy = true;
            SendContract.Phase phase = current.phase() == SendContract.Phase.VERIFY
                    ? SendContract.Phase.CANCELLED : current.phase();
            return remember(state(id, current.source(), phase, SendContract.Fault.NONE,
                    current.file(), current.target(), current.mayHaveSent(), true));
        }
    }

    private SendContract.State deliver(SendContract.Draft expected) {
        SendContract.SourceHandle handle;
        synchronized (lock) {
            handle = handles.get(expected.id());
        }
        if (handle == null) {
            return finish(expected, SendContract.Phase.NOT_SENT, SendContract.Fault.READ_FAILED, false, false);
        }
        InputStream input = null;
        boolean writeAllowed = false;
        final boolean[] allowed = {false};
        final SendContract.Fault[] block = {SendContract.Fault.NONE};
        SendContract.Progress progress = new SendContract.Progress() {
            @Override
            public boolean beforeFirstWrite() {
                SendContract.Fault reason = recheck(expected);
                if (reason != SendContract.Fault.NONE) {
                    block[0] = reason;
                    return false;
                }
                String hint = expected.target().displayLabel();
                if (hint.length() > SendJournal.HINT_MAX) {
                    hint = hint.substring(0, SendJournal.HINT_MAX);
                }
                SendContract.Pending pending = new SendContract.Pending(1, expected.id(), Math.max(0, clock.getAsLong()),
                        expected.target().route(), hint);
                SendContract.StoreResult armed = journal.arm(pending);
                if (armed != SendContract.StoreResult.OK) {
                    block[0] = SendContract.Fault.JOURNAL;
                    synchronized (lock) {
                        journalHealthy = false;
                    }
                    return false;
                }
                allowed[0] = true;
                return true;
            }

            @Override
            public void awaitingReceipt() {
                synchronized (lock) {
                    SendContract.State current = states.get(expected.id());
                    if (current != null && current.phase() == SendContract.Phase.SENDING) {
                        remember(state(expected.id(), current.source(), SendContract.Phase.AWAITING, SendContract.Fault.NONE,
                                current.file(), current.target(), true, journalHealthy));
                    }
                }
            }
        };
        try {
            input = handle.openOnce();
            synchronized (lock) {
                SendContract.State current = states.get(expected.id());
                if (current != null) {
                    remember(state(expected.id(), current.source(), SendContract.Phase.SENDING, SendContract.Fault.NONE,
                            current.file(), current.target(), false, journalHealthy));
                }
            }
            SendContract.State sent = delivery.send(expected, input, progress);
            writeAllowed = allowed[0];
            if (block[0] == SendContract.Fault.JOURNAL) {
                return finish(expected, SendContract.Phase.NOT_SENT, SendContract.Fault.JOURNAL, false, false);
            }
            if (block[0] != SendContract.Fault.NONE) {
                return finish(expected, SendContract.Phase.REVIEW, block[0], false, true);
            }
            if (sent == null) {
                return finish(expected, writeAllowed ? SendContract.Phase.VERIFY : SendContract.Phase.NOT_SENT,
                        SendContract.Fault.INCOMPLETE, writeAllowed, !writeAllowed);
            }
            if (sent.phase() == SendContract.Phase.CONFIRMED && sent.mayHaveSent()) {
                return accept(expected, SendContract.Phase.CONFIRMED, SendContract.Fault.NONE);
            }
            if (sent.phase() == SendContract.Phase.REJECTED && sent.mayHaveSent()) {
                return accept(expected, SendContract.Phase.REJECTED, SendContract.Fault.REMOTE_REJECTED);
            }
            if (sent.mayHaveSent() || writeAllowed) {
                SendContract.Fault fault = sent.fault() == SendContract.Fault.NONE ? SendContract.Fault.INCOMPLETE : sent.fault();
                return finish(expected, SendContract.Phase.VERIFY, fault, true, false);
            }
            SendContract.Fault fault = sent.fault() == SendContract.Fault.NONE ? SendContract.Fault.CHANGED : sent.fault();
            return finish(expected, SendContract.Phase.NOT_SENT, fault, false, true);
        } catch (Exception error) {
            boolean maybe = allowed[0];
            return finish(expected, maybe ? SendContract.Phase.VERIFY : SendContract.Phase.NOT_SENT,
                    SendContract.Fault.INCOMPLETE, maybe, !maybe);
        } finally {
            if (input != null) {
                try {
                    input.close();
                } catch (IOException ignored) {
                    // 关闭失败不覆盖已经确认的结果。
                }
            }
            synchronized (lock) {
                closeQuiet(handles.remove(expected.id()));
            }
        }
    }

    private SendContract.Fault recheck(SendContract.Draft expected) {
        if (!master.getAsBoolean()) {
            return SendContract.Fault.PAUSED;
        }
        if (!targetStillReady(expected.target())) {
            return SendContract.Fault.CHANGED;
        }
        return SendContract.Fault.NONE;
    }

    private boolean targetStillReady(SendContract.Target target) {
        SendContract.Targets live;
        try {
            live = delivery.candidates();
        } catch (RuntimeException error) {
            return false;
        }
        if (live == null || live.availability() != SendContract.Availability.READY) {
            return false;
        }
        for (SendContract.Target candidate : live.choices()) {
            if (candidate.equals(target)) {
                return true;
            }
        }
        return false;
    }

    private SendContract.State accept(SendContract.Draft expected, SendContract.Phase phase, SendContract.Fault fault) {
        SendContract.StoreResult resolved = journal.resolve(expected.id());
        boolean healthy = resolved == SendContract.StoreResult.OK;
        synchronized (lock) {
            journalHealthy = healthy;
        }
        return finish(expected, phase, fault, true, false);
    }

    private SendContract.State finish(SendContract.Draft expected, SendContract.Phase phase, SendContract.Fault fault,
                                      boolean mayHaveSent, boolean clearTarget) {
        synchronized (lock) {
            return remember(state(expected.id(), expected.source(), phase, fault,
                    Optional.of(expected.file()), clearTarget ? Optional.empty() : Optional.of(expected.target()),
                    mayHaveSent, journalHealthy));
        }
    }

    private SendContract.State rememberFault(UUID id, SendContract.Fault fault) {
        synchronized (lock) {
            SendContract.State current = states.get(id);
            SendContract.Source source = current == null ? SendContract.Source.EXTERNAL : current.source();
            Optional<SendContract.FileInfo> file = current == null ? Optional.empty() : current.file();
            return remember(state(id, source, SendContract.Phase.NOT_SENT, fault, file, Optional.empty(), false, journalHealthy));
        }
    }

    private SendContract.State remember(SendContract.State next) {
        states.put(next.id(), next);
        return next;
    }

    private boolean inFlight() {
        for (SendContract.State state : states.values()) {
            if (state.phase() == SendContract.Phase.OPENING || state.phase() == SendContract.Phase.SENDING
                    || state.phase() == SendContract.Phase.AWAITING) {
                return true;
            }
        }
        return false;
    }

    private SendContract.State lost(UUID id, SendContract.Source source) {
        return state(id == null ? UUID.randomUUID() : id, source == null ? SendContract.Source.PICKER : source,
                SendContract.Phase.NOT_SENT, SendContract.Fault.CHANGED, Optional.empty(), Optional.empty(), false, journalHealthy);
    }

    private static SendContract.State state(UUID id, SendContract.Source source, SendContract.Phase phase, SendContract.Fault fault,
                                            Optional<SendContract.FileInfo> file, Optional<SendContract.Target> target,
                                            boolean mayHaveSent, boolean journalHealthy) {
        return new SendContract.State(id, source, phase, fault, file, target, mayHaveSent, journalHealthy);
    }

    private static boolean sameFile(SendContract.FileInfo left, SendContract.FileInfo right) {
        return left.leaf().equals(right.leaf()) && left.bytes() == right.bytes();
    }

    private static boolean legalLeaf(String leaf) {
        if (leaf == null || leaf.isEmpty() || ".".equals(leaf) || "..".equals(leaf)) {
            return false;
        }
        if (leaf.indexOf('/') >= 0 || leaf.indexOf('\\') >= 0 || leaf.indexOf('\0') >= 0) {
            return false;
        }
        for (int i = 0; i < leaf.length(); i++) {
            if (leaf.charAt(i) < 0x20) {
                return false;
            }
        }
        return true;
    }

    private static void closeQuiet(SendContract.SourceHandle handle) {
        if (handle == null) {
            return;
        }
        try {
            handle.close();
        } catch (Exception ignored) {
            // 迟到句柄关掉即可。
        }
    }
}
