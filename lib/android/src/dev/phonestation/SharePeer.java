package dev.phonestation;

import java.io.IOException;
import java.net.Inet4Address;
import java.net.InetAddress;
import java.net.InetSocketAddress;
import java.net.NetworkInterface;
import java.net.Socket;
import java.util.Enumeration;

/** Outbound dial for one original. This path binds a port only to name it, then dials. It never listens. */
public final class SharePeer {
    public interface Dial {
        void connect(String address) throws IOException;
    }

    private static volatile Dial dial = SharePeer::tcp;

    private SharePeer() {}

    public static void install(Dial next) {
        dial = next == null ? SharePeer::tcp : next;
    }

    /** A private IPv4 and an ephemeral port. The socket is closed here and nothing accepts on it. */
    public static String candidate() throws IOException {
        Socket socket = bindPrivate();
        try {
            return endpoint(socket);
        } finally {
            socket.close();
        }
    }

    public static void attempt(String address) throws IOException {
        if (address == null || address.isEmpty()) {
            throw new IOException("peer");
        }
        dial.connect(address);
    }

    static Socket bindPrivate() throws IOException {
        InetAddress ip = privateIPv4();
        if (ip == null) {
            throw new IOException("peer");
        }
        Socket socket = new Socket();
        socket.bind(new InetSocketAddress(ip, 0));
        return socket;
    }

    static String endpoint(Socket socket) {
        return socket.getLocalAddress().getHostAddress() + ":" + socket.getLocalPort();
    }

    static InetAddress privateIPv4() throws IOException {
        Enumeration<NetworkInterface> ifaces = NetworkInterface.getNetworkInterfaces();
        if (ifaces == null) {
            return null;
        }
        while (ifaces.hasMoreElements()) {
            NetworkInterface iface = ifaces.nextElement();
            if (!iface.isUp() || iface.isLoopback()) {
                continue;
            }
            Enumeration<InetAddress> addrs = iface.getInetAddresses();
            while (addrs.hasMoreElements()) {
                InetAddress addr = addrs.nextElement();
                if (addr instanceof Inet4Address && privateFour(((Inet4Address) addr).getAddress())) {
                    return addr;
                }
            }
        }
        return null;
    }

    private static boolean privateFour(byte[] raw) {
        if (raw == null || raw.length != 4) {
            return false;
        }
        int a = raw[0] & 0xff;
        int b = raw[1] & 0xff;
        if (a == 10) {
            return true;
        }
        if (a == 172 && b >= 16 && b <= 31) {
            return true;
        }
        return a == 192 && b == 168;
    }

    private static void tcp(String address) throws IOException {
        int colon = address.lastIndexOf(':');
        if (colon <= 0 || colon == address.length() - 1) {
            throw new IOException("peer");
        }
        String host = address.substring(0, colon);
        int port;
        try {
            port = Integer.parseInt(address.substring(colon + 1));
        } catch (NumberFormatException error) {
            throw new IOException("peer");
        }
        if (port <= 0 || port > 65535) {
            throw new IOException("peer");
        }
        Socket socket = new Socket();
        try {
            socket.connect(new InetSocketAddress(host, port), 2000);
        } finally {
            socket.close();
        }
    }
}
