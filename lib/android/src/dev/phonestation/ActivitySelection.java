package dev.phonestation;

import java.util.function.Function;

/** 活动选择的代际。只保留最新一次只读查询，不触发业务操作。 */
final class ActivitySelection {
    static final String MISSING = "没有这张回执";

    static final class Ticket {
        final long generation;
        final int page;
        final String id;
        final String anchor;

        Ticket(long generation, int page, String id, String anchor) {
            this.generation = generation;
            this.page = page;
            this.id = id;
            this.anchor = anchor;
        }
    }

    static final class Saved {
        final int page;
        final String id;
        final String anchor;

        Saved(int page, String id, String anchor) {
            this.page = page;
            this.id = id;
            this.anchor = anchor;
        }
    }

    static final class Reply {
        final String id;
        final boolean failed;
        final boolean dropped;

        private Reply(String id, boolean failed, boolean dropped) {
            this.id = id;
            this.failed = failed;
            this.dropped = dropped;
        }

        static Reply found(String id) { return new Reply(id, false, false); }
        static Reply failed() { return new Reply(null, true, false); }
        static Reply dropped() { return new Reply(null, false, true); }
    }

    private final int activityPage;
    private long generation;
    private int page;
    private String selectedId;
    private String anchor = "";
    private String notice = "";
    private Ticket pending;
    private boolean running;
    private boolean closed;

    ActivitySelection(int activityPage) {
        this.activityPage = activityPage;
    }

    synchronized int page() { return page; }
    synchronized String selectedId() { return selectedId; }
    synchronized String notice() { return notice; }
    synchronized String anchor() { return anchor; }

    synchronized void anchor(String value) {
        anchor = value == null ? "" : value;
    }

    synchronized Ticket showPage(int next) {
        if (closed) {
            return null;
        }
        generation++;
        page = next;
        notice = "";
        selectedId = null;
        if (next != activityPage) {
            pending = null;
            return new Ticket(generation, page, null, anchor);
        }
        pending = new Ticket(generation, page, null, anchor);
        return pending;
    }

    synchronized Ticket select(String id) {
        if (closed) {
            return null;
        }
        generation++;
        selectedId = id;
        notice = "";
        pending = new Ticket(generation, page, id, anchor);
        return pending;
    }

    synchronized Ticket restore(int restoredPage, String id, String restoredAnchor) {
        if (closed) {
            return null;
        }
        page = restoredPage;
        anchor = restoredAnchor == null ? "" : restoredAnchor;
        selectedId = restoredPage == activityPage ? id : null;
        notice = "";
        generation++;
        pending = new Ticket(generation, page, selectedId, anchor);
        return pending;
    }

    synchronized Saved save() {
        return new Saved(page, selectedId, anchor);
    }

    synchronized boolean claim() {
        if (closed || running || pending == null) {
            return false;
        }
        running = true;
        return true;
    }

    synchronized Ticket take() {
        Ticket next = pending;
        pending = null;
        return next;
    }

    synchronized boolean stillPending() {
        return !closed && pending != null;
    }

    synchronized void release() {
        running = false;
    }

    synchronized boolean accept(Ticket ticket, boolean alive) {
        if (ticket == null || closed || !alive) {
            return false;
        }
        if (ticket.generation != generation || ticket.page != page) {
            return false;
        }
        if (ticket.id == null) {
            return selectedId == null;
        }
        return ticket.id.equals(selectedId);
    }

    synchronized void missing(Ticket ticket, boolean alive) {
        if (!accept(ticket, alive)) {
            return;
        }
        selectedId = null;
        notice = MISSING;
        generation++;
        pending = new Ticket(generation, page, null, anchor);
    }

    synchronized Reply query(Ticket ticket, Function<String, Reply> reader, Runnable execute) {
        if (!accept(ticket, true)) {
            return Reply.dropped();
        }
        if (execute != null && reader == null) {
            return Reply.dropped();
        }
        return reader.apply(ticket.id);
    }

    synchronized void close() {
        closed = true;
        generation++;
        pending = null;
        selectedId = null;
        running = false;
    }
}
