package dev.phonestation;

import java.util.List;

final class AppFolderLinkTest {
    public static void main(String[] args) {
        String data = AppFolderLink.data("工位四件", List.of(
                "dev.phonestation.probe", "com.hihonor.calculator", "com.hihonor.deskclock", "com.hihonor.compass"));
        expect(data.startsWith("phonestation://group?"), "scheme");
        expect("工位四件".equals(AppFolderLink.title(data)), "title");
        List<String> names = AppFolderLink.packages(data);
        expect(names != null && names.size() == 4 && "com.hihonor.compass".equals(names.get(3)), "packages");
        expect(AppFolderLink.title("https://example") == null, "other link");
        expect(AppFolderLink.packages("phonestation://group?title=a") == null, "missing packages");
        String odd = AppFolderLink.data("a&b=c", List.of("com.example.app"));
        expect("a&b=c".equals(AppFolderLink.title(odd)), "encoded title");
        expect(AppFolderLink.packages(odd).size() == 1, "encoded packages");
        System.out.println("AppFolderLinkTest ok");
    }

    private static void expect(boolean condition, String message) {
        if (!condition) {
            throw new AssertionError(message);
        }
    }
}
