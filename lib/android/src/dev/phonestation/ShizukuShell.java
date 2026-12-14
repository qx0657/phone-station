package dev.phonestation;

import android.content.Context;
import android.os.IBinder;
import android.os.Parcel;
import android.os.RemoteException;

import java.nio.file.Path;
import java.util.ArrayList;
import java.util.List;

import rikka.shizuku.Shizuku;

/** 本地和中继共用。远程请求不弹授权框，也不回退到应用 UID 执行。 */
final class ShizukuShell {
    private static final Object EXECUTION = new Object();

    private ShizukuShell() {}

    static Json status(Context context) {
        PermissionCopy.ShizukuState state = ShizukuLink.read(context);
        String reason;
        switch (state) {
            case ABSENT: reason = "先在手机上安装 Shizuku"; break;
            case STOPPED: reason = "在手机上启动 Shizuku；重启手机后需要重新启动"; break;
            case DENIED: reason = "在手机工位的权限页允许使用 Shizuku"; break;
            default: reason = ""; break;
        }
        int uid = -1;
        int version = -1;
        if (state == PermissionCopy.ShizukuState.GRANTED) {
            try {
                uid = Shizuku.getUid();
                version = Shizuku.getVersion();
                if (version < 13) {
                    reason = "请升级到 Shizuku 13 或更高版本";
                } else if (uid != 2000 && uid != 0) {
                    reason = "Shizuku 没有 shell/root 身份";
                }
            } catch (RuntimeException stopped) {
                reason = "Shizuku 服务已停止，请在手机上重新启动";
            }
        }
        return Json.obj().put("available", reason.isEmpty())
                .put("state", state.name().toLowerCase(java.util.Locale.ROOT))
                .put("uid", uid < 0 ? Json.nul() : Json.num(uid))
                .put("identity", uid == 2000 ? "shell" : uid == 0 ? "root" : "unavailable")
                .put("serverVersion", version < 0 ? Json.nul() : Json.num(version))
                .put("reason", reason);
    }

    static Json execute(Context context, ShellRequest request) {
        return execute(context, request, () -> {});
    }

    /** 先 {@code pm uninstall --user 0}。没卸掉且系统确认还在时，由 shell 进程点一次确认。 */
    static Json uninstall(Context context, String packageName) {
        synchronized (EXECUTION) {
            requireAvailable(context);
            IBinder binder = PrivilegedHelper.acquire(context, HelperPins.SHELL);
            try {
                requireAvailable(context);
                Parcel input = Parcel.obtain();
                Parcel output = Parcel.obtain();
                try {
                    input.writeInterfaceToken(ShellUserService.DESCRIPTOR);
                    input.writeString(packageName);
                    if (!binder.transact(ShellUserService.UNINSTALL, input, output, 0)) {
                        throw new FileFailure("Shizuku 执行服务不支持直接卸载");
                    }
                    output.readException();
                    Json result = Json.parse(output.readString());
                    if (result.get("error") != null && !result.get("error").isNull()) {
                        throw new FileFailure(result.get("error").string());
                    }
                    return result;
                } finally {
                    output.recycle();
                    input.recycle();
                }
            } catch (RemoteException | SecurityException stopped) {
                throw new FileFailure("Shizuku 连接中断或授权已撤销；请核实结果，不要自动重做");
            } catch (IllegalStateException stopped) {
                throw new FileFailure("Shizuku 服务已停止，请在手机上重新启动");
            } finally {
                PrivilegedHelper.shellFinished();
            }
        }
    }

    static Json execute(Context context, ShellRequest request, Runnable authorize) {
        synchronized (EXECUTION) {
            authorize.run();
            requireAvailable(context);
            IBinder binder = PrivilegedHelper.acquire(context, HelperPins.SHELL);
            try {
                requireAvailable(context);
                authorize.run();
                Parcel input = Parcel.obtain();
                Parcel output = Parcel.obtain();
                try {
                    input.writeInterfaceToken(ShellUserService.DESCRIPTOR);
                    input.writeString(request.command);
                    input.writeInt(request.timeoutMs);
                    input.writeInt(request.maxOutputBytes);
                    if (!binder.transact(ShellUserService.EXECUTE, input, output, 0)) {
                        throw new FileFailure("Shizuku 执行服务不支持这个操作");
                    }
                    output.readException();
                    Json result = Json.parse(output.readString());
                    if (result.get("error") != null) {
                        throw new FileFailure(result.get("error").string());
                    }
                    return result;
                } finally {
                    output.recycle();
                    input.recycle();
                }
            } catch (RemoteException | SecurityException stopped) {
                throw new FileFailure("Shizuku 连接中断或授权已撤销；请核实结果，不要自动重做");
            } catch (IllegalStateException stopped) {
                throw new FileFailure("Shizuku 服务已停止，请在手机上重新启动");
            } finally {
                PrivilegedHelper.shellFinished();
            }
        }
    }

    /**
     * 用已经在跑的 shell/root 助手列一层。不弹授权，不启动 Shizuku，也不执行命令。
     * 服务不可用、助手还没有 LIST，或应答装不下时返回 null，调用方改走应用自己的列表。
     */
    static List<DirectoryListing.Item> tryList(Context context, Path directory) {
        if (directory == null || !status(context).get("available").boolValue()) {
            return null;
        }
        synchronized (EXECUTION) {
            boolean held = false;
            try {
                IBinder binder = PrivilegedHelper.acquire(context, HelperPins.SHELL);
                held = true;
                if (!status(context).get("available").boolValue()) {
                    return null;
                }
                List<DirectoryListing.Item> all = new ArrayList<DirectoryListing.Item>();
                int total = -1;
                int offset = 0;
                while (all.size() <= DirectoryListing.MAX_ENTRIES) {
                    DirectoryListing.Page page = onePage(binder, directory.toString(), offset);
                    if (page == null) {
                        return null;
                    }
                    if (total < 0) {
                        total = page.total;
                    }
                    if (page.total != total || page.offset != offset || total > DirectoryListing.MAX_ENTRIES) {
                        return null;
                    }
                    all.addAll(page.items);
                    offset += page.items.size();
                    if (offset >= total) {
                        return all;
                    }
                    if (page.items.isEmpty()) {
                        return null;
                    }
                }
                return null;
            } catch (RuntimeException stopped) {
                return null;
            } finally {
                if (held) {
                    PrivilegedHelper.shellFinished();
                }
            }
        }
    }

    private static DirectoryListing.Page onePage(IBinder binder, String path, int offset) {
        Parcel input = Parcel.obtain();
        Parcel output = Parcel.obtain();
        try {
            input.writeInterfaceToken(ShellUserService.DESCRIPTOR);
            input.writeString(path);
            input.writeInt(offset);
            input.writeInt(DirectoryListing.PAGE);
            if (!binder.transact(ShellUserService.LIST, input, output, 0)) {
                return null;
            }
            output.readException();
            if (output.readInt() != 1) {
                return null;
            }
            byte[] body = output.createByteArray();
            if (body == null) {
                return null;
            }
            return DirectoryListing.decode(body);
        } catch (RemoteException | RuntimeException stopped) {
            return null;
        } finally {
            output.recycle();
            input.recycle();
        }
    }

    private static void requireAvailable(Context context) {
        Json state = status(context);
        if (!state.get("available").boolValue()) {
            throw new FileFailure(state.get("reason").string());
        }
    }

}
