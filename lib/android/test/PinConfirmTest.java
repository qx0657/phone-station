package dev.phonestation;

final class PinConfirmTest {
    public static void main(String[] args) {
        String xml = "<hierarchy>"
                + "<node text=\"添加\" clickable=\"true\" enabled=\"true\" bounds=\"[0,0][10,10]\"/>"
                + "<node text=\"添加快捷方式到主屏幕\" clickable=\"false\" bounds=\"[0,20][200,40]\">"
                + "<node text=\"添加\" clickable=\"true\" enabled=\"true\" bounds=\"[50,100][90,140]\"/>"
                + "<node text=\"取消\" clickable=\"true\" enabled=\"true\" bounds=\"[10,100][40,140]\"/>"
                + "</node></hierarchy>";
        PinConfirm.Bounds add = PinConfirm.find(xml);
        expect(add != null && add.centerX() == 70 && add.centerY() == 120, "dialog add");

        String english = "<node text=\"Add shortcut to home screen\" clickable=\"false\">"
                + "<node text=\"\" content-desc=\"Add\" clickable=\"true\" bounds=\"[50,100][90,140]\"/>"
                + "<node text=\"Cancel\" clickable=\"true\" bounds=\"[1,1][4,4]\"/></node>";
        PinConfirm.Bounds englishAdd = PinConfirm.find(english);
        expect(englishAdd != null && englishAdd.centerX() == 70 && englishAdd.centerY() == 120, "english add");

        String spaced = "<node text=\"pin shortcut\">"
                + "<node text=\" Add \" clickable=\"true\" bounds=\"[2,2][8,8]\"/>"
                + "<node content-desc=\"Cancel\" clickable=\"true\" bounds=\"[0,0][1,1]\"/></node>";
        expect(PinConfirm.find(spaced) != null, "trimmed add");

        String title = "<node text=\"添加到主屏幕\" clickable=\"true\" bounds=\"[0,0][20,20]\">"
                + "<node text=\"取消\" clickable=\"true\" bounds=\"[0,20][10,30]\"/></node>";
        expect(PinConfirm.find(title) == null, "title is not the button");

        String two = "<node text=\"快捷方式\"><node text=\"添加\" clickable=\"true\" bounds=\"[0,0][4,4]\"/>"
                + "<node text=\"添加\" clickable=\"true\" bounds=\"[5,0][9,4]\"/>"
                + "<node text=\"取消\" clickable=\"true\" bounds=\"[0,5][4,9]\"/></node>";
        expect(PinConfirm.find(two) == null, "two buttons");

        String disabled = "<node text=\"快捷方式\"><node text=\"添加\" clickable=\"true\" enabled=\"false\" bounds=\"[0,0][4,4]\"/>"
                + "<node text=\"取消\" clickable=\"true\" bounds=\"[0,5][4,9]\"/></node>";
        expect(PinConfirm.find(disabled) == null, "disabled");

        String outside = "<node text=\"添加\" clickable=\"true\" bounds=\"[0,0][10,10]\"/>";
        expect(PinConfirm.find(outside) == null, "outside");

        expect(PinConfirm.find(null) == null, "null");
        expect(PinConfirm.find("") == null, "empty");
        expect(PinConfirm.find("<node") == null, "malformed");
        expect(PinConfirm.find("x".repeat(2_000_001)) == null, "huge");
        System.out.println("PinConfirmTest ok");
    }

    private static void expect(boolean condition, String message) {
        if (!condition) {
            throw new AssertionError(message);
        }
    }
}
