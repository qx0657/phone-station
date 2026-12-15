package dev.phonestation.link;

/** 一次文件发送在真正写出分享消息前后的边界。会话用它判断能不能写、以及应答算谁的。 */
public interface OfferBoundary {
    enum Code { CONFIRMED, NOT_STARTED, BUSY, INVALID, CHANGED, REFUSED,
        NO_PROGRESS, INCOMPLETE, DISCONNECTED, TIMEOUT, INTERRUPTED, MISMATCH }
    record Outcome(Code code, boolean mayHaveSent, boolean sessionReusable) {
        public Outcome {
            if (code == null) {
                throw new IllegalArgumentException("outcome");
            }
        }
    }
    boolean beforeFirstWrite();
    void awaitingReceipt();
}
