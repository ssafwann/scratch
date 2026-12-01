import AppKit
import SwiftUI

@MainActor
func noteIcon(_ name: String) -> Image {
    // AppKit resolves both compiled asset catalogs and loose bundle images.
    if let image = Bundle.main.image(forResource: NSImage.Name(name)) {
        return Image(nsImage: image)
    }
    return Image(name)
}
