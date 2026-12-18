import AppKit
import BinManCore
import SwiftUI

/// Offscreen renders of the character work, for checking the art without a screen. Everything is
/// sample data in memory; nothing here reads or changes the user's files except the PNG/WAV written.
///
/// - `--render-moods out.png`: every mood and prop.
/// - `--render-staging out.png`: the crab at every bin, at the narrowest and a wide street.
/// - `--render-seasons out.png`: each season's weather and each occasion.
/// - `--render-christmas out.png`: the Christmas street at every hour, with the snow off, down south,
///   with the setting off and at three widths (`out-widths.png`), Christmas Eve's moon (`out-eve.png`), him in the hat in every mood and
///   size (`out-crab.png`), and Bin Run (`out-game.png`).
/// - `--render-hats out.png`: him with and without the Santa hat, side by side.
/// - `--render-lost-property out.png`, `--render-pegs out.png`: every hat off the lost-property pegs
///   on him, and the peg board (see `LostPropertyRender`).
/// - `--render-life out.png`: the cat, the birds, the milk float and the cyclist.
/// - `--render-lorry out.png`: the collection as a strip of frames.
/// - `--render-onboarding out.png`: every step of the welcome.
/// - `--render-find out.png`: a rummage card over the street.
/// - `--render-shelf out.png`: the trophy shelf, locked and unlocked, and the trophy sprites.
/// - `--render-about out.png`: the About window.
/// - `--render-icon-sizes out.png`: the app icon at 16, 32, 64, 128 and 1024.
/// - `--render-sound DIR`: every sound effect as a WAV, with a summary printed.
/// - `--render-game out.png`: Bin Run as a strip of frames (see `GameRender`).
/// - `--render-replies out.png`: his bubble with 1, 2 and 3 replies, at the narrowest street (940 pt
///   window, chat open) and wide, day and night, light and dark, short and long labels.
@MainActor
enum CharacterRender {
    static func handle(_ args: [String]) -> Bool {
        func path(_ flag: String) -> URL? {
            guard let i = args.firstIndex(of: flag), i + 1 < args.count else { return nil }
            return URL(fileURLWithPath: args[i + 1])
        }
        if let url = path("--render-sound") { renderSound(to: url); return true }
        if let url = path("--render-cg-street") { cgStreet(to: url); return true }
        if args.contains("--bench-game") { GameRender.bench(); return true }
        if args.contains("--bench-street") { benchStreet(); return true }
        if args.contains("--check-game-loop") { exit(GameRender.checkLoop() ? 0 : 1) }
        if args.contains("--print-game-sprites") { GameRender.printSprites(); return true }
        let renders: [(String, (URL) -> Void)] = [
            ("--render-staging", staging), ("--render-seasons", seasons), ("--render-christmas", christmas), ("--render-hats", hats), ("--render-life", life),
            ("--render-lorry", lorry), ("--render-onboarding", onboarding), ("--render-find", find),
            ("--render-shelf", shelf), ("--render-about", about), ("--render-icon-sizes", iconSizes),
            ("--render-replies", replies), ("--render-game", GameRender.strip),
            ("--render-lost-property", LostPropertyRender.sheet), ("--render-pegs", LostPropertyRender.pegs),
        ]
        for (flag, render) in renders {
            if let url = path(flag) { render(url); return true }
        }
        return false
    }

    // MARK: Moods

