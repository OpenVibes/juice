import Foundation

struct Detection: Equatable {
    var installed: Bool
    var path: String?
}

enum Detector {
    static func detect(_ cfg: ProviderConfig) async -> Detection {
        let p = await BinaryLocator.find(name: cfg.lookupName, override: cfg.binaryOverride)
        let fm = FileManager.default
        switch cfg.kind {
        case .gemini:
            return Detection(installed: p != nil || fm.fileExists(atPath: Paths.home + "/.gemini/oauth_creds.json"), path: p)
        case .antigravity:
            var isDir: ObjCBool = false
            let dir = fm.fileExists(atPath: Paths.home + "/.gemini/antigravity-cli", isDirectory: &isDir) && isDir.boolValue
                || fm.isExecutableFile(atPath: Paths.home + "/.gemini/bin/agy")
            return Detection(installed: p != nil || dir, path: p)
        default:
            return Detection(installed: p != nil, path: p)
        }
    }
}
