package dev.phonestation;

/**
 * 一次只卸一个普通应用。
 * 有 Shizuku 时先执行卸载命令；没卸掉且确认窗还在，才点一次。点不到就停。
 * 没有 Shizuku 时只打开系统确认，不点。
 */
final class AppUninstallScript {
    interface Actions {
        boolean shell();

        void requestSystem();

        /** @return true when the package is already gone */
        boolean command();

        boolean click();

        boolean removed();

        boolean waiting();
    }

    static final class Result {
        final String state;
        final boolean clicked;
        final boolean silent;
        final String impact;

        Result(String state, boolean clicked, boolean silent, String impact) {
            this.state = state;
            this.clicked = clicked;
            this.silent = silent;
            this.impact = impact;
        }

        boolean removed() {
            return "removed".equals(state);
        }

        Json json() {
            return Json.obj()
                    .put("state", state)
                    .put("clicked", clicked)
                    .put("silent", silent)
                    .put("removed", removed())
                    .put("impact", impact);
        }
    }

    private AppUninstallScript() {}

    static Result run(Actions actions) {
        if (!actions.shell()) {
            actions.requestSystem();
            return new Result("requested", false, false, "已打开系统确认，还没有卸载。");
        }
        if (actions.command()) {
            return new Result("removed", false, true, "已卸载。");
        }
        boolean clicked = actions.click();
        if (clicked && actions.removed()) {
            return new Result("removed", true, true, "已卸载。");
        }
        if (actions.waiting()) {
            return new Result("waiting", clicked, false, "手机还在等确认。");
        }
        return new Result("failed", clicked, false, "没有卸掉。");
    }
}
