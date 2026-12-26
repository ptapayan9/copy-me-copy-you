import AppKit

@main
enum Runner {
    static func main() {
        do { try run() } catch {
            FileHandle.standardError.write(Data("FAIL \(error)\n".utf8))
            exit(1)
        }
    }
    static func run() throws {
        let args = CommandLine.arguments
        if args.count == 3 && args[1] == "--installer" {
            let bundle = URL(fileURLWithPath: args[2], isDirectory: true)
            try require(MacSystem.needsInstallation(bundle), "read-only installer detection")
            try require(!MacSystem.needsInstallation(URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)), "developer build detection")
            print("PASS install check • read-only installer and writable checkout distinguished")
            return
        }
        if args.count == 3 && args[1] == "--limits" {
            try CapacityChecks.run(path: args[2])
            return
        }
        if args.count == 4 && args[1] == "--benchmark" {
            try Bench.searchFile(args[2], seed: Int(args[3])!)
            return
        }
        if args.count == 4 && args[1] == "--test-tiff", let width = Int(args[2]) {
            try ImageChecks.sample(width).write(to: URL(fileURLWithPath: args[3]), options: .withoutOverwriting)
            return
        }
        let root = try Vault.canonicalParent(FileManager.default.temporaryDirectory).appendingPathComponent("PointChecks-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        if args.count == 4 && args[1] == "--image-limits", let width = Int(args[2]) {
            try ImageChecks.run(dir: root, width: width, output: args[3])
            return
        }
        let image = try Data(contentsOf: URL(fileURLWithPath: "Artwork/Silver-Point-Desktop.png"))
        if args.count == 4 && args[1] == "--gui" && args[2] == "--profile" {
            _ = NSApplication.shared
            try Profile.run(dir: root, output: args[3], image: image)
            return
        }
        try HistoryChecks.run(root: root, artwork: image)
        if CommandLine.arguments.contains("--gui") {
            _ = NSApplication.shared
            try HistoryChecks.privateBoard(artwork: image)
            try InterfaceChecks.run(artwork: image)
            try SystemChecks.run(root: root, artwork: image)
        }
    }
}
