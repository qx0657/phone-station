import java.io.ByteArrayOutputStream;
import java.util.Arrays;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.concurrent.atomic.AtomicInteger;

public final class MicrophoneAgentCoreTest {
    public static void main(String[] args) throws Exception {
        // Session & mode validation
        require(MicrophoneAgentCore.validSession("0123456789abcdef0123456789abcdef"), "valid lowercase hex session");
        require(!MicrophoneAgentCore.validSession("0123456789ABCDEF0123456789abcdef"), "uppercase rejected");
        require(!MicrophoneAgentCore.validSession("short"), "short rejected");
        require(!MicrophoneAgentCore.validSession(null), "null rejected");

        require(MicrophoneAgentCore.audioSourceForMode("mic") == MicrophoneAgentCore.AUDIO_SOURCE_MIC, "mic source");
        require(MicrophoneAgentCore.audioSourceForMode("voice") == MicrophoneAgentCore.AUDIO_SOURCE_VOICE_COMMUNICATION, "voice source");
        for (String bad : new String[]{"", "playback", "output", "MIC", "voice ", null}) {
            require(MicrophoneAgentCore.audioSourceForMode(bad) < 0, "reject mode: " + bad);
        }

        // Denial mapping
        for (String known : new String[]{"disabled", "paused", "muted", "busy", "wireless", "unsupported", "updatePhone"}) {
            require(known.equals(MicrophoneAgentCore.denialCode(known)), "known denial: " + known);
        }
        require("updatePhone".equals(MicrophoneAgentCore.denialCode("Could not find provider: dev.phonestation")), "missing provider");
        require("unavailable".equals(MicrophoneAgentCore.denialCode("unexpected error")), "unknown error");
        require("unavailable".equals(MicrophoneAgentCore.denialCode(null)), "null error");

        // Stream emits "PSM1" + PCM only AFTER readyCheck succeeds, even across split reads.
        byte[] block1 = new byte[MicrophoneAgentCore.BLOCK_BYTES];
        byte[] block2 = new byte[MicrophoneAgentCore.BLOCK_BYTES];
        Arrays.fill(block1, (byte) 0x2a);
        Arrays.fill(block2, (byte) 0x55);
        byte[] combined = new byte[block1.length + block2.length];
        System.arraycopy(block1, 0, combined, 0, block1.length);
        System.arraycopy(block2, 0, combined, block1.length, block2.length);

        ByteArrayOutputStream out = new ByteArrayOutputStream();
        AtomicInteger cursor = new AtomicInteger(0);
        AtomicBoolean firstBlockSeen = new AtomicBoolean(false);
        AtomicBoolean readySeen = new AtomicBoolean(false);
        String result = MicrophoneAgentCore.streamAudio(
                (buf, off, len) -> {
                    int pos = cursor.get();
                    if (pos >= combined.length) { return -1; }
                    int take = Math.min(len, Math.min(317, combined.length - pos));
                    System.arraycopy(combined, pos, buf, off, take);
                    cursor.addAndGet(take);
                    return take;
                },
                out,
                () -> {
                    require(out.size() == 0, "must not write any bytes before ready confirmation");
                    require(firstBlockSeen.get(), "first block must be read before ready confirmation");
                    return null;
                },
                () -> false,
                () -> firstBlockSeen.set(true),
                () -> readySeen.set(true)
        );
        require(result == null && readySeen.get(), "stream completed cleanly");
        byte[] expected = new byte[4 + combined.length];
        System.arraycopy(MicrophoneAgentCore.MAGIC, 0, expected, 0, 4);
        System.arraycopy(combined, 0, expected, 4, combined.length);
        require(Arrays.equals(out.toByteArray(), expected), "PCM payload preserved verbatim");

        // Denied ready emits zero bytes and returns exact denial code.
        ByteArrayOutputStream deniedOut = new ByteArrayOutputStream();
        AtomicInteger deniedCursor = new AtomicInteger(0);
        String denied = MicrophoneAgentCore.streamAudio(
                (buf, off, len) -> {
                    int pos = deniedCursor.get();
                    if (pos >= block1.length) { return -1; }
                    int take = Math.min(len, block1.length - pos);
                    System.arraycopy(block1, pos, buf, off, take);
                    deniedCursor.addAndGet(take);
                    return take;
                },
                deniedOut,
                () -> "paused",
                () -> false,
                null,
                () -> { throw new AssertionError("onReady must not run when denied"); }
        );
        require("paused".equals(denied) && deniedOut.size() == 0, "denied ready must emit zero bytes");

        // Stop signal before ready prevents emitting any audio.
        ByteArrayOutputStream stoppedOut = new ByteArrayOutputStream();
        AtomicBoolean stopped = new AtomicBoolean(false);
        AtomicInteger stopCursor = new AtomicInteger(0);
        String stopResult = MicrophoneAgentCore.streamAudio(
                (buf, off, len) -> {
                    int pos = stopCursor.get();
                    if (pos >= block1.length) { return -1; }
                    int take = Math.min(len, block1.length - pos);
                    System.arraycopy(block1, pos, buf, off, take);
                    stopCursor.addAndGet(take);
                    return take;
                },
                stoppedOut,
                () -> {
                    stopped.set(true);
                    return null;
                },
                stopped::get,
                null,
                () -> { throw new AssertionError("onReady must not run when stopped"); }
        );
        require(stopResult == null && stoppedOut.size() == 0, "stopped before ready emits zero bytes");

        System.out.println("MicrophoneAgentCoreTest ok");
    }

    private static void require(boolean condition, String message) {
        if (!condition) {
            throw new AssertionError("Failed: " + message);
        }
    }
}
