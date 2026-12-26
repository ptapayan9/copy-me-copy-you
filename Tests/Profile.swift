import AppKit
import CryptoKit
import QuartzCore

enum Profile {
    static func run(dir: URL, output: String, image: Data) throws {
        let store = dir.appendingPathComponent("scale.sqlite").path
        let suite = "dev.copyme.copyyou.profile-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defaults.set(true, forKey: "historyStarted")
        defer { defaults.removePersistentDomain(forName: suite) }
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let key = SymmetricKey(size: .bits256)
        let tests = 10000
        let initial = physicalBytes()
        var data = ["metric,index,value"]
        func note(_ name: String, _ index: Int, _ n: UInt64) {
            data.append("\(name),\(index),\(n)")
        }
        func memory(_ name: String) {
            let n = physicalBytes()
            note(name + "_footprint", 0, n)
            print("\(name) • \(String(format: "%.2f", Double(n) / 1048576)) MiB")
        }
        note("pre_fixture_footprint", 0, initial)
        let begin = ticks()
        try autoreleasepool {
            let vault = try Vault(path: store, key: key)
            let stamp = UInt64(Date().timeIntervalSince1970)
            try vault.transaction {
                for i in 0..<tests {
                    let item = Bench.fixture(i, seed: 107)
                    let clip = try Capture.text("\(item.summary.snippet) #\(i)", source: item.summary.source)
                    _ = try vault.insert(clip, stamp: stamp - UInt64((tests - i) / 10))
                }
            }
        }
        note("fixture_build_ns", 0, ticks() - begin)
        memory("after_fixture")
        let app = Application(defaults: defaults, testing: true, board: { board }, vault: { try Vault(path: store, key: key) })
        let started = ticks()
        app.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))
        defer { app.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification)) }
        try waitFor("10k startup", seconds: 30) { app.ready && app.count == tests }
        note("load_10000_ns", 0, ticks() - started)
        memory("ready")
        func settle(_ seconds: TimeInterval) { autoreleasepool { RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds)) } }
        func idle(_ name: String, _ duration: TimeInterval) {
            let begin = ticks()
            let cpu = clock()
            settle(duration)
            let elapsed = ticks() - begin
            let used = UInt64(clock() - cpu) * 1_000_000_000 / UInt64(CLOCKS_PER_SEC)
            note(name + "_cpu_ns", 0, used)
            note(name + "_wall_ns", 0, elapsed)
            print("\(name) • \(String(format: "%.3f", Double(used) * 100 / Double(elapsed)))% of one core")
        }
        idle("hidden", 4)
        let immediate = output.contains("Immediate")
        for i in -3..<36 {
            try autoreleasepool {
                let start = ticks()
                app.openHistory()
                let returned = ticks()
                try waitFor("open 10k") { app.palette?.results.count == tests }
                guard let panel = app.palette else { throw CheckFailed(reason: "missing panel") }
                let loaded = ticks()
                panel.glass.layoutSubtreeIfNeeded()
                panel.window.displayIfNeeded()
                CATransaction.flush()
                let ns = ticks() - start
                note(i == -3 ? "cold_open_ns" : (i < 0 ? "warmup_ns" : "open_ns"), i, ns)
                if i == 0 { memory("open") }
                if i >= 0 {
                    note("dispatch_ns", i, returned - start)
                    note("results_ns", i, loaded - returned)
                    note("present_ns", i, ns - (loaded - start))
                }
                if !immediate { settle(0.080) }
                let query = "git log"
                panel.search.stringValue = query
                let searchTime = ticks()
                panel.request()
                let keyed = ticks()
                try waitFor("filter pipeline") { panel.results.count > 0 && panel.results.count < tests }
                panel.window.displayIfNeeded()
                CATransaction.flush()
                if i >= 0 {
                    note("search_ui_ns", i, ticks() - searchTime)
                    note("keyed_ns", i, keyed - searchTime)
                }
                panel.hide()
                settle(0.018)
            }
        }
        memory("after_36")
        idle("after_36", 13)
        memory("after_panel_release")
        let beginReopen = ticks()
        app.openHistory()
        try waitFor("reopen after idle") { app.palette?.results.count == tests }
        app.palette?.window.displayIfNeeded()
        CATransaction.flush()
        note("reopen_after_idle_ns", 0, ticks() - beginReopen)
        app.palette?.hide()
        for i in 0..<12 {
            try autoreleasepool {
                let content = "controller-unique-\(i)"
                board.clearContents()
                board.setString(content, forType: .string)
                let t = ticks()
                app.poll()
                app.openHistory()
                try waitFor("add and fetch") { app.palette?.results.count == tests && app.palette?.results[0].summary.snippet == content }
                note("capture_and_open_ns", i, ticks() - t)
                app.palette?.hide()
            }
            if i == 0 || i == 5 || i == 11 { memory("mutation_\(i)") }
        }
        settle(0.35)
        memory("before_clear")
        app.clearHistory()
        try waitFor("reset") { app.count == 0 }
        memory("after_clear")
        try autoreleasepool {
            board.clearContents()
            board.setData(image, forType: .png)
            let capture = ticks()
            try waitFor("automatic PNG") { app.count == 1 }
            note("image_watched_ns", 0, ticks() - capture)
            memory("after_image_saved")
            app.openHistory()
            try waitFor("image open") { app.palette?.results.count == 1 }
            settle(0.25)
            memory("image_preview")
            app.palette?.act(.copy)
            try waitFor("image restore") { app.palette?.window.isVisible == false }
            try require(board.data(forType: .png) == image, "PNG fidelity")
            memory("after_image_paste")
        }
        settle(0.5)
        memory("after_pool")
        for step in [200, 125, 80, 40, 15] {
            let orig = app.count
            for i in 0..<20 {
                board.clearContents()
                board.setString("synthetic-\(step)-\(i)", forType: .string)
                settle(Double(step) / 1000)
            }
            settle(0.4)
            let saved = app.count - orig
            note("saved_of_20", step, UInt64(saved))
            print("Interval \(step) ms • \(saved)/20 recorded")
        }
        settle(1)
        memory("closed")
        idle("after_use", 4)
        memory("settled")
        note("panel_retained_before_repeats", 0, app.palette == nil ? 0 : 1)
        try autoreleasepool {
            for i in 0..<20 {
                try autoreleasepool {
                    let text = "post-use-\(i)"
                    board.clearContents()
                    board.setString(text, forType: .string)
                    app.poll()
                    app.openHistory()
                    try waitFor("new item") { app.palette?.results.items.last?.summary.snippet == text }
                    app.palette?.choose(.images)
                    try waitFor("select saved image") { app.palette?.results.count == 1 }
                    settle(0.05)
                    app.palette?.act(.copy)
                    try waitFor("image repeated") { app.palette?.window.isVisible == false }
                    try require(board.data(forType: .png) == image, "image repeated")
                    note("repeated_image_footprint", i, physicalBytes())
                }
            }
        }
        settle(1)
        memory("after_repeats")
        note("panel_retained", 0, app.palette == nil ? 0 : 1)
        try data.joined(separator: "\n").appending("\n").write(toFile: output, atomically: true, encoding: .utf8)
    }
}
