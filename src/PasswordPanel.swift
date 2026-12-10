import AppKit

/// The password dialog. It's a non-activating panel because macOS doesn't
/// reliably let a menu bar app make itself the active app, and an ordinary
/// dialog in an inactive app shows up without the keyboard. This kind of panel
/// takes the keyboard anyway, so the cursor is always in the password field.
final class PasswordPanel: NSPanel {
    private let field = NSSecureTextField()

    override var canBecomeKey: Bool { true }

    init(title: String, message: String) {
        // Laid out like a standard macOS alert: icon, bold title, message,
        // then the field and two equal buttons, all centred with even margins.
        super.init(contentRect: .zero,
                   styleMask: [.titled, .fullSizeContentView, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        isMovableByWindowBackground = true
        level = .modalPanel
        hidesOnDeactivate = false

        let width: CGFloat = 260
        let icon = NSImageView(image: NSApp.applicationIconImage)
        let heading = NSTextField(labelWithString: title)
        heading.font = .boldSystemFont(ofSize: NSFont.systemFontSize)
        let text = NSTextField(wrappingLabelWithString: message)
        text.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        text.alignment = .center
        field.placeholderString = "Password"
        field.controlSize = .large

        let ok = NSButton(title: "OK", target: self, action: #selector(accept))
        ok.keyEquivalent = "\r"
        let cancel = NSButton(title: "Cancel", target: self, action: #selector(decline))
        cancel.keyEquivalent = "\u{1b}"
        ok.controlSize = .large
        cancel.controlSize = .large
        let buttons = NSStackView(views: [cancel, ok])
        buttons.distribution = .fillEqually
        buttons.spacing = 10

        let stack = NSStackView(views: [icon, heading, text, field, buttons])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 10
        stack.setCustomSpacing(14, after: text)
        stack.setCustomSpacing(16, after: field)
        stack.translatesAutoresizingMaskIntoConstraints = false

        let content = NSView()
        content.addSubview(stack)
        contentView = content
        NSLayoutConstraint.activate([
            icon.widthAnchor.constraint(equalToConstant: 56),
            icon.heightAnchor.constraint(equalToConstant: 56),
            text.widthAnchor.constraint(equalToConstant: width),
            field.widthAnchor.constraint(equalToConstant: width),
            buttons.widthAnchor.constraint(equalToConstant: width),
            stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 24),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -20),
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
        ])
        initialFirstResponder = field
    }

    /// Shows the panel and waits. Returns the password, or nil if cancelled.
    func ask() -> String? {
        center()
        NSApp.activate(ignoringOtherApps: true)
        makeKeyAndOrderFront(nil)
        makeFirstResponder(field)
        let response = NSApp.runModal(for: self)
        orderOut(nil)
        let password = field.stringValue
        field.stringValue = ""      // don't leave it sitting in the field
        return response == .OK ? password : nil
    }

    @objc private func accept() { NSApp.stopModal(withCode: .OK) }
    @objc private func decline() { NSApp.stopModal(withCode: .cancel) }
}
