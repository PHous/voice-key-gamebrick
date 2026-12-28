import Foundation

@main struct InstallationTest {
    static func expect(_ failure: GameBrickInstall.Failure, _ operation: () throws -> Void) throws {
        do {
            try operation()
            fatalError("Expected \(failure)")
        } catch let error as GameBrickInstall.Failure {
            precondition(error == failure, "Unexpected \(error)")
        }
    }

    static func main() throws {
        precondition(GameBrickInstall.launch(installed: false, community: true) == .dragToInstall)
        precondition(GameBrickInstall.launch(installed: false, community: false) == .installer)
        for community in [true, false] {
            precondition(GameBrickInstall.launch(installed: true, community: community) == .dashboard)
        }
        let files = FileManager.default
        let package = URL(fileURLWithPath: CommandLine.arguments[1])
        let home = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let applications = home.appendingPathComponent("Applications")
        let copy = applications.appendingPathComponent("Voice Key GameBrick.app")
        try files.createDirectory(at: applications, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: home) }
        for path in ["/Volumes/Voice Key/Voice Key GameBrick.app", "/Applications-old/Test.app",
                     "/private/var/folders/example/AppTranslocation/ID/d/Test.app"] {
            precondition(!GameBrickInstall.isInstalled(URL(fileURLWithPath: path), home: home))
        }
        precondition(!GameBrickInstall.isInstalled(home.appendingPathComponent("Downloads/Test.app"), home: home))
        precondition(GameBrickInstall.isInstalled(GameBrickInstall.destination))
        precondition(GameBrickInstall.isInstalled(applications.appendingPathComponent("Tools/Renamed.app"), home: home))
        try GameBrickInstall.install(from: package, to: copy, updating: false)
        precondition(GameBrickInstall.isInstalled(copy, home: home))
        try expect(.running) {
            try GameBrickInstall.install(from: package, to: copy, updating: true, running: { true })
        }
        try expect(.older) { try GameBrickInstall.validateUpdate(old: "21", new: "20") }
        try expect(.older) { try GameBrickInstall.validateUpdate(old: nil, new: "20") }
        try GameBrickInstall.validateUpdate(old: "9", new: "10")
        try GameBrickInstall.install(from: package, to: copy, updating: true, running: { false })
        let alias = applications.appendingPathComponent("Other.app")
        try files.createSymbolicLink(at: alias, withDestinationURL: package)
        precondition(!GameBrickInstall.isInstalled(alias, home: home))
        try expect(.occupied) { try GameBrickInstall.install(from: package, to: alias, updating: true) }
        let invalid = home.appendingPathComponent("Broken.app")
        try files.copyItem(at: package, to: invalid)
        try Data("invalid".utf8).write(to: invalid.appendingPathComponent("Contents/Resources/AppIcon.icns"))
        try expect(.invalid) { try GameBrickInstall.install(from: invalid, to: copy, updating: true) }
        let icon = "Contents/Resources/AppIcon.icns"
        precondition(files.contentsEqual(atPath: copy.appendingPathComponent(icon).path,
                                         andPath: package.appendingPathComponent(icon).path))
        print("安装路径、首次安装、升级、运行中保护、降级及损坏包测试通过")
    }
}
