package dev.phonestation;

import java.util.LinkedHashMap;
import java.util.Map;
import java.util.Objects;
import java.util.UUID;

/** 设置只按一次确认写入。取消不调用这里。刷新不擦掉尚未处理的失败。 */
final class SettingCoordinator implements DeskContract.Settings {
    interface Store {
        long revision(DeskContract.Setting setting, DeskContract.Feature feature, String packageName);
        DeskContract.Tri master();
        DeskContract.Tri selected(DeskContract.Feature feature);
        DeskContract.Tri mcp();
        boolean writeMaster(boolean desired);
        boolean writeSelected(DeskContract.Feature feature, boolean desired);
        boolean writeMcp(boolean desired);
        boolean writeExtra(DeskContract.Setting setting, String packageName, boolean desired);
    }

    private final Store store;
    private final Object lock = new Object();
    private final Map<UUID, DeskContract.Written> done = new LinkedHashMap<>();
    private final Map<UUID, DeskContract.Change> seen = new LinkedHashMap<>();

    SettingCoordinator(Store store) {
        if (store == null) {
            throw new IllegalArgumentException("settings");
        }
        this.store = store;
    }

    @Override
    public DeskContract.Written apply(DeskContract.Change command) {
        synchronized (lock) {
            DeskContract.Written previous = done.get(command.request());
            DeskContract.Change first = seen.get(command.request());
            if (previous != null && first != null) {
                if (same(first, command)) {
                    return previous;
                }
                return remember(command, DeskContract.Write.FAILED, authoritativeSelected(command), store.mcp(),
                        DeskContract.Tri.UNKNOWN, DeskContract.Problem.BAD_INPUT);
            }
            if (!shape(command)) {
                return remember(command, DeskContract.Write.FAILED, DeskContract.Tri.UNKNOWN, store.mcp(),
                        DeskContract.Tri.UNKNOWN, DeskContract.Problem.BAD_INPUT);
            }
            long revision = store.revision(command.setting(), command.feature().orElse(null), command.packageName().orElse(null));
            if (revision != command.revision()) {
                return remember(command, DeskContract.Write.FAILED, authoritativeSelected(command), store.mcp(),
                        DeskContract.Tri.UNKNOWN, DeskContract.Problem.STALE);
            }
            boolean mcpWritten = false;
            if (needsMcp(command) && store.mcp() != DeskContract.Tri.YES) {
                if (!command.allowMcpChange()) {
                    return remember(command, DeskContract.Write.NEEDS_CONSENT, store.selected(command.feature().get()),
                            store.mcp(), DeskContract.Tri.UNKNOWN, DeskContract.Problem.NONE);
                }
                if (!store.writeMcp(true)) {
                    return remember(command, DeskContract.Write.UNVERIFIED, store.selected(command.feature().get()),
                            DeskContract.Tri.UNKNOWN, DeskContract.Tri.UNKNOWN, DeskContract.Problem.DEPENDENCY_FAILED);
                }
                if (store.mcp() != DeskContract.Tri.YES) {
                    return remember(command, DeskContract.Write.FAILED, store.selected(command.feature().get()),
                            store.mcp(), DeskContract.Tri.UNKNOWN, DeskContract.Problem.STALE);
                }
                mcpWritten = true;
            }
            boolean wrote = writeOwn(command);
            if (!wrote) {
                if (mcpWritten) {
                    return remember(command, DeskContract.Write.PARTIAL, store.selected(command.feature().get()),
                            store.mcp(), DeskContract.Tri.UNKNOWN, DeskContract.Problem.WRITE_FAILED);
                }
                return remember(command, DeskContract.Write.UNVERIFIED, readBack(command), store.mcp(),
                        DeskContract.Tri.UNKNOWN, DeskContract.Problem.WRITE_FAILED);
            }
            DeskContract.Tri selectedAfter = readBack(command);
            if (command.setting() == DeskContract.Setting.FEATURE && selectedAfter != tri(command.desired())) {
                DeskContract.Write status = store.mcp() == DeskContract.Tri.YES && needsMcp(command)
                        ? DeskContract.Write.PARTIAL : DeskContract.Write.FAILED;
                DeskContract.Problem problem = status == DeskContract.Write.PARTIAL
                        ? DeskContract.Problem.WRITE_FAILED : DeskContract.Problem.STALE;
                return remember(command, status, selectedAfter, store.mcp(), DeskContract.Tri.UNKNOWN, problem);
            }
            if (command.setting() == DeskContract.Setting.MCP && store.mcp() != tri(command.desired())) {
                return remember(command, DeskContract.Write.FAILED, DeskContract.Tri.UNKNOWN, store.mcp(),
                        DeskContract.Tri.UNKNOWN, DeskContract.Problem.STALE);
            }
            if (command.setting() == DeskContract.Setting.MASTER && store.master() != tri(command.desired())) {
                return remember(command, DeskContract.Write.FAILED, DeskContract.Tri.UNKNOWN, store.mcp(),
                        DeskContract.Tri.UNKNOWN, DeskContract.Problem.STALE);
            }
            return remember(command, DeskContract.Write.SAVED, selectedAfter, store.mcp(), DeskContract.Tri.UNKNOWN, DeskContract.Problem.NONE);
        }
    }

