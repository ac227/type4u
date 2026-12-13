import Foundation

/// Locates resources both when the package is run directly (`swift run`) and
/// when it is linked into the hand-assembled macOS app bundle.
///
/// We deliberately avoid `Bundle.module` here: in an app built without Xcode
/// the generated accessor can fail hard if the resource bundle lives in a
/// non-standard location. Copying `Type4uCore_Type4uCore.bundle` into the
/// app's `Contents/Resources` is enough for this resolver.
enum CoreResources {
    static func url(forResource name: String, withExtension ext: String) -> URL? {
        let bundleName = "Type4uCore_Type4uCore.bundle"
        var candidates: [URL] = []

        if let resourceURL = Bundle.main.resourceURL {
            candidates.append(resourceURL.appendingPathComponent(bundleName))
        }
        candidates.append(Bundle.main.bundleURL.appendingPathComponent(bundleName))
        candidates.append(
            Bundle.main.bundleURL
                .deletingLastPathComponent()
                .appendingPathComponent(bundleName)
        )

        for candidate in candidates {
            if let bundle = Bundle(url: candidate),
               let url = bundle.url(forResource: name, withExtension: ext) {
                return url
            }
        }

        return Bundle.main.url(forResource: name, withExtension: ext)
    }
}
