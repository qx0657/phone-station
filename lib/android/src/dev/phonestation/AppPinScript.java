package dev.phonestation;

/**
 * 一组的固定顺序：已在桌面就只更新；否则先试不弹窗的办法，再请求添加。
 * 有 Shizuku 才点确认，点不到就停，避免确认窗叠起来。
 */
final class AppPinScript {
    interface Actions {
        boolean alreadyPinned();

        void update();

        boolean shell();

        boolean probeAsShell();

        boolean probe();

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
            return AppPinSteps.decide(true, false, false, false, false, false);
        }
        boolean shell = actions.shell();
        boolean silent = false;
        if (shell && actions.probeAsShell()) {
            silent = actions.probe();
        }
        if (silent) {
            return AppPinSteps.decide(false, true, shell, false, false, false);
        }
        actions.request();
        if (!shell) {
            return AppPinSteps.decide(false, false, false, false, false, false);
        }
        if (!actions.click()) {
            return AppPinSteps.decide(false, false, true, false, false, false);
        }
        Wait wait = actions.afterTap();
        return AppPinSteps.decide(false, false, true, true, wait.pinned, wait.dialogGone);
    }
}
