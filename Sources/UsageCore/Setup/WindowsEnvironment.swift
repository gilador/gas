import Foundation

/// The environment for what gas starts from a download on Windows: only the system variables it needs, nothing that can hold a secret.
public enum WindowsEnvironment {
    public static let installerNames: Set<String> = [
        "SYSTEMROOT", "WINDIR", "SYSTEMDRIVE", "COMSPEC", "PATHEXT", "PATH", "TEMP", "TMP",
        "USERPROFILE", "HOMEDRIVE", "HOMEPATH", "APPDATA", "LOCALAPPDATA", "PROGRAMDATA",
        "PROGRAMFILES", "PROGRAMFILES(X86)", "PROGRAMW6432",
        "COMMONPROGRAMFILES", "COMMONPROGRAMFILES(X86)", "COMMONPROGRAMW6432",
        "PUBLIC", "ALLUSERSPROFILE", "OS",
        "PROCESSOR_ARCHITECTURE", "PROCESSOR_ARCHITEW6432", "NUMBER_OF_PROCESSORS", "PSMODULEPATH"
    ]

    public static func keeping(_ names: Set<String>, from environment: [String: String]) -> [String: String] {
        environment.filter { names.contains($0.key.uppercased()) }
    }

    public static func installer(from environment: [String: String]) -> [String: String] {
        keeping(installerNames, from: environment)
    }

    /// The block CreateProcessW takes with CREATE_UNICODE_ENVIRONMENT: `name=value` entries sorted without case, each ending in NUL, then one more NUL.
    public static func block(_ environment: [String: String]) -> [UInt16] {
        var seen = Set<String>()
        let entries = environment
            .filter { !$0.key.isEmpty && !$0.key.contains("=") && !$0.key.contains("\u{0}") && !$0.value.contains("\u{0}") }
            .sorted { lhs, rhs in
                let left = Array(lhs.key.uppercased().utf16), right = Array(rhs.key.uppercased().utf16)
                return left == right ? lhs.key < rhs.key : left.lexicographicallyPrecedes(right)
            }
            .filter { seen.insert($0.key.uppercased()).inserted }
        var block: [UInt16] = []
        for (name, value) in entries { block += Array("\(name)=\(value)".utf16) + [0] }
        if entries.isEmpty { block.append(0) }
        block.append(0)
        return block
    }
}
