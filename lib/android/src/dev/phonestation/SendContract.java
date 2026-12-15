package dev.phonestation;

import java.io.IOException;
import java.io.InputStream;
import java.util.List;
import java.util.Optional;
import java.util.UUID;

/** 单次把一个文件交给一台已确认的电脑。不保存文件正文，也不自行改选目标。 */
interface SendContract {
    enum Source { PICKER, EXTERNAL }
    enum Route { LOCAL, REMOTE }
    enum Availability { READY, NONE, UNVERIFIED, BUSY }
    enum Phase { PICKING, INSPECTING, REVIEW, OPENING, SENDING, AWAITING,
        CONFIRMED, NOT_SENT, REJECTED, VERIFY, CANCELLED }
    enum Fault { NONE, NO_FILE, MULTIPLE, INVALID_URI, READ_DENIED, READ_FAILED,
        UNKNOWN_SIZE, TOO_LARGE, BAD_NAME, NO_TARGET, AMBIGUOUS, CHANGED,
        PAUSED, BUSY, JOURNAL, INCOMPLETE, NO_PROGRESS, TIMED_OUT, DISCONNECTED,
        MISMATCH, REMOTE_REJECTED, INTERRUPTED, UNSUPPORTED }
    record Target(UUID binding, Route route, long generation, String displayLabel) {
        public Target {
            if (binding == null || route == null || generation < 0 || displayLabel == null || displayLabel.isEmpty()) {
                throw new IllegalArgumentException("target");
            }
        }
    }
    record Targets(Availability availability, List<Target> choices) {
        public Targets {
            if (availability == null) {
                throw new IllegalArgumentException("targets");
            }
            choices = choices == null ? List.of() : List.copyOf(choices);
            if (availability != Availability.READY && !choices.isEmpty()) {
                throw new IllegalArgumentException("targets");
            }
            if (availability == Availability.READY && choices.isEmpty()) {
                throw new IllegalArgumentException("targets");
            }
        }
    }
    record FileInfo(String leaf, long bytes) {
        public FileInfo {
            if (leaf == null) {
                throw new IllegalArgumentException("file");
            }
        }
    }
    record Draft(UUID id, Source source, FileInfo file, Target target) {
        public Draft {
            if (id == null || source == null || file == null || target == null) {
                throw new IllegalArgumentException("draft");
            }
        }
    }
    record State(UUID id, Source source, Phase phase, Fault fault,
                 Optional<FileInfo> file, Optional<Target> target,
                 boolean mayHaveSent, boolean journalHealthy) {
        public State {
            if (id == null || source == null || phase == null || fault == null) {
                throw new IllegalArgumentException("state");
            }
            file = file == null ? Optional.empty() : file;
            target = target == null ? Optional.empty() : target;
        }
    }
    record Pending(int schema, UUID id, long createdAtMillis, Route route, String targetHint) {
        public Pending {
            if (schema < 1 || id == null || createdAtMillis < 0 || route == null || targetHint == null) {
                throw new IllegalArgumentException("pending");
            }
        }
    }
    enum StoreResult { OK, FAILED, FULL, DAMAGED }
    record Recovery(StoreResult status, List<Pending> entries) {
        public Recovery {
            if (status == null) {
                throw new IllegalArgumentException("recovery");
            }
            entries = entries == null ? List.of() : List.copyOf(entries);
        }
    }
    interface Journal {
        StoreResult arm(Pending entry);
        StoreResult resolve(UUID id);
        Recovery read();
    }
    interface SourceHandle extends AutoCloseable {
        FileInfo inspect() throws IOException;
        InputStream openOnce() throws IOException;
        void close() throws IOException;
    }
    interface Progress {
        boolean beforeFirstWrite();
        void awaitingReceipt();
    }
    interface Delivery {
        Targets candidates();
        State send(Draft approved, InputStream input, Progress progress);
    }
    interface Coordinator {
        State begin(Source source);
        State inspect(UUID id, Source source, SourceHandle handle);
        State choose(UUID id, Target target);
        State confirm(Draft expected);
        State cancelBeforeSend(UUID id);
        Optional<State> current(UUID id);
    }
}
