# macOS Project Rules

- Build the interface with controls and APIs provided by macOS, primarily AppKit and system-provided WebKit views.
- Follow Apple's macOS Human Interface Guidelines and standard macOS interaction conventions.
- Prefer standard system controls and behaviors over custom controls or novel interaction patterns.
- Keep layouts, resizing, scrolling, keyboard behavior, accessibility, and window integration consistent with native macOS apps.
- Use only the simplest standard system controls, with their default appearance and interaction behavior.
- Do not write styling code or add styling in Interface Builder, assets, HTML, or CSS. Do not customize fonts, colors, backgrounds, borders, corner radii, shadows, materials, control sizes, padding, or toolbar appearance.
- Do not add custom drawing, custom visual controls, appearance subclasses, or event interception that replaces standard control interactions.
- Keep only layout and sizing needed for usable placement, resizing, and scrolling. Content, labels, accessibility descriptions, and system symbols that identify actions are allowed; do not style them.
- Use standard NSToolbarItem actions for toolbar buttons. Embed standard system controls only when the item requires input, such as an NSTextField.
- Exception: use the system toolbar's icon-only display mode to hide item titles. Keep item labels and accessibility descriptions available.
- Exception: use the standard NSTextField rounded bezel and background for toolbar input fields so they remain visibly editable. Use system-provided rendering without custom colors or border styling.
- Preserve the system appearance of application-owned WebKit status pages. Do not inject styles into the mitmweb interface.
- Exception: use the bundled Inconsolata font at 15 points for native text inputs and the mitmweb command display. Use the system font at 15 points for log content, Map Local record text, and inline messages. Keep operation buttons, table headers, and other system interface elements at their default font sizes, consistently across windows. Keep WebView content unchanged.
