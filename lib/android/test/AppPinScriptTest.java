package dev.phonestation;

import java.util.ArrayList;
import java.util.List;

final class AppPinScriptTest {
    public static void main(String[] args) {
        Fake already = new Fake();
        already.already = true;
        AppPinSteps.Result updated = AppPinScript.run(already);
        expect(already.log.equals(List.of("check", "update")), "already log " + already.log);
        expect("updated".equals(updated.state) && updated.proceed && !updated.clicked && !updated.requested, "already result");

        Fake missing = new Fake();
        AppPinSteps.Result stopped = AppPinScript.run(missing);
        expect(missing.log.equals(List.of("check", "shell", "request", "click")), "miss log " + missing.log);
        expect("requested".equals(stopped.state) && !stopped.proceed && !stopped.clicked && stopped.requested, "miss result");

        Fake pinned = new Fake();
        pinned.clickResult = true;
        pinned.after = new AppPinScript.Wait(true, false);
        AppPinSteps.Result added = AppPinScript.run(pinned);
        expect(pinned.log.equals(List.of("check", "shell", "request", "click", "afterTap")), "clicked log " + pinned.log);
        expect("added".equals(added.state) && added.proceed && added.clicked && added.requested, "clicked and pinned");

        Fake gone = new Fake();
        gone.clickResult = true;
        gone.after = new AppPinScript.Wait(false, true);
        AppPinSteps.Result finished = AppPinScript.run(gone);
        expect("requested".equals(finished.state) && finished.proceed && finished.clicked, "dialog gone");

        Fake stuck = new Fake();
        stuck.clickResult = true;
        stuck.after = new AppPinScript.Wait(false, false);
        AppPinSteps.Result holding = AppPinScript.run(stuck);
        expect("requested".equals(holding.state) && !holding.proceed && holding.clicked, "dialog stays");

        Fake plain = new Fake();
        plain.shell = false;
        AppPinSteps.Result asked = AppPinScript.run(plain);
        expect(plain.log.equals(List.of("check", "shell", "request")), "no shell log " + plain.log);
        expect("requested".equals(asked.state) && !asked.proceed && !asked.clicked, "no shell result");
        System.out.println("AppPinScriptTest ok");
    }

    private static void expect(boolean condition, String message) {
        if (!condition) {
            throw new AssertionError(message);
        }
    }

    private static final class Fake implements AppPinScript.Actions {
        final List<String> log = new ArrayList<>();
        boolean already;
        boolean shell = true;
        boolean clickResult;
        AppPinScript.Wait after = new AppPinScript.Wait(false, false);

        @Override public boolean alreadyPinned() {
            log.add("check");
            return already;
        }

        @Override public void update() { log.add("update"); }

        @Override public boolean shell() {
            log.add("shell");
            return shell;
        }

        @Override public void request() { log.add("request"); }

        @Override public boolean click() {
            log.add("click");
            return clickResult;
        }

        @Override public AppPinScript.Wait afterTap() {
            log.add("afterTap");
            return after;
        }
    }
}
