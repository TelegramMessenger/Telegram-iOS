import Foundation
import CoreText
@testable import SwiftMath

/// The app's formula font (`//submodules/TelegramUI:MathFontResources`, bundled with the tests). SwiftMath's
/// `MTFontManager` looks for it in the main bundle, which a test process does not have.
func instantPageMathTestFont(size: CGFloat) -> MTFont? {
    final class BundleToken {}
    let bundle = Bundle(for: BundleToken.self)
    guard let fontPath = bundle.path(forResource: "latinmodern-math", ofType: "otf"),
          let plistURL = bundle.url(forResource: "latinmodern-math", withExtension: "plist"),
          let provider = CGDataProvider(filename: fontPath),
          let cgFont = CGFont(provider),
          let table = NSDictionary(contentsOf: plistURL) else {
        return nil
    }
    let font = MTFont()
    font.defaultCGFont = cgFont
    font.ctFont = CTFontCreateWithGraphicsFont(cgFont, size, nil, nil)
    font.rawMathTable = table
    font.mathTable = MTFontMathTable(withFont: font, mathTable: table)
    return font
}

/// Makes `MTMathRenderer.render` (and so `instantPageMathAttachment`) find the font, as it does in the app.
func instantPageMathInstallTestFont() -> Bool {
    guard let font = instantPageMathTestFont(size: 20.0) else {
        return false
    }
    MTFontManager.fontManager.nameToFontMap["latinmodern-math"] = font
    return true
}
