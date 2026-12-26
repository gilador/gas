import Foundation

enum StorageLocation {
    /// Without the App Groups entitlement, reading the group container blocks on a privacy prompt.
    static func containerURL(appGroupID: String) -> URL {
        let fm = FileManager.default
        #if DEBUG
        if let folder = DemoMode.run.storage {
            precondition(!DemoMode.isOn || !isReal(folder, appGroupID: appGroupID), "a demo run needs its own storage folder")
            try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
            return folder
        }
        #endif
        if CodeSignature.hasAppGroupEntitlement(appGroupID),
           let group = fm.containerURL(forSecurityApplicationGroupIdentifier: appGroupID) {
            return group
        }
        let appSupport = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let support = appSupport.appendingPathComponent("gas", isDirectory: true)
        let oldSupport = appSupport.appendingPathComponent("Tokens", isDirectory: true)
        let capitalizedSupport = appSupport.appendingPathComponent("Gas", isDirectory: true)
        // One-time moves from the app's previous names.
        if !fm.fileExists(atPath: support.path), fm.fileExists(atPath: oldSupport.path) {
            try? fm.moveItem(at: oldSupport, to: support)
        }
        if !fm.fileExists(atPath: support.path), fm.fileExists(atPath: capitalizedSupport.path) {
            try? fm.moveItem(at: capitalizedSupport, to: support)
        }
        try? fm.createDirectory(at: support, withIntermediateDirectories: true)
        return support
    }

    #if DEBUG
    private static func isReal(_ folder: URL, appGroupID: String) -> Bool {
        let library = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
        // The disk ignores case by default.
        let path = folder.resolvingSymlinksInPath().path.lowercased() + "/"
        return ["Application Support/gas", "Group Containers/\(appGroupID)"].contains {
            path.hasPrefix(library.appendingPathComponent($0).resolvingSymlinksInPath().path.lowercased() + "/")
        }
    }
    #endif
}
