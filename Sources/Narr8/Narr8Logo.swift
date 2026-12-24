import SwiftUI

// SwiftPM embeds the original vector artwork so the standalone app and
// development builds use the same files without a separate resource bundle.
struct Narr8Logo: View {
    enum Artwork { case mark, wordmark }
    var artwork: Artwork = .mark
    @Environment(\.colorScheme) private var scheme

    private static let blackMark = NSImage(data: Data(PackageResources.Narr8_N_Black_pdf))!
    private static let whiteMark = NSImage(data: Data(PackageResources.Narr8_N_White_pdf))!
    private static let blackLogo = NSImage(data: Data(PackageResources.Narr8_Logo_Black_pdf))!
    private static let whiteLogo = NSImage(data: Data(PackageResources.Narr8_Logo_White_pdf))!

    private var image: NSImage {
        switch artwork {
        case .mark: scheme == .dark ? Self.whiteMark : Self.blackMark
        case .wordmark: scheme == .dark ? Self.whiteLogo : Self.blackLogo
        }
    }

    var body: some View {
        Image(nsImage: image).resizable().scaledToFit()
            .accessibilityLabel("Narr8")
    }

    // The menu bar follows the desktop, independently of Narr8's theme.
    static func menuBarIcon() -> NSImage {
        let icon = blackMark.copy() as! NSImage
        icon.size = NSSize(width: 18, height: 18)
        icon.isTemplate = true
        icon.accessibilityDescription = "Narr8"
        return icon
    }
}
