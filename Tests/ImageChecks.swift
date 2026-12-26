import Foundation
import ImageIO
import CryptoKit

enum ImageChecks {
    static func sample(_ width: Int) throws -> Data {
        guard [1920, 3840, 5120].contains(width) else { throw CheckFailed(reason: "unexpected test dimension") }
        let height = width * 9 / 16
        var pixels = Data(count: width * height * 4)
        pixels.withUnsafeMutableBytes { (raw: UnsafeMutableRawBufferPointer) in
            let p = raw.bindMemory(to: UInt32.self)
            for i in p.indices { p[i] = UInt32(i) &* 2654435761 | 0xff000000 }
        }
        let data = NSMutableData()
        guard let provider = CGDataProvider(data: pixels as CFData),
              let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                                  bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                                  provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent),
              let out = CGImageDestinationCreateWithData(data, "public.tiff" as CFString, 1, nil) else {
            throw CheckFailed(reason: "TIFF fixture")
        }
        CGImageDestinationAddImage(out, image, [kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFCompression: 1]] as CFDictionary)
        try require(CGImageDestinationFinalize(out), "TIFF encoding")
        return data as Data
    }
    static func run(dir: URL, width: Int, output: String) throws {
        let path = dir.appendingPathComponent("image.sqlite").path
        let key = SymmetricKey(size: .bits256)
        let history = try History(vault: Vault(path: path, key: key))
        var lines = ["phase,width,ns,bytes,footprint,peak"]
        func log(_ phase: String, _ t: UInt64, _ n: Int) {
            let elapsed = ticks() - t
            lines.append("\(phase),\(width),\(elapsed),\(n),\(physicalBytes()),\(physicalBytes(peak: true))")
        }
        let asset = dir.appendingPathComponent("source.tiff")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
        process.arguments = ["--test-tiff", String(width), asset.path]
        try process.run()
        process.waitUntilExit()
        try require(process.terminationStatus == 0, "fixture subprocess")
        log("ready", ticks(), 0)
        var digest: SHA256.Digest?
        let item = try autoreleasepool { () throws -> Item in
            let payload = try Data(contentsOf: asset)
            digest = SHA256.hash(data: payload)
            log("fixture", ticks(), payload.count)
            let t = ticks()
            let original = try Capture.image(payload, format: "public.tiff", source: "Test")
            try require(original.summary.width == width, "unexpected TIFF dimensions")
            let item = try history.add(original)
            log("write", t, payload.count)
            return item
        }
        log("committed", ticks(), 0)
        for side in [76, 900, 76, 900] {
            try autoreleasepool {
                let t = ticks()
                let data = try history.vault.load(item.id)
                guard let thumb = Capture.thumbnail(data, maxPixels: side) else { throw CheckFailed(reason: "TIFF thumbnail") }
                log("preview_\(side)", t, data.count)
                try require(thumb.width == side && thumb.height <= side, "thumbnail dimensions")
            }
        }
        log("after_preview", ticks(), 0)
        try autoreleasepool {
            let t = ticks()
            let result = try history.restore(item)
            log("restore", t, result.bytes.count)
            try require(SHA256.hash(data: result.bytes) == digest, "full TIFF checksum")
        }
        log("after_restore", ticks(), 0)
        try history.clear()
        log("cleared", ticks(), 0)
        Thread.sleep(forTimeInterval: 0.6)
        log("settled", ticks(), 0)
        try lines.joined(separator: "\n").appending("\n").write(toFile: output, atomically: true, encoding: .utf8)
        print("PASS full TIFF • \(width) px, \(item.size) bytes, exact restore, peak \(physicalBytes(peak: true) / 1_048_576) MiB")
    }
}
