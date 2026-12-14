package dev.phonestation;

import java.io.IOException;
import java.util.List;
import java.util.Optional;

interface CleanContract {
    enum Mode { STANDARD, ENHANCED }
    enum BatchState { PREVIEW, RUNNING, COMPLETE, PARTIAL, FAILED, UNKNOWN }
    enum StepState { PENDING, RUNNING, COMPLETE, FAILED, UNKNOWN, SKIPPED }
    enum Code {
        INVALID, UNSUPPORTED, DENIED, EXPIRED, CONFLICT, NOT_FOUND, BUSY,
        IO, CORRUPT, TARGET_CHANGED, EXECUTION_FAILED, UNKNOWN
    }
    record Target(String packageName, long estimatedBytes, boolean own) {}
    record Preview(String previewId, String batchId, Mode mode, long expiresAtMs,
                   List<Target> targets) {}
    record Execute(String previewId, String batchId, Mode mode, boolean confirm,
                   List<String> packages) {}
    record Step(String packageName, long estimatedBytes, StepState state, Code code) {}
    record Receipt(int schema, String batchId, Mode mode, long revision,
                   BatchState state, List<Step> items, long updatedAtMs) {}
    record Entry(Execute request, Receipt receipt) {}
    record Rejection(Code code, String batchId, String message) {}
    interface TimeSource {
        long wallMs();
        long elapsedMs();
    }
    interface Host {
        List<Target> visible(Mode mode) throws IOException;
        void clear(Mode mode, Target target) throws IOException;
    }
    interface Store {
        Optional<Entry> read(String batchId) throws IOException;
        void create(Entry entry) throws IOException;
        void replace(long expectedRevision, Entry next) throws IOException;
        List<String> unfinished() throws IOException;
    }
    sealed interface Reply permits Offered, Report, Refused {}
    record Offered(Preview preview) implements Reply {}
    record Report(Receipt receipt) implements Reply {}
    record Refused(Rejection failure) implements Reply {}
    interface Service {
        Reply preview(Mode mode);
        Reply execute(Execute request);
        Reply status(String batchId);
    }
}
