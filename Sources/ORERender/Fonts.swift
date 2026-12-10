import Foundation
import CoreText

/// Patrick Hand (handwriting) and Barlow (labels), both SIL Open Font License, bundled with the engine.
public enum InkFonts {
    public static let handwriting = "PatrickHand-Regular"
    static let label = "Barlow-Medium"

    private static let registration: Void = {
        for url in Bundle.module.urls(forResourcesWithExtension: "ttf", subdirectory: "Fonts") ?? [] {
            var error: Unmanaged<CFError>?
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, &error)
        }
    }()

    /// Register the bundled fonts for this process. Safe to call repeatedly.
    public static func ensureRegistered() { _ = registration }
}
