package dev.phonestation;

import java.util.concurrent.atomic.AtomicInteger;

/** 选择代际：逆序、失败、退出、连点和旋转后记录消失都不重发业务操作。 */
final class ActivitySelectionTest {
    public static void main(String[] args) {
        reverse();
        errorThenSuccess();
        lateAfterExit();
        doubleTap();
        goneAfterRotation();
        System.out.println("ActivitySelectionTest ok");
    }

    private static void reverse() {
        ActivitySelection selection = new ActivitySelection(2);
        AtomicInteger runs = new AtomicInteger();
        selection.showPage(2);
        ActivitySelection.Ticket first = selection.select("A");
        ActivitySelection.Ticket second = selection.select("B");
        expect(selection.take() == second, "only the latest request stays queued");
        expect(!selection.accept(first, true), "the older result is dropped");
        expect(selection.accept(second, true), "the newer result applies");
        ActivitySelection.Reply reply = selection.query(second, id -> ActivitySelection.Reply.found(id), runs::incrementAndGet);
        expect("B".equals(reply.id) && !reply.dropped && runs.get() == 0, "reverse apply does not execute");
    }

    private static void errorThenSuccess() {
        ActivitySelection selection = new ActivitySelection(2);
        AtomicInteger runs = new AtomicInteger();
        selection.showPage(2);
        ActivitySelection.Ticket failed = selection.select("A");
        expect(failed == selection.take(), "A is in flight");
        ActivitySelection.Ticket succeeded = selection.select("B");
        expect(!selection.accept(failed, true), "A's error cannot replace B");
        expect(selection.accept(succeeded, true), "B still applies");
        ActivitySelection.Reply reply = selection.query(succeeded, id -> ActivitySelection.Reply.found(id), runs::incrementAndGet);
        expect("B".equals(reply.id) && runs.get() == 0, "B is a read");
    }

    private static void lateAfterExit() {
        ActivitySelection selection = new ActivitySelection(2);
        selection.showPage(2);
        ActivitySelection.Ticket detail = selection.select("A");
        selection.showPage(0);
        expect(!selection.accept(detail, true), "leaving the page drops the detail");
        expect(selection.selectedId() == null, "leave clears the selection");
        selection.close();
        expect(!selection.accept(detail, true), "a result after destroy is dropped");
        expect(selection.take() == null, "close drops the queued request");
        expect(!selection.claim(), "close does not start another read");
    }

    private static void doubleTap() {
        ActivitySelection selection = new ActivitySelection(2);
        AtomicInteger runs = new AtomicInteger();
        selection.showPage(2);
        ActivitySelection.Ticket first = selection.select("same");
        ActivitySelection.Ticket second = selection.select("same");
        expect(first.generation != second.generation, "the same id still advances the generation");
        expect(selection.take().generation == second.generation, "the second tap replaces the first");
        expect(!selection.accept(first, true), "the first tap is stale");
        expect(selection.accept(second, true), "the second tap applies");
        expect(!selection.query(second, id -> ActivitySelection.Reply.found(id), runs::incrementAndGet).dropped, "second tap is readable");
        expect(runs.get() == 0, "a repeated tap does not repeat the business action");
    }

    private static void goneAfterRotation() {
        ActivitySelection selection = new ActivitySelection(2);
        AtomicInteger runs = new AtomicInteger();
        selection.showPage(2);
        selection.select("gone");
        selection.anchor("88");
        ActivitySelection.Saved saved = selection.save();
        expect(saved.page == 2 && "gone".equals(saved.id) && "88".equals(saved.anchor), "rotation keeps tab, id and anchor");
        ActivitySelection restored = new ActivitySelection(2);
        ActivitySelection.Ticket query = restored.restore(saved.page, saved.id, saved.anchor);
        expect(query != null && "gone".equals(query.id) && "88".equals(query.anchor) && restored.page() == 2, "restore reads the same id");
        expect(restored.accept(query, true), "the restored query is current");
        restored.missing(query, true);
        expect(restored.selectedId() == null, "a missing record returns to the list");
        expect(ActivitySelection.MISSING.equals(restored.notice()), "the missing record has a readable notice");
        expect(restored.page() == 2, "the list stays on the activity tab");
        ActivitySelection.Ticket list = restored.take();
        expect(list != null && list.id == null && list.page == 2, "the follow-up is a list read");
        ActivitySelection.Reply reply = restored.query(list, id -> {
            expect(id == null, "list read has no id");
            return ActivitySelection.Reply.found(null);
        }, runs::incrementAndGet);
        expect(reply.id == null && !reply.failed && runs.get() == 0, "rotation does not execute the missing record");
        expect(!restored.accept(query, false), "a destroyed activity drops the restored result");
    }

    private static void expect(boolean condition, String message) {
        if (!condition) {
            throw new AssertionError(message);
        }
    }
}
