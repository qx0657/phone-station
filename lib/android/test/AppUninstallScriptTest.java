package dev.phonestation;

import java.util.ArrayList;
import java.util.List;

final class AppUninstallScriptTest {
    public static void main(String[] args) {
        Fake silent = new Fake();
        silent.commandResult = true;
        AppUninstallScript.Result removed = AppUninstallScript.run(silent);
        expect(silent.log.equals(List.of("shell", "command")), "silent log " + silent.log);
        expect(removed.removed() && removed.silent && !removed.clicked && "已卸载。".equals(removed.impact), "silent result");

        Fake tapped = new Fake();
        tapped.clickResult = true;
        tapped.removedAfter = true;
        AppUninstallScript.Result clicked = AppUninstallScript.run(tapped);
        expect(tapped.log.equals(List.of("shell", "command", "click", "removed")), "tap log " + tapped.log);
        expect(clicked.removed() && clicked.clicked && clicked.silent, "tapped then removed");

        Fake holding = new Fake();
        holding.waiting = true;
        AppUninstallScript.Result waiting = AppUninstallScript.run(holding);
        expect(holding.log.equals(List.of("shell", "command", "click", "waiting")), "wait log " + holding.log);
        expect("waiting".equals(waiting.state) && !waiting.removed() && "手机还在等确认。".equals(waiting.impact), "still waiting");

        Fake missed = new Fake();
        AppUninstallScript.Result failed = AppUninstallScript.run(missed);
        expect(missed.log.equals(List.of("shell", "command", "click", "waiting")), "miss log " + missed.log);
        expect("failed".equals(failed.state) && "没有卸掉。".equals(failed.impact), "not removed");

        Fake plain = new Fake();
        plain.shell = false;
        AppUninstallScript.Result asked = AppUninstallScript.run(plain);
        expect(plain.log.equals(List.of("shell", "request")), "system log " + plain.log);
        expect("requested".equals(asked.state) && !asked.silent && !asked.clicked, "system confirm");
        expect("已打开系统确认，还没有卸载。".equals(asked.impact), "system impact");
        System.out.println("AppUninstallScriptTest ok");
    }

    private static void expect(boolean condition, String message) {
        if (!condition) {
            throw new AssertionError(message);
        }
    }

    private static final class Fake implements AppUninstallScript.Actions {
        final List<String> log = new ArrayList<>();
        boolean shell = true;
        boolean commandResult;
        boolean clickResult;
        boolean removedAfter;
        boolean waiting;

        @Override public boolean shell() {
            log.add("shell");
            return shell;
        }

        @Override public void requestSystem() {
            log.add("request");
        }

        @Override public boolean command() {
            log.add("command");
            return commandResult;
        }

        @Override public boolean click() {
            log.add("click");
            return clickResult;
        }

        @Override public boolean removed() {
            log.add("removed");
            return removedAfter;
        }

        @Override public boolean waiting() {
            log.add("waiting");
            return waiting;
        }
    }
}
