package dev.phonestation;

final class UninstallConfirmTest {
    public static void main(String[] args) {
        String xml = "<hierarchy>"
                + "<node text=\"卸载\" clickable=\"true\" bounds=\"[0,0][10,10]\"/>"
                + "<node text=\"要卸载此应用吗？\" clickable=\"false\">"
                + "<node text=\"卸载\" clickable=\"true\" enabled=\"true\" bounds=\"[50,100][90,140]\"/>"
                + "<node text=\"取消\" clickable=\"true\" enabled=\"true\" bounds=\"[10,100][40,140]\"/>"
                + "</node></hierarchy>";
        UninstallConfirm.Bounds uninstall = UninstallConfirm.find(xml);
        expect(uninstall != null && uninstall.centerX() == 70 && uninstall.centerY() == 120, "dialog uninstall");

        String accept = "<node text=\"卸载应用\" clickable=\"false\">"
                + "<node text=\"确定\" clickable=\"true\" bounds=\"[80,100][120,160]\"/>"
                + "<node text=\"取消\" clickable=\"true\" bounds=\"[1,1][4,4]\"/></node>";
        UninstallConfirm.Bounds ok = UninstallConfirm.find(accept);
        expect(ok != null && ok.centerX() == 100 && ok.centerY() == 130, "confirm button");

        String english = "<node text=\"Uninstall this app?\" clickable=\"false\">"
                + "<node text=\"\" content-desc=\"Uninstall\" clickable=\"true\" bounds=\"[50,100][90,140]\"/>"
                + "<node text=\"Cancel\" clickable=\"true\" bounds=\"[1,1][4,4]\"/></node>";
        UninstallConfirm.Bounds englishButton = UninstallConfirm.find(english);
        expect(englishButton != null && englishButton.centerX() == 70 && englishButton.centerY() == 120, "english uninstall");

        String spaced = "<node text=\"uninstall\">"
                + "<node text=\" 卸载 \" clickable=\"true\" bounds=\"[2,2][8,8]\"/>"
                + "<node content-desc=\"Cancel\" clickable=\"true\" bounds=\"[0,0][1,1]\"/></node>";
        expect(UninstallConfirm.find(spaced) != null, "trimmed uninstall");

        String both = "<node text=\"卸载应用\">"
                + "<node text=\"卸载\" clickable=\"true\" bounds=\"[50,100][90,140]\"/>"
                + "<node text=\"确定\" clickable=\"true\" bounds=\"[0,0][10,10]\"/>"
                + "<node text=\"取消\" clickable=\"true\" bounds=\"[1,1][4,4]\"/></node>";
        UninstallConfirm.Bounds preferred = UninstallConfirm.find(both);
        expect(preferred != null && preferred.centerX() == 70 && preferred.centerY() == 120, "prefer uninstall");

        String title = "<node text=\"卸载应用\" clickable=\"true\" bounds=\"[0,0][20,20]\">"
                + "<node text=\"取消\" clickable=\"true\" bounds=\"[0,20][10,30]\"/></node>";
        expect(UninstallConfirm.find(title) == null, "title is not the button");

        String two = "<node text=\"卸载\"><node text=\"卸载\" clickable=\"true\" bounds=\"[0,0][4,4]\"/>"
                + "<node text=\"卸载\" clickable=\"true\" bounds=\"[5,0][9,4]\"/>"
                + "<node text=\"取消\" clickable=\"true\" bounds=\"[0,5][4,9]\"/></node>";
        expect(UninstallConfirm.find(two) == null, "two buttons");

        String twoAccept = "<node text=\"卸载应用\"><node text=\"确定\" clickable=\"true\" bounds=\"[0,0][4,4]\"/>"
                + "<node text=\"确定\" clickable=\"true\" bounds=\"[5,0][9,4]\"/>"
                + "<node text=\"取消\" clickable=\"true\" bounds=\"[0,5][4,9]\"/></node>";
        expect(UninstallConfirm.find(twoAccept) == null, "two confirm buttons");

        String disabled = "<node text=\"卸载\"><node text=\"卸载\" clickable=\"true\" enabled=\"false\" bounds=\"[0,0][4,4]\"/>"
                + "<node text=\"取消\" clickable=\"true\" bounds=\"[0,5][4,9]\"/></node>";
        expect(UninstallConfirm.find(disabled) == null, "disabled");

        String plain = "<node text=\"保存\"><node text=\"确定\" clickable=\"true\" bounds=\"[0,0][4,4]\"/>"
                + "<node text=\"取消\" clickable=\"true\" bounds=\"[0,5][4,9]\"/></node>";
        expect(UninstallConfirm.find(plain) == null, "unrelated confirm");

        String outside = "<node text=\"卸载\" clickable=\"true\" bounds=\"[0,0][10,10]\"/>";
        expect(UninstallConfirm.find(outside) == null, "outside");
        expect(UninstallConfirm.present(xml), "dialog remains");
        expect(!UninstallConfirm.present(plain), "unrelated is not waiting");

        expect(UninstallConfirm.find(null) == null, "null");
        expect(UninstallConfirm.find("") == null, "empty");
        expect(UninstallConfirm.find("<node") == null, "malformed");
        expect(UninstallConfirm.find("x".repeat(2_000_001)) == null, "huge");
        System.out.println("UninstallConfirmTest ok");
    }

    private static void expect(boolean condition, String message) {
        if (!condition) {
            throw new AssertionError(message);
        }
    }
}
