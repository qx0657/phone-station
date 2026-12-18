package dev.phonestation;

/** 一次确认只登记一次回调，并且只创建一个虚拟屏。旋转和取帧不再加次数。 */
final class ProjectionGateTest {
    public static void main(String[] args) {
        ProjectionGate.reset();
        try {
            ProjectionGate.bind("");
            throw new AssertionError("empty");
        } catch (IllegalStateException expected) {
            expect("consent".equals(expected.getMessage()));
        }
        ProjectionGate.bind("cast-1");
        try {
            ProjectionGate.bind("cast-1");
            throw new AssertionError("begun");
        } catch (IllegalStateException expected) {
            expect("begun".equals(expected.getMessage()));
        }
        try {
            ProjectionGate.onCreate("cast-1");
            throw new AssertionError("callback first");
        } catch (IllegalStateException expected) {
            expect("display".equals(expected.getMessage()) && ProjectionGate.displays() == 0);
        }
        ProjectionGate.onCallback("cast-1");
        ProjectionGate.onCreate("cast-1");
        try {
            ProjectionGate.onCreate("cast-1");
            throw new AssertionError("second display");
        } catch (IllegalStateException expected) {
            expect(ProjectionGate.displays() == 1);
        }
        ProjectionGate.onResize("cast-1");
        ProjectionGate.onGrab("cast-1");
        expect(ProjectionGate.displays() == 1);
        ProjectionGate.bind("still-2");
        expect(ProjectionGate.displays() == 0);
        try {
            ProjectionGate.onCallback("cast-1");
            throw new AssertionError("old callback");
        } catch (IllegalStateException expected) {
            expect("callback".equals(expected.getMessage()));
        }
        ProjectionGate.onCallback("still-2");
        ProjectionGate.onCreate("still-2");
        ProjectionGate.clear("cast-1");
        expect(ProjectionGate.displays() == 1 && ProjectionGate.owns("still-2"));
        ProjectionGate.clear("still-2");
        expect(ProjectionGate.displays() == 0 && !ProjectionGate.owns("still-2"));
        try {
            ProjectionGate.onGrab("still-2");
            throw new AssertionError("cleared");
        } catch (IllegalStateException expected) {
            expect(ProjectionGate.displays() == 0);
        }
        System.out.println("projection gate ok");
    }

    private static void expect(boolean value) {
        if (!value) {
            throw new AssertionError();
        }
    }
}
