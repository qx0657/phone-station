package dev.phonestation;

/**
 * 一次系统确认只建一个虚拟屏，而且回调先于创建。
 * 旋转和单帧截图只改已有的屏，不再调用 createVirtualDisplay。
 */
final class ProjectionGate {
    private static String consent;
    private static boolean callback;
    private static int displays;

    private ProjectionGate() {}

    static synchronized void reset() {
        consent = null;
        callback = false;
        displays = 0;
    }

    static synchronized void bind(String id) {
        if (id == null || id.isEmpty()) {
            throw new IllegalStateException("consent");
        }
        if (id.equals(consent)) {
            throw new IllegalStateException("begun");
        }
        consent = id;
        callback = false;
        displays = 0;
    }

    static synchronized boolean owns(String id) {
        return id != null && id.equals(consent);
    }

    static synchronized void clear(String id) {
        if (owns(id)) {
            reset();
        }
    }

    static synchronized void onCallback(String id) {
        if (!owns(id) || callback || displays != 0) {
            throw new IllegalStateException("callback");
        }
        callback = true;
    }

    static synchronized void onCreate(String id) {
        if (!owns(id) || !callback || displays != 0) {
            throw new IllegalStateException("display");
        }
        displays = 1;
    }

    static synchronized void onResize(String id) {
        if (!owns(id) || !callback || displays != 1) {
            throw new IllegalStateException("display");
        }
    }

    static synchronized void onGrab(String id) {
        if (!owns(id) || !callback || displays != 1) {
            throw new IllegalStateException("display");
        }
    }

    static synchronized int displays() {
        return displays;
    }
}
