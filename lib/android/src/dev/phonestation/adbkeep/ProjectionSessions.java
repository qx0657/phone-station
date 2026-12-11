package dev.phonestation.adbkeep;

/** 标准模式投屏的会话状态。确认之前不是正在采集。 */
final class ProjectionSessions {
    private static String session = "";
    private static String state = "stopped";
    private static boolean stop;
    private static Runnable stopHook;

    private ProjectionSessions() {}

    static synchronized void confirming(String id) {
        session = id;
        state = "confirming";
        stop = false;
    }

    static synchronized void capturing(String id) {
        if (id.equals(session)) {
            state = "capturing";
        }
    }

    static synchronized void denied(String id) {
        if (id.equals(session)) {
            state = "denied";
            stop = true;
        }
    }

    static synchronized void failed(String id) {
        if (id.equals(session)) {
            state = "failed";
            stop = true;
        }
    }

    static synchronized void stopped(String id) {
        if (id.equals(session)) {
            state = "stopped";
            stop = true;
        }
    }

    static synchronized void requestStop(String id) {
        stopped(id);
        Runnable hook = stopHook;
        if (hook != null) {
            hook.run();
        }
    }

    static synchronized void hook(Runnable value) {
        stopHook = value;
    }

    static synchronized void unhook(Runnable value) {
        if (stopHook == value) {
            stopHook = null;
        }
    }

    static synchronized boolean stopRequested(String id) {
        return !id.equals(session) || stop;
    }

    static synchronized String activeId() {
        if (session.isEmpty() || "stopped".equals(state) || "denied".equals(state) || "failed".equals(state)) {
            return "";
        }
        return session;
    }

    static synchronized String activeState() {
        return activeId().isEmpty() ? "" : state;
    }

    static synchronized boolean owns(String id) {
        return id != null && id.equals(session) && !session.isEmpty() && !"stopped".equals(state);
    }

    static synchronized Json status(String id) {
        if (id == null || !id.equals(session) || "stopped".equals(state) || session.isEmpty()) {
            return null;
        }
        return Json.obj().put("sessionId", id).put("state", state).put("path", "projection");
    }

    static synchronized void reset() {
        session = "";
        state = "stopped";
        stop = false;
        stopHook = null;
    }
}
