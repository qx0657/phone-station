import java.io.IOException;
import java.io.OutputStream;
import java.nio.charset.StandardCharsets;

/**
 * Pure-Java protocol and framing core for MicrophoneAgent.
 * Kept free of android.* imports so host JDK tests run without Android SDK.
 */
final class MicrophoneAgentCore {
    static final int SAMPLE_RATE = 48_000;
    static final int BLOCK_BYTES = 480 * 4; // 10 ms of 48 kHz stereo PCM16 LE
    static final int AUDIO_SOURCE_MIC = 1; // MediaRecorder.AudioSource.MIC
    static final int AUDIO_SOURCE_VOICE_COMMUNICATION = 7; // MediaRecorder.AudioSource.VOICE_COMMUNICATION
    static final byte[] MAGIC = "PSM1".getBytes(StandardCharsets.US_ASCII);

    interface BlockReader {
        int read(byte[] buffer, int offset, int length) throws IOException;
    }

    interface ReadyCheck {
        /** Returns null on success ("ready"), or a denial code on failure. */
        String confirm() throws Exception;
    }

    interface StopSignal {
        boolean isStopped();
    }

    private MicrophoneAgentCore() {}

    static boolean validSession(String id) {
        if (id == null || id.length() != 32) { return false; }
        for (int i = 0; i < id.length(); i++) {
            char c = id.charAt(i);
            boolean digit = c >= '0' && c <= '9';
            boolean hex = c >= 'a' && c <= 'f';
            if (!digit && !hex) { return false; }
        }
        return true;
    }

    static int audioSourceForMode(String mode) {
        if ("mic".equals(mode)) { return AUDIO_SOURCE_MIC; }
        if ("voice".equals(mode)) { return AUDIO_SOURCE_VOICE_COMMUNICATION; }
        return -1;
    }

    static String denialCode(String message) {
        if (message == null) { return "unavailable"; }
        String trimmed = message.trim();
        switch (trimmed) {
            case "disabled":
            case "paused":
            case "muted":
            case "busy":
            case "wireless":
            case "unsupported":
            case "updatePhone":
                return trimmed;
            default:
                if (trimmed.contains("Could not find provider")) { return "updatePhone"; }
                return "unavailable";
        }
    }

    static boolean readFullBlock(BlockReader reader, byte[] block, StopSignal stop) throws IOException {
        int offset = 0;
        while (offset < block.length) {
            if (stop.isStopped()) { return false; }
            int n = reader.read(block, offset, block.length - offset);
            if (n <= 0) { return false; }
            offset += n;
        }
        return !stop.isStopped();
    }

    /**
     * Reads the first 10 ms block, confirms the phone lease via readyCheck, and only then
     * writes the "PSM1" magic header and PCM stream. Returns null on normal stop/EOF,
     * or a denial code when readyCheck rejects the lease.
     */
    static String streamAudio(
            BlockReader reader,
            OutputStream dest,
            ReadyCheck readyCheck,
            StopSignal stop,
            Runnable onFirstBlock,
            Runnable onReady
    ) throws Exception {
        byte[] block = new byte[BLOCK_BYTES];
        if (!readFullBlock(reader, block, stop)) {
            return null;
        }
        if (onFirstBlock != null) { onFirstBlock.run(); }
        String denied = readyCheck.confirm();
        if (denied != null) {
            return denied;
        }
        if (stop.isStopped()) {
            return null;
        }
        if (onReady != null) { onReady.run(); }
        dest.write(MAGIC);
        dest.write(block);
        while (!stop.isStopped()) {
            if (!readFullBlock(reader, block, stop)) {
                return null;
            }
            dest.write(block);
        }
        return null;
    }
}
