#if MEASURE
import Foundation

@main
enum Measure {
    static func main() {
        let args = CommandLine.arguments
        do {
            guard args.count == 4, let seed = Int(args[2]) else { throw CheckFailed(reason: "expected file, seed, mode") }
            try Bench.searchFile(args[1], seed: seed, mode: args[3])
        } catch {
            FileHandle.standardError.write(Data("FAIL \(error)\n".utf8))
            exit(1)
        }
    }
}
#endif
