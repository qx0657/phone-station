package dev.phonestation;

/**
 * 一组的固定顺序：已在桌面就只更新，否则请求添加。
 * 有 Shizuku 才点确认，点不到就停，避免确认窗叠起来。
 */
final class AppPinScript {
    interface Actions {
        boolean alreadyPinned();

        void update();

        boolean shell();

        void request();

        boolean click();

        Wait afterTap();
    }

    static final class Wait {
        final boolean pinned;
        final boolean dialogGone;

        Wait(boolean pinned, boolean dialogGone) {
            this.pinned = pinned;
            this.dialogGone = dialogGone;
        }
    }

    private AppPinScript() {}

    static AppPinSteps.Result run(Actions actions) {
        if (actions.alreadyPinned()) {
            actions.update();
            return AppPinSteps.decide(true, false, false, false, false);
        }
        boolean shell = actions.shell();
        actions.request();
        if (!shell) {
            return AppPinSteps.decide(false, false, false, false, false);
        }
        if (!actions.click()) {
            return AppPinSteps.decide(false, true, false, false, false);
        }
        Wait wait = actions.afterTap();
        return AppPinSteps.decide(false, true, true, wait.pinned, wait.dialogGone);
    }
}
