import AppKit
import CoreText

/// Registers the app-bundled fonts at launch so SwiftUI `Font.custom` can use
/// them. Bundling (vs relying on system fonts) is what gives the UI a
/// non-generic typographic signature: Martian Mono (condensed, techy — the
/// "mission control" display face) + IBM Plex Mono (the telemetry face).
enum FontLoader {
    static func registerBundledFonts() {
        guard let urls = resourceBundle.urls(forResourcesWithExtension: "ttf", subdirectory: "Fonts"),
              !urls.isEmpty else { return }
        CTFontManagerRegisterFontURLs(urls as CFArray, .process, true, nil)
    }

    /// The SwiftPM resource bundle (fonts), resolved across every layout we ship:
    ///  1. Packaged `.app` → `Contents/Resources/` (so the outer bundle is
    ///     codesign-able; `codesign` rejects content sitting at the `.app` root).
    ///  2. Dev (`swift run`) → SwiftPM drops it next to the binary.
    ///  3. Last resort → the compiler-generated `Bundle.module` accessor.
    /// We don't use `Bundle.module` directly because it `fatalError`s when the
    /// bundle isn't where it expects, and its candidate paths are toolchain-
    /// dependent — this explicit search is robust to where we actually place it.
    private static let resourceBundle: Bundle = {
        let name = "GhosttyClaudeBar_GhosttyClaudeBar.bundle"
        if let res = Bundle.main.resourceURL,
           let b = Bundle(url: res.appendingPathComponent(name)) { return b }
        if let b = Bundle(url: Bundle.main.bundleURL.appendingPathComponent(name)) { return b }
        return .module
    }()

    /// Debug: family names currently available that match a needle.
    static func families(matching needle: String) -> [String] {
        NSFontManager.shared.availableFontFamilies
            .filter { $0.localizedCaseInsensitiveContains(needle) }
    }
}
