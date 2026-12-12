import Cocoa
import CoreText

enum EditorFont {
    static let contentSize: CGFloat = 15
    static let systemContent = NSFont.systemFont(ofSize: contentSize)

    static let regular: NSFont = {
        if let url = Bundle.main.url(forResource: "Inconsolata-Regular", withExtension: "ttf") {
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
        return NSFont(name: "Inconsolata-Regular", size: contentSize)
            ?? NSFont(name: "Inconsolata", size: contentSize)
            ?? NSFont.monospacedSystemFont(ofSize: contentSize, weight: .regular)
    }()
}
