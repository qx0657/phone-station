package dev.phonestation;

import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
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
        List<String> many = new ArrayList<>();
        for (int i = 0; i < 40; i++) { many.add("com.example.app" + i); }
        List<String> fitted = AppFolderLink.fit("工具", many, AppFolderLink.MAX_BYTES);
        expect(fitted.size() == 40, "forty fit");
        expect(fitted.equals(AppFolderLink.packages(AppFolderLink.data("工具", fitted))), "fitted round trip");
        String first = "com.example.app";
        String second = "com.example.beta";
        int oneLen = AppFolderLink.data("t", List.of(first)).getBytes(StandardCharsets.UTF_8).length;
        List<String> prefix = AppFolderLink.fit("t", List.of(first, second, "com.example.gamma"), oneLen);
        expect(prefix.size() == 1 && first.equals(prefix.get(0)), "prefix");
        expect(AppFolderLink.fit("t", List.of(first), oneLen - 1).isEmpty(), "first does not fit");
        expect(AppFolderLink.fit(null, List.of(first), 100).isEmpty(), "null title");
        expect(AppFolderLink.fit("t", null, 100).isEmpty(), "null packages");
        System.out.println("AppFolderLinkTest ok");
    }

    private static void expect(boolean condition, String message) {
        if (!condition) {
            throw new AssertionError(message);
        }
    }
}
