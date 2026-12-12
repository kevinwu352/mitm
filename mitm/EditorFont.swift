import Cocoa
import CoreText

enum EditorFont {
    static let regular: NSFont = {
        if let url = Bundle.main.url(forResource: "Inconsolata-Regular", withExtension: "ttf") {
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
        return NSFont(name: "Inconsolata-Regular", size: NSFont.systemFontSize)
            ?? NSFont(name: "Inconsolata", size: NSFont.systemFontSize)
            ?? NSFont.monospacedSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
    }()
}