    static func moods(to url: URL) {
        let moods = CrabMood.allCases
        let rows = stride(from: 0, to: moods.count, by: 5).map { Array(moods[$0..<min($0 + 5, moods.count)]) }
        let sheet = VStack(alignment: .leading, spacing: 16) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                HStack(spacing: 12) {
                    ForEach(Array(row.enumerated()), id: \.offset) { _, mood in
                        VStack {
                            CrabView(mood: mood, still: true).frame(width: 208, height: 160)
                            Text(String(describing: mood)).font(.system(size: 18, design: .monospaced)).foregroundStyle(.white)
                        }
                    }
                }
            }
            // Bin Run: running (both steps), jumping, falling, ducking, and on his back after a bump.
            HStack(spacing: 12) {
                let poses: [(PixelCrab.Pose, Int, Bool, String)] = [(.run, 0, false, "run 1"), (.run, 1, false, "run 2"),
                                                                    (.run, 0, true, "landing"), (.jump, 0, false, "jump"),
                                                                    (.fall, 0, false, "fall"), (.duck, 0, false, "duck"),
                                                                    (.tumble, 0, false, "tumble")]
                ForEach(Array(poses.enumerated()), id: \.offset) { _, p in
                    VStack {
                        Canvas { ctx, _ in
                            var crab = PixelCrab(t: 0.4, mood: .idle, frozen: true)
                            crab.pose = p.0
                            crab.runFrame = p.1
                            crab.squash = p.2
                            crab.outlined = true
                            crab.draw(in: &ctx, cell: 6, origin: CGPoint(x: 12, y: 30))
                        }
                        .frame(width: 168, height: 140)
                        Text(p.3).font(.system(size: 18, design: .monospaced)).foregroundStyle(.white)
                    }
                }
            }
            // Beside a bin: half an eye on it, and the near claw reaching up to hold it.
            HStack(spacing: 12) {
                ForEach([(-1, "reach left"), (1, "reach right")], id: \.0) { side, label in
                    VStack {
                        Canvas { ctx, size in
                            var crab = PixelCrab(t: 0.4, mood: .idle, frozen: true)
                            crab.reach = side
                            crab.facing = side
                            crab.draw(in: &ctx, cell: 8, origin: CGPoint(x: 8, y: 32))
                        }
                        .frame(width: 208, height: 160)
                        Text(label).font(.system(size: 18, design: .monospaced)).foregroundStyle(.white)
                    }
                }
            }
        }
        .padding(20)
        .background(Color(white: 0.16))
        Snapshot.write(sheet, to: url)
    }

    // MARK: The live drawing path

    /// The street drawn the way the running app draws it (Core Graphics into a flipped view),
    /// rather than through a SwiftUI Canvas, to check the two match.
    static func cgStreet(to url: URL) {
        let width = 860.0, height = StreetView.sceneHeight
        let view = PixelCanvasView(frame: NSRect(x: 0, y: 0, width: width, height: height))
        let layout = StreetLayout(width: width, binCount: safeties.count)
        let stand = layout.stand(forBin: 3)
        let bins = levels.indices.map {
            StreetScene.Bin(safety: safeties[$0], level: levels[$0], open: $0 == 3, selected: $0 == 3, bags: kerbBags[$0],
                            crabSide: $0 == 3 ? stand.side : 0)
        }
        let scene = StreetScene(layout: layout, t: 12.3, frozen: false, hour: 20, almanac: Almanac(season: .autumn, occasion: nil, weather: .leaves),
                                life: true, bins: bins, crabX: stand.x, crabMood: .idle, crabWalking: false, crabSide: stand.side,
                                speech: "Morning! Bins out? Let's have a rummage.", typed: 999, lorryElapsed: nil)
        view.drawer = { surface, _, _ in scene.draw(on: surface) }
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }

    // MARK: Sound

    static func renderSound(to dir: URL) {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        print("effect      duration  peak     peak dBFS  max step")
        for effect in SoundEffect.allCases {
            let samples = Chiptune.render(effect)
            let stats = Chiptune.stats(samples)
            try? Chiptune.wav(samples).write(to: dir.appendingPathComponent("\(effect.rawValue).wav"))
            let name = effect.rawValue.padding(toLength: 10, withPad: " ", startingAt: 0)
            print("\(name)  \(String(format: "%6.3fs", stats.duration))  \(String(format: "%.3f", stats.peak))    \(String(format: "%6.1f", stats.peakDBFS))     \(String(format: "%.3f", stats.maxStep))")
        }
    }

    // MARK: Sample street

    nonisolated static let safeties = CleanupCategory.all.map(\.safety)
    nonisolated static let levels = [4, 2, 4, 1, 2, 3, 2, 3, 0, 2, 1]
    nonisolated static let kerbBags = [3, 1, 2, 0, 1, 2, 1, 2, 1, 1, 0]

    /// The street with sample bins, as the scene would draw it with him at `selected`.
    static func scene(width: Double, selected: Int?, hour: Int = 11, minute: Int = 0, mood: CrabMood = .idle,
                      almanac: Almanac = Almanac(season: .autumn, occasion: nil, weather: .clear), life: Bool = false,
                      t: Double = 12.3, speech: String = "", bags: [Int] = kerbBags, awaiting: [Int] = [],
                      lorry: Double? = nil, seagull: Bool = false, crabX: Int? = nil, crate: Int = 1, extras: Int = 0, extrasAwaiting: Int = 0,
                      frozen: Bool = false, levels: [Int] = levels) -> some View {
        let layout = StreetLayout(width: width, binCount: safeties.count)
        let stand = selected.map { layout.stand(forBin: $0) }
        let bins = levels.indices.map {
            StreetScene.Bin(safety: safeties[$0], level: levels[$0], open: $0 == selected, selected: $0 == selected,
                            bags: bags[$0], bagsAwaitingLorry: $0 < awaiting.count ? awaiting[$0] : 0,
                            crabSide: $0 == selected ? stand?.side ?? 0 : 0)
        }
        let s = StreetScene(layout: layout, t: t, frozen: frozen, hour: hour, minute: minute, almanac: almanac, life: life,
                            bins: bins, crabX: crabX ?? stand?.x ?? (layout.cols - layout.crabCols) / 2, crabMood: mood,
                            crabWalking: false, crabSide: crabX == nil ? stand?.side ?? 0 : 0, speech: speech, typed: 999,
                            lorryElapsed: lorry, seagullOnHead: seagull, crate: crate, extras: extras,
                            extrasAwaitingLorry: extrasAwaiting)
        return Canvas { ctx, _ in s.draw(&ctx) }.frame(width: width, height: StreetView.sceneHeight)
    }

    static func label(_ text: String) -> some View {
        Text(text).font(.system(size: 13, weight: .semibold, design: .monospaced)).foregroundStyle(.white)
    }

    // MARK: Staging

    /// Him at every bin, at the narrowest street (560 pt: the window's minimum with the chat open)
    /// and at a wide one.
    static func staging(to url: URL) {
        let sheet = HStack(alignment: .top, spacing: 12) {
            ForEach([560.0, 940.0, 1400.0], id: \.self) { width in
                VStack(alignment: .leading, spacing: 6) {
                    label("\(Int(width)) pt")
                    ForEach(0..<safeties.count, id: \.self) { i in
                        scene(width: width, selected: i)
                    }
                }
            }
        }
        .padding(10)
        .background(Color.black)
        Snapshot.write(sheet, to: url)
    }

    // MARK: Seasons and occasions

    static func seasons(to url: URL) {
        typealias A = Almanac
        let weathers: [(String, A, Int)] = [
            ("autumn, clear", A(season: .autumn, occasion: nil, weather: .clear), 11),
            ("autumn, leaves", A(season: .autumn, occasion: nil, weather: .leaves), 11),
            ("rain", A(season: .autumn, occasion: nil, weather: .rain), 14),
            ("winter, snow", A(season: .winter, occasion: nil, weather: .snow), 10),
            ("winter, frost", A(season: .winter, occasion: nil, weather: .frost), 8),
            ("spring, blossom", A(season: .spring, occasion: nil, weather: .blossom), 11),
        ]
        let occasions: [(String, A, Int)] = [
            ("christmas (dusk)", A(season: .winter, occasion: .christmas, weather: .frost), 18),
            ("new year (night)", A(season: .winter, occasion: .newYear, weather: .clear), 23),
            ("halloween (night)", A(season: .autumn, occasion: .halloween, weather: .leaves), 21),
            ("bonfire night", A(season: .autumn, occasion: .bonfireNight, weather: .clear), 20),
            ("valentine's", A(season: .winter, occasion: .valentines, weather: .clear), 12),
            ("easter", A(season: .spring, occasion: .easter, weather: .blossom), 10),
            ("midsummer", A(season: .summer, occasion: .midsummer, weather: .clear), 15),
            ("dusk, windows coming on", A(season: .autumn, occasion: nil, weather: .clear), 18),
        ]
        func column(_ items: [(String, A, Int)]) -> some View {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(items.enumerated()), id: \.offset) { i, item in
                    label(item.0)
                    // 999.63 catches a fireworks mid-burst.
                    scene(width: 860, selected: 4, hour: item.2, minute: 20, almanac: item.1, life: true,
                          t: item.1.occasion == .bonfireNight || item.1.occasion == .newYear ? 999.63 : 1000 + Double(i) * 0.37)
                }
            }
        }
        let sheet = HStack(alignment: .top, spacing: 12) { column(weathers); column(occasions) }
            .padding(10).background(Color.black)
        Snapshot.write(sheet, to: url)
    }

    // MARK: Christmas

    static func christmas(to url: URL) {
        typealias A = Almanac
        func side(_ suffix: String) -> URL {
            url.deletingPathExtension().deletingLastPathComponent()
                .appendingPathComponent(url.deletingPathExtension().lastPathComponent + suffix + ".png")
        }
        let snowing = A(season: .winter, occasion: .christmas, weather: .snow, christmasDay: .day)
        let lying = A(season: .winter, occasion: .christmas, weather: .clear)
        let eve = A(season: .winter, occasion: .christmas, weather: .snow, christmasDay: .eve)
        let south = A(season: .summer, occasion: .christmas, weather: .clear, christmasDay: .day)
        let off = A(season: .winter, occasion: nil, weather: .clear)
        // Just as the sleigh gets to the moon on an 860 pt street.
        let crossing = 197.1
        let sheet = HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                label("25 December, snowing")
                scene(width: 860, selected: 4, almanac: snowing, life: true, speech: "Merry Christmas! I got socks. Three pairs. Somebody counted.")
                label("dawn, snow lying, none falling")
                scene(width: 860, selected: 1, hour: 6, almanac: lying, life: true)
                label("day, snow lying, none falling, extras")
                scene(width: 860, selected: 2, almanac: lying, life: true, extras: 5)
                label("dusk")
                scene(width: 860, selected: 6, hour: 18, minute: 20, almanac: lying, life: true, extras: 3)
                label("night")
                scene(width: 860, selected: 7, hour: 22, almanac: lying, life: true, extras: 5)
                label("night, Reduce Motion")
                scene(width: 860, selected: 8, hour: 22, almanac: snowing, life: false, frozen: true)
            }
            VStack(alignment: .leading, spacing: 4) {
                label("Christmas Eve, something crossing the moon")
                scene(width: 860, selected: 3, hour: 21, almanac: eve, life: true, t: crossing)
                label("Christmas Eve, dusk")
                scene(width: 860, selected: 5, hour: 19, minute: 10, almanac: eve, life: true)
                label("down south: hat, lights and presents, no snow")
                scene(width: 860, selected: 4, almanac: south, life: true, extras: 4)
                label("dress up off")
                scene(width: 860, selected: 4, almanac: off, life: true, extras: 4)
                label("the lorry")
                scene(width: 860, selected: 9, mood: .waving, almanac: lying, life: true, bags: Array(repeating: 0, count: safeties.count),
                      awaiting: kerbBags, lorry: 1.1)
                label("a gull on the lamp with a mince pie; every bin shut")
                scene(width: 860, selected: nil, almanac: lying, life: true, t: 42, bags: Array(repeating: 0, count: safeties.count),
                      crate: 0, levels: [1, 2, 1, 2, 1, 1, 0, 1, 2, 1, 1])
                label("the gull has had the hat")
                scene(width: 860, selected: 2, mood: .wincing, almanac: lying, life: true, t: 3, speech: Voice.seagullEasterEgg, seagull: true)
            }
        }
        .padding(10).background(Color.black)
        Snapshot.write(sheet, to: url)

        let widths = VStack(alignment: .leading, spacing: 6) {
            ForEach([560.0, 940.0, 1400.0], id: \.self) { width in
                label("\(Int(width)) pt")
                scene(width: width, selected: 3, almanac: snowing, life: true, speech: "Merry Christmas. Kettle's on, hat's on. The lids can wait.", extras: 5)
                scene(width: width, selected: 7, hour: 18, minute: 30, almanac: lying, life: true, extras: 5)
                scene(width: width, selected: 9, hour: 22, mood: .sleeping, almanac: eve, life: true, speech: "Zzz… lovely bit of… sprout…", extras: 5)
            }
        }
        .padding(10).background(Color.black)
        Snapshot.write(widths, to: side("-widths"))

        let sky = VStack(alignment: .leading, spacing: 6) {
            ForEach([560.0, 940.0, 1400.0], id: \.self) { width in
                label("\(Int(width)) pt: no one there, nearing, across, leaving")
                ForEach([100.0, 193.6, 197.1, 200.6], id: \.self) { t in
                    scene(width: width, selected: 2, hour: 22, almanac: eve, life: true, t: t)
                }
            }
        }
        .padding(10).background(Color.black)
        Snapshot.write(sky, to: side("-eve"))

        func stills(_ dark: Bool) -> some View {
            HStack(spacing: 14) {
                Image(nsImage: CrabIcon.menuBar)
                Image(nsImage: CrabIcon.menuBarHat)
                ForEach([21.0, 24.0, 30.0, 48.0, 66.0, 96.0], id: \.self) { w in
                    CrabView(mood: .idle, still: true, roomForProps: false).frame(width: w, height: w * 2 / 3)
                }
                CrabView(mood: .idle, still: true).frame(width: 66, height: 44)
                CrabView(mood: .waving, still: true).frame(width: 168, height: 140)
                CrabView(mood: .happy, still: true).frame(width: 104, height: 80)
            }
            .padding(12)
            .background(dark ? Color(white: 0.12) : Color(white: 0.97))
            .environment(\.wornHat, LostProperty.santa)
        }
        let moods = CrabMood.allCases
        let crab = VStack(alignment: .leading, spacing: 12) {
            ForEach(0..<3, id: \.self) { row in
                HStack(spacing: 8) {
                    ForEach(Array(moods.dropFirst(row * 5).prefix(5).enumerated()), id: \.offset) { _, mood in
                        VStack(spacing: 2) {
                            CrabView(mood: mood, still: true).frame(width: 182, height: 140)
                            label(String(describing: mood))
                        }
                    }
                }
            }
            HStack(spacing: 8) {
                let poses: [(PixelCrab.Pose, Int, String)] = [(.run, 0, "run 1"), (.run, 1, "run 2"), (.jump, 0, "jump"),
                                                              (.fall, 0, "fall"), (.duck, 0, "duck"), (.tumble, 0, "tumble")]
                ForEach(Array(poses.enumerated()), id: \.offset) { _, p in
                    VStack(spacing: 2) {
                        Canvas { ctx, _ in
                            var c = PixelCrab(t: 0.4, mood: .idle, frozen: true)
                            c.pose = p.0; c.runFrame = p.1; c.outlined = true; c.hat = .tall
                            c.draw(in: &ctx, cell: 6, origin: CGPoint(x: 6, y: 30))
                        }
                        .frame(width: 156, height: 136)
                        label(p.2)
                    }
                }
            }
            stills(false)
            stills(true)
        }
        .padding(16).background(Color(white: 0.16))
        .environment(\.wornHat, LostProperty.santa)
        Snapshot.write(crab, to: side("-crab"))
        GameRender.christmas(to: side("-game"), almanac: lying, snowing: snowing)
    }

    /// Him with and without the hat, side by side: at street size by day, dusk and night, every mood and
    /// pose, and small.
    static func hats(to url: URL) {
        let days: [(Int, Almanac)] = [(11, Almanac(season: .winter, occasion: .christmas, weather: .snow)),
                                      (18, Almanac(season: .winter, occasion: .christmas, weather: .clear)),
                                      (22, Almanac(season: .winter, occasion: .christmas, weather: .clear))]
        func strip(_ option: String) -> some View {
            VStack(alignment: .leading, spacing: 4) {
                label(option == "none" ? "no hat" : option)
                HStack(spacing: 2) {
                    ForEach(Array(days.enumerated()), id: \.offset) { _, d in
                        Canvas { ctx, size in
                            let w = 1400.0
                            let layout = StreetLayout(width: w, binCount: 11)
                            let s = StreetScene(layout: layout, t: 12.3, frozen: true, hour: d.0, almanac: option == "none" ? Almanac(season: .winter, occasion: nil, weather: .snow) : d.1, life: false, bins: [], crabX: 8,
                                                crabMood: .idle, crabWalking: false, speech: "", typed: 0, lorryElapsed: nil)
                            s.draw(&ctx)
                        }.frame(width: 210, height: 236).clipped()
                    }
                }
                ForEach(0..<2, id: \.self) { row in
                    HStack(spacing: 2) {
                        ForEach(Array(CrabMood.allCases.dropFirst(row * 8).prefix(8).enumerated()), id: \.offset) { _, mood in
                            Canvas { ctx, _ in
                                    var c = PixelCrab(t: 0.4, mood: mood, frozen: true)
                                c.outlined = true
                                if option != "none" { c.hat = .tall }
                                c.draw(in: &ctx, cell: 6, origin: CGPoint(x: 10, y: 36))
                            }.frame(width: 164, height: 134).background(Color(hex: 0xC9CDD1))
                        }
                    }
                }
                HStack(spacing: 2) {
                    ForEach(Array([PixelCrab.Pose.run, .jump, .fall, .duck, .tumble].enumerated()), id: \.offset) { _, pose in
                        Canvas { ctx, _ in
                            var c = PixelCrab(t: 0.4, mood: .idle, frozen: true)
                            c.outlined = true; c.pose = pose
                            if option != "none" { c.hat = .tall }
                            c.draw(in: &ctx, cell: 4, origin: CGPoint(x: 10, y: 26))
                        }.frame(width: 116, height: 100).background(Color(hex: 0x4A4D56))
                    }
                    ForEach([false, true], id: \.self) { dark in
                        HStack(spacing: 10) {
                            ForEach([16.0, 20.0, 24.0, 30.0, 48.0], id: \.self) { w in
                                Canvas { ctx, size in
                                            var c = PixelCrab(t: 0.4, mood: .idle, frozen: true)
                                    let cell = Double(size.width) / 24
                                    var shift = 0.0
                                    if option != "none" { c.hat = .small; shift = 2 }
                                    c.draw(in: &ctx, cell: cell, origin: CGPoint(x: 0, y: shift * cell))
                                }.frame(width: w, height: w * 2 / 3).clipped()
                            }
                        }.padding(10).background(dark ? Color(white: 0.12) : Color(white: 0.97))
                    }
                }
            }
        }
        let sheet = VStack(alignment: .leading, spacing: 10) { ForEach(["none", "hat"], id: \.self) { strip($0) } }
            .padding(10).background(Color.black)
        Snapshot.write(sheet, to: url)
    }

    /// `--bench-street`: what a frame of the live street costs at 1400 pt, plain and dressed.
    static func benchStreet() {
        let width = 1400.0, scale = 2.0
        guard let ctx = CGContext(data: nil, width: Int(width * scale), height: Int(StreetView.sceneHeight * scale), bitsPerComponent: 8,
                                  bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        ctx.scaleBy(x: scale, y: scale)
        let layout = StreetLayout(width: width, binCount: safeties.count)
        let bins = levels.indices.map {
            StreetScene.Bin(safety: safeties[$0], level: levels[$0], open: $0 == 3, selected: $0 == 3, bags: kerbBags[$0], crabSide: $0 == 3 ? 1 : 0)
        }
        let days: [(String, Almanac)] = [("plain", Almanac(season: .winter, occasion: nil, weather: .clear)),
                                         ("plain, snowing", Almanac(season: .winter, occasion: nil, weather: .snow)),
                                         ("christmas", Almanac(season: .winter, occasion: .christmas, weather: .clear)),
                                         ("christmas, snowing", Almanac(season: .winter, occasion: .christmas, weather: .snow, christmasDay: .eve))]
        for hour in [11, 22] {
            for (name, almanac) in days {
                func frame(_ i: Int) {
                    StreetScene(layout: layout, t: 1000 + Double(i) / 30, frozen: false, hour: hour, almanac: almanac, life: true, bins: bins,
                                crabX: 100, crabMood: .idle, crabWalking: false, crabSide: 1, speech: "", typed: 0, lorryElapsed: nil,
                                crate: 1, extras: 5).draw(on: CGSurface(ctx), speech: false)
                }
                for i in 0..<60 { frame(i) }
                let n = 400, t0 = CACurrentMediaTime()
                for i in 0..<n { frame(i) }
                print(String(format: "%02d:00  %-20@ %.3f ms", hour, name as NSString, (CACurrentMediaTime() - t0) / Double(n) * 1000))
            }
        }
    }

    // MARK: Life

    /// The passers-by, each at a moment it's on screen.
    static func life(to url: URL) {
        let moments: [(String, Double)] = [
            ("the cat on the wall", 50.8), ("the cat, sat down", 55.0), ("gulls flying over", 30.8),
            ("a gull on the lamp post", 42.0), ("the milk float", 100.1), ("a cyclist", 121.5),
        ]
        let sheet = VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(moments.enumerated()), id: \.offset) { _, m in
                label(m.0)
                scene(width: 860, selected: 2, life: true, t: m.1)
            }
            label("the easter egg: a gull on his head")
            scene(width: 860, selected: 2, mood: .wincing, t: 3, speech: Voice.seagullEasterEgg, seagull: true)
        }
        .padding(10).background(Color.black)
        Snapshot.write(sheet, to: url)
    }

    // MARK: Lorry

    /// The collection as a strip of frames: in, a stop at each bin with bags (they hop in), off,
    /// and him waving it away.
    static func lorry(to url: URL) {
        let width = 860.0
        let layout = StreetLayout(width: width, binCount: safeties.count)
        let probe = StreetScene(layout: layout, t: 0, frozen: false, hour: 11, bins: levels.indices.map {
            StreetScene.Bin(safety: safeties[$0], level: levels[$0], open: false, selected: false, bags: 0,
                            bagsAwaitingLorry: kerbBags[$0])
        }, crabX: 0, crabMood: .idle, crabWalking: false, speech: "", typed: 0, lorryElapsed: nil)
        let route = probe.lorryRoute
        // Moments worth seeing: arriving, parked at each stop halfway through its hop, leaving.
        var times: [(String, Double)] = [("0.30 s: arriving", 0.3)]
        var clock = 0.0, x = route.start
        for (i, stop) in route.stops.enumerated() {
            clock += (stop - x) / route.speed
            x = stop
            if i < 3 || i == route.stops.count - 1 {
                times.append((String(format: "%.2f s: stop %d, bags hopping in", clock + route.stopTime * 0.5, i + 1), clock + route.stopTime * 0.5))
            }
            clock += route.stopTime
        }
        times.append((String(format: "%.2f s: leaving", route.duration - 0.25), route.duration - 0.25))
        let sheet = VStack(alignment: .leading, spacing: 4) {
            label(String(format: "Whole round: %.2f s, %d stops, %.2f s each (budget %.1f s)",
                         route.duration, route.stops.count, route.stopTime, LorryRoute.budget))
            ForEach(Array(times.enumerated()), id: \.offset) { _, frame in
                label(frame.0)
                scene(width: width, selected: 4, mood: .scanning, t: frame.1 * 3, speech: Voice.collecting(),
                      bags: Array(repeating: 0, count: safeties.count), awaiting: kerbBags, lorry: frame.1)
            }
            label("after: waving it off")
            scene(width: width, selected: 4, mood: .waving, t: 2, speech: "Lovely. 14 things, 6.1 GB, off to the Trash. Changed your mind? Put it back.",
                  bags: Array(repeating: 0, count: safeties.count))
        }
        .padding(10).background(Color.black)
        Snapshot.write(sheet, to: url)
    }
    // MARK: Onboarding

    static func onboarding(to url: URL) {
        let app = AppModel(persist: false)
        let steps: [(WelcomeView.Step, Bool?, Bool?, Bool)] = [
            (.hello, nil, nil, false), (.deal, nil, nil, false), (.folders, nil, nil, false),
            (.fullDisk, false, nil, false), (.fullDisk, true, nil, false),
            (.headOffice, nil, true, false), (.headOffice, nil, false, false),
            (.binDay, nil, nil, false), (.binDay, nil, nil, true), (.done, nil, nil, false),
        ]
        func card(_ step: (WelcomeView.Step, Bool?, Bool?, Bool)) -> some View {
            let a = AppModel(persist: false)
            a.settings.binDay.enabled = step.3
            return ZStack {
                scene(width: 860, selected: nil)
                Color.black.opacity(0.25)
                WelcomeView(step: step.0, fullDiskOverride: step.1, claudeOverride: step.2)
                    .environment(a).environment(a.settings).environment(a.notifier)
            }
            .frame(width: 860, height: StreetView.sceneHeight + StreetView.labelHeight)
            .clipped()
        }
        _ = app
        let sheet = VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(steps.enumerated()), id: \.offset) { _, step in
                label("\(step.0)" + (step.1.map { $0 ? " (access on)" : " (access off)" } ?? "")
                      + (step.2.map { $0 ? " (claude found)" : " (claude missing)" } ?? "") + (step.3 ? " (set)" : ""))
                card(step)
            }
        }
        .padding(10).background(Color.black)
        Snapshot.write(sheet, to: url)
    }

    // MARK: A rummage find

    static func find(to url: URL) {
        let app = AppModel(persist: false)
        let home = AppPaths.realHome
        let item = ScanItem(url: home.appendingPathComponent("Downloads/Thesis final FINAL (2).docx"), bytes: 2_340_000,
                            modified: Calendar.current.date(from: DateComponents(year: 2021, month: 3, day: 14)), sourceID: "downloads.old")
        let found = RummageFind(item: item, binID: "downloads", reason: .funnyName)
        let installer = RummageFind(item: ScanItem(url: home.appendingPathComponent("Downloads/Firefox 120.0.dmg"), bytes: 131_000_000,
                                                   modified: Calendar.current.date(from: DateComponents(year: 2023, month: 11, day: 2)), sourceID: "downloads.old"),
                                    binID: "downloads", reason: .installerForInstalledApp("Firefox"))
        // As ContentView places it: on the far side of the street from him.
        func shot(_ f: RummageFind, bin: Int) -> some View {
            let left = bin >= 4
            return ZStack(alignment: left ? .leading : .trailing) {
                scene(width: 860, selected: bin, mood: .holdingUp, speech: Voice.rummage(f, binName: "Old downloads"))
                RummageCard(find: f).environment(app.model).padding(left ? .leading : .trailing, 14).padding(.top, 44)
            }
            .frame(width: 860, height: StreetView.sceneHeight)
        }
        let sheet = VStack(spacing: 8) { shot(found, bin: 4); shot(installer, bin: 1) }.padding(10).background(Color.black)
        Snapshot.write(sheet, to: url)
    }

    // MARK: Replies

    static func replies(to url: URL) {
        let short = [Reply("a", "Put out the safe stuff", action: .putOutSafe), Reply("b", "Show me the biggest", action: .showBiggestBin),
                     Reply("c", "Not now", action: .dismiss)]
        let long = [Reply("a", "Twenty years, really?", action: .dismiss), Reply("b", "What about seagulls?", action: .dismiss),
                    Reply("c", "Stop asking for now", action: .snooze)]
        let tiny = [Reply("a", "Go on then", action: .dismiss)]
        let lineShort = "Round done: 6.1 GB about, 4.8 GB safe to bin."
        let lineLong = "Blimey. 27.4 GB about, 22.9 GB of it proper rubbish. Gloves on. Twenty years and I've rarely seen the like."
        func shot(width: Double, bin: Int, replies: [Reply], speech: String, hour: Int, dark: Bool, caption: String) -> some View {
            let layout = StreetLayout(width: width, binCount: safeties.count)
            let stand = layout.stand(forBin: bin)
            let bins = levels.indices.map {
                StreetScene.Bin(safety: safeties[$0], level: levels[$0], open: $0 == bin, selected: $0 == bin, bags: kerbBags[$0],
                                crabSide: $0 == bin ? stand.side : 0)
            }
            let scene = StreetScene(layout: layout, t: 12.3, frozen: false, hour: hour, life: false, bins: bins, crabX: stand.x,
                                    crabMood: .idle, crabWalking: false, crabSide: stand.side, speech: speech, typed: 999,
                                    lorryElapsed: nil, replyLabels: replies.map(\.label))
            return VStack(alignment: .leading, spacing: 4) {
                Text(caption).font(.system(size: 13, weight: .semibold, design: .monospaced)).foregroundStyle(.primary)
                ZStack(alignment: .topLeading) {
                    Canvas { ctx, _ in scene.draw(&ctx) }.frame(width: width, height: StreetView.sceneHeight)
                    ReplyColumn(replies: replies, frames: scene.speechLayout.replies, cell: layout.cell) { _ in }
                }
                .frame(width: width, height: StreetView.sceneHeight)
            }
            .padding(8)
            .background(Color(nsColor: .windowBackgroundColor))
            .environment(\.colorScheme, dark ? .dark : .light)
        }
        let sheet = VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 10) {
                    shot(width: 560, bin: 0, replies: tiny, speech: "Quiet, isn't it? Fancy a chat?", hour: 11, dark: false, caption: "560 (940 + chat) · 1 reply · left bin · light")
                    shot(width: 560, bin: 3, replies: Array(short.prefix(2)), speech: lineShort, hour: 11, dark: false, caption: "560 · 2 replies · middle bin")
                    shot(width: 560, bin: 9, replies: short, speech: lineShort, hour: 22, dark: true, caption: "560 · 3 replies · last bin · night · dark")
                    shot(width: 560, bin: 2, replies: long, speech: lineLong, hour: 11, dark: false, caption: "560 · 3 long labels · longest line")
                    shot(width: 560, bin: 5, replies: long, speech: lineLong, hour: 22, dark: true, caption: "560 · long labels · right half · dark")
                }
                VStack(alignment: .leading, spacing: 10) {
                    shot(width: 900, bin: 0, replies: short, speech: lineShort, hour: 11, dark: false, caption: "900 (1300 + chat) · 3 replies · left bin")
                    shot(width: 900, bin: 6, replies: long, speech: lineLong, hour: 22, dark: true, caption: "900 · long labels · longest line · dark")
                    shot(width: 940, bin: 4, replies: Array(long.prefix(2)), speech: lineShort, hour: 7, dark: false, caption: "940 (no chat) · 2 replies · dawn")
                }
            }
            shot(width: 1300, bin: 3, replies: short, speech: lineLong, hour: 11, dark: false, caption: "1300 (no chat) · 3 replies · light")
            shot(width: 1300, bin: 9, replies: long, speech: lineShort, hour: 22, dark: true, caption: "1300 · long labels · last bin · dark")
        }
        .padding(12)
        .background(Color(white: 0.16))
        Snapshot.write(sheet, to: url)
    }

    // MARK: Shelf

    static func shelf(to url: URL) {
        let none = AppModel(persist: false)
        let some = AppModel(persist: false)
        let home = AppPaths.realHome.path
        let cal = Calendar.current
        func day(_ m: Int, _ d: Int, _ h: Int = 10) -> Date { cal.date(from: DateComponents(year: 2026, month: m, day: d, hour: h))! }
        func haul(_ sizes: [Int64], _ date: Date, _ trigger: Haul.Trigger = .manual, bin: String = "caches") -> Haul {
            Haul(date: date, trigger: trigger, items: sizes.enumerated().map {
                Haul.Item(originalPath: "\(home)/Library/Caches/i\($0.offset)", bytes: $0.element, trashPath: nil, binID: bin)
            })
        }
        let gb: Int64 = 1_000_000_000
        some.model.kerb.loadSample(kerb: KerbStore(items: []), hauls: [
            haul([300_000_000], day(9, 3)), haul([6 * gb, 2 * gb], day(9, 10), .binDay),
            haul([3 * gb, 3 * gb], day(10, 1), bin: "xcode"), haul(Array(repeating: 20_000_000, count: 140), day(10, 8, 1)),
        ], restorable: [], events: [HaulEvent(kind: .skipEmptied, date: day(10, 9), bytes: 4 * gb)])
        // And a few runs of the game (in memory only).
        some.settings.character.binRun = BinRunRecord(best: 2350, runs: 12, runnerDate: day(10, 12), faceplantDate: day(10, 11))
        func panel(_ app: AppModel) -> some View {
            ShelfView().environment(app.model)
                .background(Color(nsColor: .windowBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 10))
        }
        // The sprites big, so the pixels can be checked.
        let sprites = HStack(spacing: 10) {
            ForEach(Trophy.allCases) { t in
                VStack(spacing: 4) {
                    TrophyView(trophy: t).frame(width: 72, height: 72)
                    Text(t.name).font(.system(size: 9, design: .monospaced)).foregroundStyle(.white).frame(width: 72).lineLimit(2)
                }
            }
        }
        let toast = TrophyToast(award: TrophyAward(trophy: .tenGigs, date: Date()))
        let sheet = VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 16) { panel(none); panel(some) }
            sprites
            HStack(spacing: 16) { toast; scene(width: 520, selected: 1, mood: .happy, speech: Voice.trophyEarned(.tenGigs)) }
        }
        .padding(14).background(Color(white: 0.16))
        Snapshot.write(sheet, to: url)
    }

    // MARK: About

    static func about(to url: URL) {
        let fresh = AppModel(persist: false)
        let old = AppModel(persist: false)
        old.model.kerb.loadSample(kerb: KerbStore(items: []), hauls: KerbRender.sampleKerb().1, restorable: [])
        let sheet = HStack(alignment: .top, spacing: 16) {
            AboutView().environment(fresh.model).background(Color(nsColor: .windowBackgroundColor))
            AboutView().environment(old.model).background(Color(nsColor: .windowBackgroundColor))
        }
        .padding(16).background(Color(nsColor: .underPageBackgroundColor))
        Snapshot.write(sheet, to: url)
    }

    // MARK: Icon

    /// The app icon as it'll be seen: 1024 down to 16, scaled the way `build-app.sh` scales it.
    static func iconSizes(to url: URL) {
        let image = CrabIcon.dock
        let sheet = HStack(alignment: .bottom, spacing: 18) {
            ForEach([16.0, 32, 64, 128, 256], id: \.self) { size in
                VStack {
                    Image(nsImage: CrabIcon.scaled(size)).interpolation(.high).frame(width: size, height: size)
                    Text("\(Int(size))").font(.caption.monospaced()).foregroundStyle(.white)
                }
            }
            VStack {
                Image(nsImage: image).resizable().frame(width: 512, height: 512)
                Text("1024 (shown at half)").font(.caption.monospaced()).foregroundStyle(.white)
            }
        }
        .padding(16).background(Color(white: 0.5))
        Snapshot.write(sheet, to: url)
    }
}
