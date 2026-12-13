import AppKit

/// The accessory app has no main menu to supply the usual Close key equivalent.
final class StationDetailWindow: NSWindow {
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.type == .keyDown,
           event.modifierFlags.intersection([.command, .control, .option, .shift]) == .command,
           event.charactersIgnoringModifiers?.lowercased() == "w" {
            performClose(nil)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

/// The app replaces the main menu and would otherwise drop the standard editing key equivalents.
enum StationEditMenu {
    static func make() -> NSMenu {
        let menu = NSMenu(title: label("编辑", "Edit"))
        menu.addItem(item("撤销键入", "Undo", Selector(("undo:")), "z", .command))
        menu.addItem(item("重做", "Redo", Selector(("redo:")), "z", [.command, .shift]))
        menu.addItem(.separator())
        menu.addItem(item("剪切", "Cut", #selector(NSText.cut(_:)), "x", .command))
        menu.addItem(item("复制", "Copy", #selector(NSText.copy(_:)), "c", .command))
        menu.addItem(item("粘贴", "Paste", #selector(NSText.paste(_:)), "v", .command))
        menu.addItem(.separator())
        menu.addItem(item("全选", "Select All", #selector(NSText.selectAll(_:)), "a", .command))
        return menu
    }

    private static func label(_ zh: String, _ en: String) -> String { StationL10n.english() ? en : zh }

    private static func item(_ zh: String, _ en: String, _ action: Selector, _ key: String, _ modifiers: NSEvent.ModifierFlags) -> NSMenuItem {
        let entry = NSMenuItem(title: label(zh, en), action: action, keyEquivalent: key)
        entry.keyEquivalentModifierMask = modifiers
        entry.target = nil
        return entry
    }
}