    /** 普通重绘只保留上次的结果。 */
    DeskContract.Written retained(UUID request) {
        synchronized (lock) {
            return done.get(request);
        }
    }

    private boolean writeOwn(DeskContract.Change command) {
        switch (command.setting()) {
            case MASTER:
                return store.writeMaster(command.desired());
            case FEATURE:
                return store.writeSelected(command.feature().get(), command.desired());
            case MCP:
                if (store.mcp() == tri(command.desired())) {
                    return true;
                }
                return store.writeMcp(command.desired());
            case SYNC_PACKAGE:
            case CLIPBOARD_IMAGE:
                return store.writeExtra(command.setting(), command.packageName().orElse(""), command.desired());
            default:
                return false;
        }
    }

    private DeskContract.Tri readBack(DeskContract.Change command) {
        switch (command.setting()) {
            case MASTER:
                return store.master();
            case FEATURE:
                return store.selected(command.feature().get());
            case MCP:
                return store.mcp();
            case SYNC_PACKAGE:
            case CLIPBOARD_IMAGE:
                return store.selected(DeskContract.Feature.CLIPBOARD);
            default:
                return DeskContract.Tri.UNKNOWN;
        }
    }

    private DeskContract.Tri authoritativeSelected(DeskContract.Change command) {
        if (command.setting() == DeskContract.Setting.FEATURE && command.feature().isPresent()) {
            return store.selected(command.feature().get());
        }
        if (command.setting() == DeskContract.Setting.MASTER) {
            return store.master();
        }
        return DeskContract.Tri.UNKNOWN;
    }

    private static boolean needsMcp(DeskContract.Change command) {
        return command.desired()
                && command.setting() == DeskContract.Setting.FEATURE
                && command.feature().isPresent()
                && (command.feature().get() == DeskContract.Feature.CLIPBOARD
                || command.feature().get() == DeskContract.Feature.NOTIFICATIONS
                || command.feature().get() == DeskContract.Feature.ALERTS);
    }

    private static boolean shape(DeskContract.Change command) {
        switch (command.setting()) {
            case FEATURE:
                return command.feature().isPresent() && command.packageName().isEmpty();
            case SYNC_PACKAGE:
                return command.packageName().isPresent() && !command.packageName().get().isEmpty() && command.feature().isEmpty();
            case MASTER:
            case MCP:
            case CLIPBOARD_IMAGE:
                return command.feature().isEmpty() && command.packageName().isEmpty();
            default:
                return false;
        }
    }

    private static boolean same(DeskContract.Change first, DeskContract.Change next) {
        return first.revision() == next.revision()
                && first.setting() == next.setting()
                && first.feature().equals(next.feature())
                && first.packageName().equals(next.packageName())
                && first.desired() == next.desired()
                && first.allowMcpChange() == next.allowMcpChange();
    }

    private DeskContract.Written remember(DeskContract.Change command, DeskContract.Write status, DeskContract.Tri selected,
                                          DeskContract.Tri mcp, DeskContract.Tri inUse, DeskContract.Problem problem) {
        if (problem == DeskContract.Problem.NONE && (status == DeskContract.Write.FAILED
                || status == DeskContract.Write.PARTIAL || status == DeskContract.Write.UNVERIFIED)) {
            problem = DeskContract.Problem.WRITE_FAILED;
        }
        DeskContract.Written written = new DeskContract.Written(command.request(), status, selected, mcp, inUse, problem);
        seen.put(command.request(), command);
        done.put(command.request(), written);
        return written;
    }

    private static DeskContract.Tri tri(boolean desired) {
        return desired ? DeskContract.Tri.YES : DeskContract.Tri.NO;
    }

    static boolean identical(DeskContract.Change left, DeskContract.Change right) {
        return Objects.equals(left, right);
    }
}
