package dev.phonestation;

/** 一组固定做完之后，要不要开始下一组。 */
final class AppPinSteps {
    static final class Result {
        final String state;
        final boolean proceed;
        final boolean clicked;
        final boolean requested;

        Result(String state, boolean proceed, boolean clicked, boolean requested) {
            this.state = state;
            this.proceed = proceed;
            this.clicked = clicked;
            this.requested = requested;
        }
    }

    private AppPinSteps() {}

    static Result decide(boolean alreadyPinned, boolean silentPlaced, boolean shell,
                         boolean foundButton, boolean pinnedAfter, boolean dialogGone) {
        if (alreadyPinned) {
            return new Result("updated", true, false, false);
        }
        if (silentPlaced) {
            return new Result("added", true, false, false);
        }
        if (!shell || !foundButton) {
            return new Result("requested", false, false, true);
        }
        if (pinnedAfter) {
            return new Result("added", true, true, true);
        }
        if (dialogGone) {
            return new Result("requested", true, true, true);
        }
        return new Result("requested", false, true, true);
    }
}
