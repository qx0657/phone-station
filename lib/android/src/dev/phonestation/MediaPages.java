package dev.phonestation;

/** Hands a photo page to the page thread so the link read loop can continue. */
public final class MediaPages {
    private MediaPages() {}

    public static void execute(Runnable job) {
        MediaLibrary.pageExecutor.execute(job);
    }
}
