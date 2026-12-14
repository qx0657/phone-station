package dev.phonestation;

final class AppUninstallSessionTest {
    public static void main(String[] args) {
        expect(AppUninstallSession.successText("Success\n"), "success line");
        expect(AppUninstallSession.successText("  Success  "), "trimmed success");
        expect(!AppUninstallSession.successText("Unsuccessful"), "unsuccessful is not success");
        expect(!AppUninstallSession.successText("Failure [DELETE_FAILED_USER_RESTRICTED]\n"), "failure stays");
        expect(!AppUninstallSession.successText(null), "null output");

        expect(AppUninstallSession.missingPackage(1, ""), "empty path means gone");
        expect(AppUninstallSession.missingPackage(0, " \n"), "blank path means gone");
        expect(!AppUninstallSession.missingPackage(0, "package:/data/app/base.apk\n"), "package line stays");
        expect(!AppUninstallSession.missingPackage(-1, ""), "timeout is not gone");
        expect(!AppUninstallSession.missingPackage(1, "Error: Could not access the Package Manager"), "error stays");
        expect(!AppUninstallSession.missingPackage(255, "Exception: failed"), "exception stays");
        System.out.println("AppUninstallSessionTest ok");
    }

    private static void expect(boolean condition, String message) {
        if (!condition) {
            throw new AssertionError(message);
        }
    }
}
