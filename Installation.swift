import AppKit
import Security

enum GameBrickInstall {
    static let standardID = "local.voicekey.gamebrick.oss"
    static let communityID = "local.voicekey.gamebrick.community"
    static let community = Bundle.main.bundleIdentifier == communityID || Bundle.main.bundleIdentifier == standardID
    static let appName = Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "Voice Key GameBrick"

    // The certificate-checked installer is only for the standard build.
    // Community builds use Finder and a separate preferences domain.
    enum Launch { case dashboard, dragToInstall, installer }
    static func launch(installed: Bool, community: Bool) -> Launch {
        if installed { return .dashboard }
        return community ? .dragToInstall : .installer
    }

    static let destination = URL(fileURLWithPath: "/Applications/Voice Key GameBrick OSS.app", isDirectory: true)
    static let source = Bundle.main.bundleURL
    static var installed: Bool { isInstalled(source) }

    // A Finder copy may be renamed or placed in the user's Applications folder.
    // Never request permissions from a disk image, Downloads or App Translocation.
    static func isInstalled(_ app: URL, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> Bool {
        let path = app.resolvingSymlinksInPath().standardizedFileURL.path
        let roots = [destination.deletingLastPathComponent(), home.appendingPathComponent("Applications")]
        return roots.contains { root in
            let base = root.resolvingSymlinksInPath().standardizedFileURL.path
            return path.hasPrefix(base + "/") && path.hasSuffix(".app")
        }
    }

    enum Failure: LocalizedError {
        case invalid, mismatch, running, older, occupied

        var errorDescription: String? {
            switch self {
            case .invalid: return "安装包校验失败。请重新获取完整的安装包。"
            case .mismatch: return "新版签名与已安装版本不同，已保留原应用。请联系提供安装包的人。"
            case .running: return "请先退出正在运行的 Voice Key，再点更新。"
            case .older: return "已安装的版本更新，请直接打开已安装的应用。"
            case .occupied: return "目标位置已有其他文件，已停止安装。"
            }
        }
    }

    private static func identity(_ url: URL) throws -> Data {
        let flags = SecCSFlags()
        var code: SecStaticCode?
        var requirement: SecRequirement?
        var data: CFData?
        let strict = SecCSFlags(rawValue: kSecCSStrictValidate | kSecCSCheckAllArchitectures | kSecCSCheckNestedCode)
        guard SecStaticCodeCreateWithPath(url as CFURL, flags, &code) == errSecSuccess, let code,
              SecStaticCodeCheckValidity(code, strict, nil) == errSecSuccess,
              SecCodeCopyDesignatedRequirement(code, flags, &requirement) == errSecSuccess, let requirement,
              SecRequirementCopyData(requirement, flags, &data) == errSecSuccess, let data,
              Bundle(url: url)?.bundleIdentifier == standardID else { throw Failure.invalid }
        return data as Data
    }

    static func verifyInstalled(afterCopy: Bool) throws {
        let installedIdentity = try identity(destination)
        if afterCopy, try identity(source) != installedIdentity { throw Failure.mismatch }
    }

    static func validateUpdate(old: String?, new: String?) throws {
        guard let old, let new, let oldBuild = Int(old), let newBuild = Int(new),
              newBuild >= oldBuild else { throw Failure.older }
    }

    private static func anotherInstanceRunning() -> Bool {
        NSRunningApplication.runningApplications(withBundleIdentifier: standardID)
            .contains { $0.processIdentifier != getpid() && !$0.isTerminated }
    }

    static func install(from package: URL, to target: URL, updating: Bool,
                        running: () -> Bool = anotherInstanceRunning) throws {
        let files = FileManager.default
        let requirement = try identity(package)
        if updating {
            let info = try target.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard info.isDirectory == true, info.isSymbolicLink != true else { throw Failure.occupied }
            guard try identity(target) == requirement else { throw Failure.mismatch }
        }
        let folder = try files.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                   appropriateFor: target.deletingLastPathComponent(), create: true)
        defer { try? files.removeItem(at: folder) }
        let staged = folder.appendingPathComponent(target.lastPathComponent)
        try files.copyItem(at: package, to: staged)
        guard try identity(staged) == requirement else { throw Failure.invalid }
        guard updating else {
            try files.moveItem(at: staged, to: target)
            return
        }
        let properties = try target.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard properties.isDirectory == true, properties.isSymbolicLink != true else { throw Failure.occupied }
        guard try identity(target) == requirement else { throw Failure.mismatch }
        try validateUpdate(old: Bundle(url: target)?.object(forInfoDictionaryKey: "CFBundleVersion") as? String,
                           new: Bundle(url: staged)?.object(forInfoDictionaryKey: "CFBundleVersion") as? String)
        guard !running() else { throw Failure.running }
        _ = try files.replaceItemAt(target, withItemAt: staged, options: .usingNewMetadataOnly)
    }
}
