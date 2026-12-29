// Checks the app without showing a window. Run by check.py, which makes the raw files.
import AppKit
import Metal
import simd

var failures = 0
func check(_ passed: Bool, _ what: @autoclosure () -> String, line: Int = #line) {
    if !passed { failures += 1; print("line \(line): \(what())") }
}
func equal<T: Equatable>(_ a: T, _ b: T, line: Int = #line) { check(a == b, "\(a) is not \(b)", line: line) }

let folder = URL(filePath: CommandLine.arguments[1])
let photos = FuseSetup.rawFiles(in: [folder.appending(path: "bracket")])

func testCommand() throws {
    equal(photos.map(\.lastPathComponent), ["a1.dng", "a2.dng", "a10.dng"])  // As the Finder sorts
    var setup = FuseSetup()
    equal(setup.problem, "Add photos first.")
    setup.add(photos + photos)
    setup.add(photos)
    equal(setup.photoCount, 3)
    equal(setup.output, folder.appending(path: "bracket/a1-10.exr"))
    // A name in use, by any of the files a fuse writes, gets a number.
    for (taken, next) in [("a1-10.json", "a1-10-2.exr"), ("a1-10-2.exr", "a1-10-3.exr")] {
        try Data().write(to: folder.appending(path: "bracket/\(taken)"))
        setup.nameResult()
        equal(setup.output, folder.appending(path: "bracket/\(next)"))
        equal(setup.replacements().confirm, [])
    }
    for taken in ["a1-10.json", "a1-10-2.exr"] { try FileManager.default.removeItem(at: folder.appending(path: "bracket/\(taken)")) }
    setup.nameResult()
    func name(_ files: String...) -> String { FuseSetup.resultName(for: files.map { URL(filePath: "/p/\($0)") }) }
    equal(name("0A1A6809.CR3", "0A1A6803.CR3", "0A1A6805.CR3"), "0A1A6803-6809")
    equal(name("IMG_9998.CR3", "IMG_0002.CR3"), "IMG_0002-9998")
    equal(name("0A1A6803.CR3"), "0A1A6803-fused")
    var fewer = setup
    fewer.brackets[0].photos.removeLast()
    equal(fewer.output?.lastPathComponent, "a1-2.exr")
    fewer.outputChosen = true
    fewer.brackets[0].photos.removeLast()
    equal(fewer.output?.lastPathComponent, "a1-2.exr")
    equal(name("short.dng", "long.dng"), "long-short")
    equal(name("a_1.dng", "b_2.dng"), "a_1-b_2")
    equal(setup.problem, nil)
    let out = URL(filePath: "/x/o.exr")
    equal(setup.arguments(output: out, force: false), ["-o", "/x/o.exr", "--flags"] + photos.map(\.path))
    check(!setup.noise && setup.recipe.contains("--aux"), "no noise unless asked, and images of earlier versions stay valid")
    setup.white = .illuminant
    check(setup.problem != nil, "a light needs a name")
    setup.whiteText = " D55 "
    setup.align = .apply
    for option in ["-o", "—output", "--report", "--groups", "--force", "--write-cfa"] {
        setup.other = "--threads 2 " + option + " extra"
        check(setup.problem != nil, "Other options cannot redirect the fuse with \(option)")
    }
    setup.other = "--noise '3e-5,2e-8' --threads 2"
    setup.removeFringes = false
    equal(setup.arguments(output: out, force: true).dropLast(3), ["-o", "/x/o.exr", "--force", "--wb", "illuminant:D55", "--ca", "off", "--align", "apply", "--flags", "--noise", "3e-5,2e-8", "--threads", "2"])

    setup.addBracket()
    equal(setup.problem, "“bracket 2” has no photos.")
    setup.add([photos[0]], to: setup.brackets[1].id)
    setup.brackets[1].isFiltered = true
    equal(setup.brackets[1].filter, .measured)
    setup.brackets[1].measuresFilter = false
    check(setup.problem != nil, "a known filter needs its strength")
    let invalidProject = folder.appending(path: "invalid.project.json")
    for invalid in ["", "nan", "inf", "1,-1,2", "65"] {
        setup.brackets[1].stops = invalid
        check(setup.problem != nil, "invalid filter strength \(invalid)")
        do { try setup.save(to: invalidProject); check(false, "saved invalid filter") } catch is Failure {}
        check(!FileManager.default.fileExists(atPath: invalidProject.path), "no partial project")
    }
    setup.brackets[1].stops = "9.5, 10,10.5"
    setup.brackets[1].masks[.contribution] = URL(filePath: "/x/m.png")
    equal(setup.problem, nil)
    equal(setup.arguments(output: out, force: false).prefix(2), ["--groups", "/x/o.project.json"])
    let root = try JSONSerialization.jsonObject(with: setup.manifest!) as! [String: Any], json = ["groups": root["groups"] as! [[String: Any]]]
    equal((root["settings"] as! [String: Any])["white"] as? [String: String], ["type": "illuminant", "light": "D55"])
    equal(json["groups"]![1]["ev"] as! [Double], [9.5, 10, 10.5])
    equal(json["groups"]![1]["contribution_mask"] as! String, "/x/m.png")
    check(json["groups"]![0]["ev"] == nil, "the main bracket has no filter")
    // The filter is compared with the nearest unfiltered bracket before it unless one is chosen.
    equal(json["groups"]![1]["calibration_reference"] as? String, "main")
    var reordered = setup
    reordered.moveUp(reordered.brackets[1].id)
    check(reordered.problem != nil, "moving a filter to the top must not silently discard it")
    do { try reordered.save(to: invalidProject); check(false, "saved without the filter") } catch is Failure {}
    reordered.moveUp(reordered.brackets[1].id)
    equal(reordered.recipe, setup.recipe)
    setup.addBracket()
    setup.add([photos[1]], to: setup.brackets[2].id)
    let open = setup.brackets[2].id
    setup.moveUp(open)
    equal(setup.brackets.map(\.name), ["main", "bracket 3", "bracket 2"])
    equal(setup.reference(of: setup.brackets[2])?.id, open)
    setup.brackets[1].masks[.drift] = URL(filePath: "/x/d.png")  // Means nothing without a filter
    setup.brackets[1].matchGlare = false
    setup.brackets[2].reference = setup.brackets[0].id
    setup.brackets[2].masks[.drift] = URL(filePath: "/x/d.png")
    let file = folder.appending(path: "set.project.json")
    setup.output = folder.appending(path: "set.exr")  // The paths start at the folder of the project
    try setup.manifest!.write(to: file)
    var again = FuseSetup()
    try again.load(file)
    equal(again.output, folder.appending(path: "set.exr"))
    equal(again.manifest, setup.manifest)
    equal(again.recipe, setup.recipe)
    equal([again.whiteText, again.other], ["D55", setup.other])
    check(again.white == .illuminant && again.align == .apply && !again.removeFringes, "the settings come back")
    check(String(decoding: again.manifest!, as: UTF8.self).components(separatedBy: "drift_mask").count == 2, "only the filtered bracket has a drift mask")
    equal(again.brackets.map(\.photos.count), [3, 1, 1])
    try Data(#"{"groups": [{"name": "a", "frames": ["p.dng"], "valid_mask": "m.png"}, {"name": "b", "frames": ["q.dng"], "ev": "auto"}]}"#.utf8).write(to: file)
    try again.load(file)
    equal(again.brackets.map { $0.photos[0].path }, [folder.path + "/p.dng", folder.path + "/q.dng"])
    equal(again.brackets[0].masks[.valid]?.path, folder.path + "/m.png")
    equal(again.brackets[1].filter, .measured)
    for invalid in ["missing", "b"] {
        let bad = #"{"groups":[{"name":"a","frames":["p.dng"]},{"name":"b","frames":["q.dng"],"ev":"auto","calibration_reference":"\#(invalid)"}]}"#
        try Data(bad.utf8).write(to: file)
        do { try again.load(file); check(false, "changed a bad reference to the main bracket") } catch is Failure {}
    }
    equal(again.white, .illuminant)  // A file without settings leaves them
    try Data(#"{"groups": [{"name": "a", "frames": ["p.dng"]}], "settings": {"white": "custom:2,1,1.5", "brightness": "luminance", "f_number": "8"}}"#.utf8).write(to: file)
    try again.load(file)
    equal([again.whiteText, again.fNumber, again.other], ["2,1,1.5", "8", ""])
    check(again.white == .custom && again.align == .off && again.removeFringes, "what the settings leave out is the default")
    try Data(#"{"groups": [{"name": "a", "frames": ["x.dng"]}], "settings": {"white": "purple"}}"#.utf8).write(to: file)
    do { try again.load(file); check(false, "an unknown setting") } catch { equal([again.whiteText, again.brackets[0].photos[0].lastPathComponent], ["2,1,1.5", "p.dng"]) }
    // The white is saved in parts, comes back the same and still fits an image made before.
    let recipe = again.recipe
    equal(again.problem, nil)
    try again.save(to: file)
    check(String(decoding: try Data(contentsOf: file), as: UTF8.self).filter { !$0.isWhitespace }.contains(#""white":{"multipliers":[2,1,1.5],"type":"custom"}"#), "a white in parts")
    try again.load(file)
    equal([again.recipe, [again.whiteText]], [recipe, ["2.0000,1.0000,1.5000"]])
    try Data(#"{"groups": [{"name": "a", "frames": ["p.dng"]}], "settings": {"white": "custom:2.0137,1.0000,1.4634"}}"#.utf8).write(to: file)
    try again.load(file)
    check(again.arguments(output: file, force: false).contains("custom:2.0137,1.0000,1.4634"), "the word of earlier versions")
    try again.save(to: file)
    check(String(decoding: try Data(contentsOf: file), as: UTF8.self).contains("2.0137,"), "short numbers")
    try again.load(file)
    check(again.arguments(output: file, force: false).contains("custom:2.0137,1.0000,1.4634") && !again.isEdited, "the same white")
    // A brightness measured on a chart is typed or pasted, and saved.
    again.brightness = .custom
    for wrong in ["", "0", "-1", "nan", "1,2"] {
        again.brightnessText = wrong
        check(again.problem != nil, "invalid brightness \(wrong)")
    }
    again.brightnessText = " 0.01377 "
    equal(again.problem, nil)
    check(again.arguments(output: file, force: false).contains("custom:0.01377"), "the brightness is passed on")
    try again.save(to: file)
    again.brightness = .geomean
    try again.load(file)
    check(again.brightness == .custom && again.brightnessText == "0.01377", "the brightness comes back")
    again.brightness = .geomean
    // Only another choice in the menu starts without the text of the last one.
    again.chosenWhite = .custom
    equal(again.whiteText, "2.0137,1.0000,1.4634")
    again.whiteText = "2,1"
    check(again.problem != nil, "two multipliers")
    again.chosenWhite = .frame
    equal(again.whiteText, "")
    again.whiteText = "2"
    check(again.problem != nil, "there is one photo")
    again.whiteText = "1"
    equal(again.problem, nil)
    try again.save(to: file)
    try again.load(file)
    check(again.white == .frame && again.whiteText == "1", "a frame comes back")
    try Data(#"{"groups": [{"name": "a", "frames": ["x.dng"]}], "settings": {"white": {"type": "custom", "multipliers": [2, 1]}}}"#.utf8).write(to: file)
    do { try again.load(file); check(false, "an incomplete white") } catch { equal(again.whiteText, "1") }
    again.addBracket()
    try Data("{}".utf8).write(to: file)
    do { try again.load(file); check(false, "a report is no manifest") } catch { equal(again.brackets.count, 2) }

    // The exposures start over in each bracket shot in a row.
    let six = (0..<6).map { URL(filePath: "/p/\($0).dng") }
    func parts(_ times: [Double?]) -> [Int] { FuseSetup.brackets(in: six, times.map { $0.map { Exposure(time: $0, aperture: 2.2, iso: 100) } }).map(\.count) }
    equal(parts([1, 2, 4, 1, 2, 4]), [3, 3])
    equal(parts([1, 2, 1, 2, 4, 8]), [2, 4])
    equal(parts([1, 2, 3, 4, 5, 6]), [6])
    equal(parts([1, 1, 2, 2, 4, 4]), [6])
    equal(parts([1, 2, 4, 1, nil, 4]), [6])
    equal(parts([1, 3, 9, 2, 6, 12]), [3, 3])  // Other times in each
    equal(parts([8, 4, 2, 9, 5, 3]), [3, 3])
    equal(parts([2, 1, 4, 2, 1, 4]), [3, 3])   // 0 − +
    equal(Exposure(time: 1 / 800, aperture: nil, iso: 100).stops(above: Exposure(time: 1 / 100, aperture: nil, iso: 100)), -3)
    equal(Exposure(time: 1, aperture: 4, iso: 400).stops(above: Exposure(time: 1, aperture: 2, iso: 100)), 0)
    equal(Bracket(name: "a", photos: six).middlePhoto, six[3])
    equal(Bracket(name: "a").middlePhoto, nil)
    var shot = FuseSetup()
    shot.add(six)
    shot.split(shot.brackets[0].id, into: [Array(six[0..<3]), Array(six[3...])])
    equal(shot.brackets.map(\.photos), [Array(six[0..<3]), Array(six[3...])])
    equal(shot.brackets.map(\.name), ["main", "bracket 2"])

    equal(FuseSetup.quoted("/a b/it's"), "'/a b/it'\\''s'")
    equal(FuseSetup.numbers("1,2"), nil)
    equal(FuseSetup.words("—align apply --bad-pixels “my list.txt”"), ["--align", "apply", "--bad-pixels", "my list.txt"])

    equal(Explanation.arguments(repeating: ["-o", "a.exr", "--", "--force", "-o", "f.dng"], row: 3, col: 4, output: out),
          ["-o", "/x/o.exr", "--force", "-q", "--explain", "3,4", "--", "--force", "-o", "f.dng"])
    equal(Explanation.arguments(repeating: ["--aux", "--force", "-o", "a.exr", "--explain", "1,1", "f.dng"], row: 3, col: 4, output: out),
          ["-o", "/x/o.exr", "--force", "-q", "--explain", "3,4", "--aux", "f.dng"])
}

func testMask() throws {
    let mask = Mask(width: 200, height: 100), undo = UndoManager()
    undo.groupsByEvent = false
    var painted = Mask.Region(x0: 0, y0: 0, x1: 0, y1: 0)
    mask.changed = { painted = $0 }
    func edit(_ change: () -> Void) { undo.beginUndoGrouping(); mask.begin(); change(); mask.end("Paint", undo); undo.endUndoGrouping() }
    func brute(_ inside: (Double, Double) -> Bool) -> [UInt8] {
        (0..<100).flatMap { y in (0..<200).map { x in inside(Double(x) + 0.5, Double(y) + 0.5) ? 255 : 0 } }
    }
    edit { mask.shape(.rectangle, [CGPoint(x: 10, y: 20), CGPoint(x: 5, y: 10)], erase: false) }
    equal(mask.selected, 50)
    equal(painted, Mask.Region(x0: 5, y0: 10, x1: 10, y1: 20))
    check(!mask.isSaved, "an edit is unsaved")
    undo.undo()
    equal(mask.selected, 0)
    undo.redo()
    equal(mask.selected, 50)
    edit { mask.fillAll { 255 - $0 } }
    equal(mask.selected, 200 * 100 - 50)
    edit { mask.fillAll { _ in 0 } }

    let a = CGPoint(x: 30.2, y: 20.7), b = CGPoint(x: 150.9, y: 81.3)
    edit { mask.stroke(from: a, to: b, size: 21, erase: false) }
    check(mask.data == brute { x, y in
        let t = min(1, max(0, ((x - a.x) * (b.x - a.x) + (y - a.y) * (b.y - a.y)) / (pow(b.x - a.x, 2) + pow(b.y - a.y, 2))))
        return hypot(x - a.x - t * (b.x - a.x), y - a.y - t * (b.y - a.y)) <= 10.5
    }, "a stroke covers what is within its radius")
    edit { mask.stroke(from: CGPoint(x: -500, y: -500), to: CGPoint(x: 900, y: 900), size: 4000, erase: true) }
    equal(mask.selected, 0)
    edit { mask.shape(.ellipse, [CGPoint(x: 20, y: 10), CGPoint(x: 120, y: 70)], erase: false) }
    check(mask.data == brute { x, y in pow((x - 70) / 50, 2) + pow((y - 40) / 30, 2) <= 1 }, "an ellipse")
    edit { mask.fillAll { _ in 0 } }
    edit { mask.shape(.lasso, [CGPoint(x: 10, y: 10), CGPoint(x: 60.3, y: 10), CGPoint(x: 10, y: 60.3)], erase: false) }
    check(mask.data == brute { x, y in x > 10 && y > 10 && x + y < 70.3 }, "a triangle: \(mask.selected)")

    // A feathered brush fades over the outer part of its radius.
    edit { mask.fillAll { _ in 0 } }
    func at(_ x: Int, _ y: Int = 50) -> Int { Int(mask.data[y * 200 + x]) }
    let left = CGPoint(x: 60.5, y: 50.5), right = CGPoint(x: 120.5, y: 50.5)
    edit { mask.stroke(from: left, to: right, size: 40, feather: 0.5, erase: false) }
    equal([at(50), at(60), at(90), at(90, 60)], [255, 255, 255, 255])
    equal([at(45), at(90, 35), at(90, 65), at(135)], [128, 128, 128, 128])  // Halfway through the fade
    equal([at(40), at(90, 30), at(141)], [0, 0, 0])
    let once = mask.data
    // One stroke does not add up where it crosses itself; the next one does.
    edit { mask.fillAll { _ in 0 } }
    edit { for _ in 0..<3 { mask.stroke(from: left, to: right, size: 40, feather: 0.5, erase: false); mask.stroke(from: right, to: left, size: 40, feather: 0.5, erase: false) } }
    check(mask.data == once, "a stroke over itself")
    edit { mask.stroke(from: left, to: right, size: 40, feather: 0.5, erase: false) }
    equal(at(45), 192)
    undo.undo()
    check(mask.data == once, "undone")
    let soft = folder.appending(path: "soft.png")
    try mask.write(to: soft)
    let reread = try Mask(url: soft)
    check(reread.data == once && reread.selected == mask.selected, "grey is kept in the file")
    edit { mask.stroke(from: left, to: right, size: 40, feather: 0.5, erase: true) }
    equal([at(90), at(45)], [0, 64])
    // The other tools fade over pixels, inside their outline.
    func fade(_ distance: Double, _ width: Double) -> Double { let t = min(1, max(0, distance / width)); return 255 * t * t * (3 - 2 * t) }
    func worst(_ distance: (Double, Double) -> Double, _ width: Double) -> Double {
        mask.data.enumerated().map { abs(Double($1) - fade(distance(Double($0 % 200) + 0.5, Double($0 / 200) + 0.5), width)) }.max()!
    }
    func clear() { edit { mask.fillAll { _ in 0 } } }
    clear()
    edit { mask.shape(.rectangle, [CGPoint(x: 50, y: 20), CGPoint(x: 150, y: 80)], feather: 10, erase: false) }
    check(worst({ x, y in min(x - 50, 150 - x, y - 20, 80 - y) }, 10) <= 1, "a soft rectangle")
    edit { mask.shape(.rectangle, [CGPoint(x: 50, y: 20), CGPoint(x: 150, y: 80)], feather: 10, erase: true) }
    equal([at(100), at(45)], [0, 0])
    check(at(55) > 0, "soft edges leave something: \(at(55))")
    clear()
    edit { mask.shape(.ellipse, [CGPoint(x: 60, y: 10), CGPoint(x: 140, y: 90)], feather: 20, erase: false) }
    check(worst({ x, y in 40 - hypot(x - 100, y - 50) }, 20) < 16, "a soft circle, to the pixels of its edge: \(worst({ x, y in 40 - hypot(x - 100, y - 50) }, 20))")
    clear()
    edit { mask.shape(.lasso, [CGPoint(x: 10, y: 10), CGPoint(x: 90, y: 10), CGPoint(x: 10, y: 90)], feather: 15, erase: false) }
    check(worst({ x, y in min(x - 10, y - 10, (100 - x - y) / 2.0.squareRoot()) }, 15) < 20, "a soft triangle")
    clear()  // Too narrow for the whole fade
    edit { mask.shape(.rectangle, [CGPoint(x: 50, y: 40), CGPoint(x: 150, y: 51)], feather: 80, erase: false) }
    equal([at(100, 45), at(100, 40) < 40 ? 1 : 0, at(100, 39)], [255, 1, 0])
    clear()  // The image's border is no edge
    edit { mask.shape(.rectangle, [CGPoint(x: -30, y: -30), CGPoint(x: 100, y: 130)], feather: 20, erase: false) }
    equal([at(0, 0), at(50, 99), at(79), at(100)], [255, 255, 255, 0])
    check(at(95) > 0 && at(95) < 128, "but the shape's own is")
    edit { mask.shape(.rectangle, [CGPoint(x: -30, y: -30), CGPoint(x: 300, y: 130)], feather: 20, erase: false) }
    equal(Set(mask.data), [255])
    // One value besides 0 is a plain selection, as rawfuse has it.
    edit { mask.fillAll { _ in 0 } }
    edit { mask.shape(.rectangle, [CGPoint(x: 0, y: 0), CGPoint(x: 9, y: 9)], erase: false) }
    edit { mask.fillAll { $0 / 2 } }
    try mask.write(to: soft)
    equal(Set(try Mask(url: soft).data), [0, 255])
    edit { mask.fillAll { _ in 0 } }
    edit { mask.shape(.lasso, [CGPoint(x: 10, y: 10), CGPoint(x: 60.3, y: 10), CGPoint(x: 10, y: 60.3)], erase: false) }

    let file = folder.appending(path: "mask.png")
    let neighbour = folder.appending(path: ".mask.partial.png"), original = Data("another file".utf8)
    try original.write(to: neighbour)
    try mask.write(to: file)
    equal(try Data(contentsOf: neighbour), original)
    let again = try Mask(url: file)
    check(again.data == mask.data && again.width == 200 && again.selected == mask.selected, "a saved mask reads back")
    // Inverting a mask for a second purpose must not change the file of the first.
    var setup = FuseSetup()
    setup.brackets[0].name = "a/b"
    setup.output = folder.appending(path: "o.exr")
    let first = setup.maskURL(for: setup.brackets[0], .valid, of: again)!
    equal(first.lastPathComponent, "o-a-b-valid-mask.png")  // A file that was only loaded is left alone
    try again.write(to: first)
    equal(setup.maskURL(for: setup.brackets[0], .valid, of: again), first)
    setup.brackets[0].masks[.valid] = first
    equal(setup.maskURL(for: setup.brackets[0], .valid, of: again), first)
    equal(setup.maskURL(for: setup.brackets[0], .contribution, of: again)?.lastPathComponent, "o-a-b-contribution-mask.png")
    equal(setup.maskURL(for: setup.brackets[0], .valid, of: mask)?.lastPathComponent, "mask.png")
    equal(setup.maskURL(for: setup.brackets[0], .valid, of: try Mask(url: file))?.lastPathComponent, "o-a-b-valid-mask-2.png")
    // An edited mask keeps its file, to save to it again.
    let edited = try Mask(url: first)
    edited.begin(); edited.fillAll { 255 - $0 }; edited.end("Invert", nil)
    check(!edited.isSaved && edited.saveURL == first, "\(String(describing: edited.saveURL))")
    try edited.write(to: edited.saveURL!)
    equal(try Mask(url: first).selected, edited.selected)
    equal(setup.uses(of: first), 1)
    setup.brackets[0].masks[.contribution] = first
    equal([setup.uses(of: first), setup.uses(of: file), setup.uses(of: nil)], [2, 0, 0])
    edited.url = folder.appending(path: "m.tif")
    equal(edited.saveURL, nil)
    equal(Mask(width: 2, height: 2).saveURL, nil)
    // LZ4 can produce exactly 256 bytes for this row, including the stream header.
    let row = Data(repeating: 0, count: 23) + Data(23...255)
    let ramp = folder.appending(path: "ramp.pgm")
    try (Data("P5\n256 1\n255\n".utf8) + row).write(to: ramp)
    let thin = try Mask(url: ramp)
    undo.beginUndoGrouping()
    thin.begin()
    thin.fillAll { _ in 0 }
    thin.end("Clear", undo)
    undo.endUndoGrouping()
    undo.undo()
    equal(thin.data, Array(row))
    do { _ = try Mask(url: folder.appending(path: "none.png")); check(false, "a missing file must fail") } catch { check(error.localizedDescription.contains("none.png"), "\(error)") }
}

func fuse(_ setup: FuseSetup, _ output: URL) async throws {
    var setup = setup
    setup.output = output
    try setup.manifest?.write(to: setup.manifestURL(for: output))
    let log = Lines(), status = try await Tool().run(Tool.rawfuse, setup.arguments(output: output, force: true)) { log.add($0) }
    check(status == 0, log.all.joined(separator: "\n"))
}

func testOrientation() async throws {
    // A photo of a camera held upright; its sensor is 96 x 64.
    var setup = FuseSetup()
    setup.add([folder.appending(path: "portrait/p1.dng")])
    let output = folder.appending(path: "upright.exr"), sideways = folder.appending(path: "sideways.exr")
    try await fuse(setup, output)
    setup.other = "--orientation sensor"
    try await fuse(setup, sideways)
    let image = try LoadedImage(url: output), stored = try LoadedImage(url: sideways)
    equal([image.width, image.height, stored.width, stored.height], [64, 96, 96, 64])
    let turned = try requireValue(image.report?.orientation)
    equal(turned.exif, 8)
    for (row, col) in [(0, 0), (9, 13), (95, 63), (40, 2)] {
        let at = turned.sensorIndex(row: row, col: col)
        equal(image.rgb(row: row, col: col), stored.rgb(row: at / 96, col: at % 96))
    }
    let explained = try await Explanation.run(image, row: 9, col: 13, scratch: folder)
    check(explained.matchesImage, "the explanation is of the pixel clicked")
    equal([explained.trace.row, explained.trace.col], [9, 13])

    // Older masks have the sensor's rows and columns.
    let old = Mask(width: 96, height: 64), file = folder.appending(path: "old.png")
    old.shape(.rectangle, [CGPoint(x: 80, y: 0), CGPoint(x: 96, y: 10)], erase: false)
    try old.write(to: file)
    let mask = try Mask(url: file, turned: turned)
    equal([mask.width, mask.height, mask.selected], [64, 96, 160])
    check((0..<16).allSatisfy { row in (0..<10).allSatisfy { mask.data[row * 64 + $0] == 255 } }, "the right end of the sensor is the top")
    equal(try Mask(url: file).width, 96)

    // An image of an older version: its report does not mention the orientation.
    let report = sideways.deletingPathExtension().appendingPathExtension("json")
    var json = try JSONSerialization.jsonObject(with: Data(contentsOf: report)) as! [String: Any]
    json["orientation"] = nil
    json["command"] = (json["command"] as! [String]).filter { !["--orientation", "sensor"].contains($0) }
    try JSONSerialization.data(withJSONObject: json).write(to: report)
    let before = try await Explanation.run(LoadedImage(url: sideways), row: 9, col: 80, scratch: folder)
    check(before.matchesImage, "an older image is explained as it was made")
}

func requireValue<T>(_ value: T?) throws -> T {
    guard let value else { throw Failure("a value is missing") }
    return value
}

func testFuseAndExplain() async throws -> LoadedImage {
    let mosaic = PixelReading(row: 0, col: 0, values: ["Y": 0.25, "var": 0.001, "flags": 4, "source": 65535])
    equal(mosaic.rgb, [0.25, 0.25, 0.25])
    equal(mosaic.source, 65535)
    equal(mosaic.flags.map(\.name), ["MOVING"])
    for value in [Double.nan, .infinity, -1, 0.5, 1e12] {
        let other = PixelReading(row: 0, col: 0, values: ["flags": value, "source": value])
        check(other.flags.isEmpty && other.source == nil, "foreign channels need valid integer values")
    }
    var setup = FuseSetup()
    setup.add(photos)
    let output = folder.appending(path: "it's fused.exr")
    try await fuse(setup, output)
    let plain = try LoadedImage(url: output)
    check(try plain.flags != nil && plain.read(row: 9, col: 13).noise == nil, "flags without the noise")
    let without = setup.recipe
    setup.noise = true
    check(setup.recipe != without, "the noise needs another fuse")
    try await fuse(setup, output)
    let image = try LoadedImage(url: output)
    equal(image.space, .aces)
    equal(image.report?.inputs.count, 3)
    equal(image.sources, photos.map { $0.standardizedFileURL.path })
    check(image.report?.whiteBalance?.multipliers.count == 3 && image.report?.matrix?.values?.count == 3, "colour in the report")
    check(image.flags != nil && image.median > 0 && image.bright >= image.median, "levels and flags")
    equal(image.peak, (0..<image.width * image.height).flatMap { i in (0..<3).map { image.pixels[4 * i + $0] } }.max())
    // The exposure slider reaches down to where the brightest pixel is grey.
    equal(LoadedImage.exposures(suggested: 2, peak: 1), -12...12)
    equal(LoadedImage.exposures(suggested: 2, peak: 13_445), -16...12)  // The sun through a filter
    equal(LoadedImage.exposures(suggested: -10, peak: 0), -14...12)
    let pixel = try image.read(row: 9, col: 13), shown = image.rgb(row: 9, col: 13)
    for c in 0..<3 { equal(Float(pixel.rgb[c]), shown[c]) }
    check(pixel.noise?.allSatisfy { $0 > 0 } == true && (pixel.values["frames"] ?? 0) >= 1, "noise and frames: \(pixel.values)")
    let explained = try await Explanation.run(image, row: 9, col: 13, scratch: folder)
    check(explained.matchesImage, "the explanation gives the image's value")
    equal(explained.trace.groups.first?.frames.count, 3)
    equal(explained.trace.neighbours?.count, 9)
    equal(explained.trace.chromaticShift, [0, 0])
    equal(explained.report.chromaticAberration?.text, "None that a lens curve fits")
    let colours = #""colours": {"R": {"applied": true, "edge_sites": 0.79}, "B": {"applied": false, "edge_sites": 0}}"#
    let decoder = JSONDecoder()
    decoder.keyDecodingStrategy = .convertFromSnakeCase
    for (lenses, text) in [("{\(colours)}", "Removed, R +0.79 px at the edge"),
                           ("{\(colours)}, {\(colours)}", "Removed at the edge of lens 1: R +0.79 px; lens 2: R +0.79 px")] {
        let json = #"{"method": "auto", "lenses": ["# + lenses + "]}"
        equal(try decoder.decode(Report.Fringes.self, from: Data(json.utf8)).text, text)
    }
    do { _ = try image.read(row: 9, col: 5000); check(false, "outside must fail") } catch {}

    // Two brackets through a manifest.
    setup.brackets[0].photos = Array(photos.dropFirst())
    setup.addBracket()
    setup.add([photos[0]], to: setup.brackets[1].id)
    let mask = Mask(width: image.width, height: image.height)
    mask.fillAll { _ in 255 }
    try mask.write(to: folder.appending(path: "valid.png"))
    setup.brackets[1].masks[.valid] = folder.appending(path: "valid.png")
    setup.chart = .init(photos: photos.map { $0.standardizedFileURL.path }, width: 96, height: 64, kind: "classic", corners: Array(repeating: CGPoint(x: 1, y: 2), count: 4))
    let grouped = folder.appending(path: "grouped.exr")
    try await fuse(setup, grouped)
    equal(try LoadedImage(url: grouped).report?.groups.map(\.name), ["main", "bracket 2"])
    equal(ChartMemory.mark(in: folder.appending(path: "grouped.project.json"))?.corners.count, 4)

    let log = Lines(), status = try await Tool().run(Tool.rawfuse, ["-o", folder.appending(path: "x.exr").path, "/none.dng"]) { log.add($0) }
    check(status != 0 && log.all.last?.contains("none.dng") == true, "a failure is reported: \(log.all)")
    return image
}

func testStopping() async throws {
    let tool = Tool()
    Task { try? await Task.sleep(for: .milliseconds(200)); tool.stop() }
    let start = Date.now, status = try await tool.run(URL(filePath: "/bin/sleep"), ["20"]) { _ in }
    check(status != 0 && Date.now.timeIntervalSince(start) < 5, "a program can be stopped")
}

/// Fuses of several windows run one after another, and one that is stopped gives up its place.
@MainActor func testTurns() async {
    let turns = Turns(), tools = (0..<4).map { _ in Tool() }
    var running = 0, log: [Int] = []
    let tasks = tools.enumerated().map { index, tool in
        Task { @MainActor in
            let result: Int? = await turns.run(tool) {
                running += 1
                equal(running, 1)
                try? await Task.sleep(for: .milliseconds(30))
                running -= 1
                log.append(index)
                return index
            }
            equal(result, index == 2 ? nil : index)
        }
    }
    try? await Task.sleep(for: .milliseconds(10))
    turns.leave(tools[2])
    for task in tasks { await task.value }
    equal(log, [0, 1, 3])
    let again: Bool? = await turns.run(Tool()) { true }
    equal(again, true)
    let stopped = Tool()
    stopped.stop()
    let status = try? await stopped.run(URL(filePath: "/usr/bin/true"), []) { _ in }
    check(status != nil && status != 0, "a program stopped before it starts does not run")
}

func testChartSettings() {
    var colour = ColourSetup()
    colour.corners = [CGPoint(x: 80, y: 60), CGPoint(x: 500, y: 50), CGPoint(x: 520, y: 340), CGPoint(x: 60, y: 300)]
    colour.kind = .file
    equal(colour.measurementArguments, nil)
    colour.chart = folder.appending(path: "patches.csv")
    colour.light = .named
    colour.lightName = "  "
    equal(colour.measurementArguments, nil)
    colour.lightName = "D55"
    colour.lux = "1000"
    let row = ColourResult.Summary.Row(mean: 1, median: 1, max: 1)
    let result = ColourResult(reference: "test", patches: [], summary: .init(asRendered: row, withGreysMadeNeutral: row, andGlareRemoved: nil),
                              brightness: nil, luminanceConstant: 2, whiteBalance: nil, glare: nil, warning: nil, suggestion: nil)
    colour.result = result
    equal(colour.result?.luminanceConstant, 2)
    colour.lux = "2000"
    check(colour.result == nil, "the old constant no longer applies")
    colour.result = result
    colour.lightName = "D65"
    check(colour.result == nil, "the light changed")
    colour.light = .file
    equal(colour.measurementArguments, nil)
    colour.lightFile = folder.appending(path: "light.csv")
    colour.result = result
    equal(colour.result?.luminanceConstant, 2)
    colour.lightRow = "2"
    check(colour.result == nil, "a different measured spectrum")
    colour.result = result
    check(colour.measurementArguments?.contains { $0.hasPrefix("--box") } == false, "the usual size needs no option")
    colour.boxSize = 55
    check(colour.result == nil && colour.measurementArguments?.contains("--box=55.0") == true, "boxes of another size")
}

/// The boxes drawn while a chart is marked are those that colorchecker.py measures: tests/chart.py has the same numbers.
func testChartGrid() throws {
    let corners = [CGPoint(x: 80, y: 60), CGPoint(x: 500, y: 50), CGPoint(x: 520, y: 340), CGPoint(x: 60, y: 300)]
    let size = ChartGrid.Size(rows: 4, cols: 6), bend = CGPoint(x: -10, y: 24)
    let grid = try requireValue(ChartGrid(corners, size, bend: bend)), outlines = grid.outlines
    for (patch, expected) in [(9, [287.198, 143.370, 323.051, 142.372, 322.851, 178.296, 286.564, 178.781]),
                              (23, [494.789, 321.334, 541.441, 319.173, 546.138, 358.939, 498.808, 360.319])] {
        check(zip(outlines[patch].flatMap { [$0.x, $0.y] }, expected).allSatisfy { abs($0 - $1) < 1e-3 }, "patch \(patch): \(outlines[patch])")
    }
    check(abs(outlines.joined().reduce(0) { $0 + $1.x + $1.y } - 45201.793) < 1e-2, "all patches")
    let larger = try requireValue(ChartGrid(corners, size, bend: bend, boxSize: 65)).outlines[9]
    check(zip(larger.flatMap { [$0.x, $0.y] }, [276.596, 132.462, 334.645, 130.588, 334.548, 189.235, 275.353, 189.753]).allSatisfy { abs($0 - $1) < 1e-3 }, "larger boxes: \(larger)")
    let middle = try requireValue(ChartGrid(corners, size, bend: .zero)).middle
    check(abs(grid.middle.x - middle.x + 10) < 1e-9 && abs(grid.middle.y - middle.y - 24) < 1e-9, "the middle moves by the bend")
    check(ChartGrid(Array(repeating: .zero, count: 4), size, bend: .zero) == nil, "four different corners")
    check(ChartGrid(Array(corners.prefix(3)), size, bend: .zero) == nil, "all four corners")
    let crossed = [CGPoint(x: 0, y: 0), CGPoint(x: 120, y: 0), CGPoint(x: 0, y: 120), CGPoint(x: 120, y: 150)]
    check(ChartGrid(crossed, size, bend: .zero) == nil, "crossed corners cannot place the centre ring")
    check(ChartGrid(corners.reversed(), size, bend: .zero) != nil, "either winding is valid")
    let file = folder.appending(path: "patches.csv")
    try Data("\u{FEFF}patch_name,chart_row,chart_col,400\r\n\"red, dark\",0,0,1\r\nb,0,1,1\r\nc,2,1,1\r\n".utf8).write(to: file)
    equal(ChartGrid.size(of: file), .init(rows: 3, cols: 2))
    try Data("a,b\n1,2\n".utf8).write(to: file)
    equal(ChartGrid.size(of: file), nil)
}

/// A chart stays marked when its photos are fused again, in part or as an image of the same size.
func testChartMemory() throws {
    let corners = [CGPoint(x: 1.5, y: 2), CGPoint(x: 9, y: 2), CGPoint(x: 9, y: 7), CGPoint(x: 1, y: 7)]
    var memory = ChartMemory()
    memory.remember(.init(photos: ["/a", "/b"], width: 96, height: 64, kind: "spydercheckr24", corners: corners))
    memory.remember(.init(photos: ["/c"], width: 96, height: 64, kind: "classic", corners: corners.reversed()))
    memory = try JSONDecoder().decode(ChartMemory.self, from: JSONEncoder().encode(memory))
    equal(memory.mark(in: ["/b", "/x"], 96, 64)?.corners, corners)
    equal(memory.mark(in: ["/b"], 96, 64)?.kind, "spydercheckr24")
    equal(memory.mark(in: ["/b"], 64, 96), nil)  // Turned
    equal(memory.mark(in: ["/x"], 96, 64), nil)
    memory.remember(.init(photos: ["/b", "/x"], width: 96, height: 64, kind: "classic", corners: corners))
    equal(memory.marks.count, 2)
    memory.forget(["/x"], 96, 64)
    // In a project.
    let file = folder.appending(path: "chart.groups.json")
    try Data(#"{"groups": [{"name": "a", "frames": ["p.dng"], "valid_mask": "m.png"}]}"#.utf8).write(to: file)
    equal(ChartMemory.mark(in: file), nil)
    var opened = FuseSetup()
    try opened.load(file)
    let chart = ChartMemory.Mark(photos: [folder.path + "/p.dng"], width: 96, height: 64, kind: "spydercheckr24", corners: corners)
    opened.chart = .init(photos: ["/other.dng"], width: 96, height: 64, kind: "classic", corners: corners)
    check(!opened.isEdited, "the chart of other photos is not kept")
    opened.chart = .init(photos: chart.photos, width: 96, height: 64, kind: "classic", corners: corners.map { CGPoint(x: $0.x + 3956.2646, y: $0.y) })
    check(opened.isEdited, "marking the chart is a change")
    equal(ChartMemory.mark(in: file), nil)  // Not saved by itself
    try opened.save(to: file)
    equal(opened.isEdited, false)
    check(String(decoding: try Data(contentsOf: file), as: UTF8.self).contains("3957.76"), "saved with short numbers")
    opened.chart = chart
    opened.chart?.bend = CGPoint(x: -1.5, y: 12.25)
    opened.chart?.box = 55
    try opened.save(to: file)
    equal(ChartMemory.mark(in: file), opened.chart)
    let old = #"{"marks": [{"photos": ["/a"], "width": 9, "height": 6, "kind": "classic", "corners": [[1, 2]]}]}"#
    equal(try JSONDecoder().decode(ChartMemory.self, from: Data(old.utf8)).marks.first?.bend, nil)  // Saved by an earlier version
    try Data(try String(contentsOf: file, encoding: .utf8).replacing(#""box" : 55"#, with: #""box" : 5500"#).utf8).write(to: file)
    let odd = try requireValue(ChartMemory.mark(in: file))
    check(odd.box == nil && odd.bend == opened.chart?.bend, "an impossible size is not used")
    opened.chart = chart
    try opened.save(to: file)
    equal(ChartMemory.mark(in: file), chart)
    opened = FuseSetup()
    try opened.load(file)
    equal(opened.chart, chart)
    equal(opened.brackets[0].masks[.valid]?.path, folder.path + "/m.png")
    let marked = try JSONSerialization.jsonObject(with: opened.manifest!) as! [String: Any]
    equal((marked["chart"] as! [String: Any])["corners"] as! [[Double]], [[2, 1.5], [2, 9], [7, 9], [7, 1]])  // Row, column
    let recipe = opened.recipe
    opened.chart = nil
    equal(opened.recipe, recipe)  // The result stays the same
    try opened.save(to: file)
    check(!String(decoding: try Data(contentsOf: file), as: UTF8.self).contains("chart"), "removed")

    var setup = FuseSetup()
    setup.add(photos)
    // One bracket gets a file for its chart, but is fused as before.
    setup.chart = .init(photos: [photos[0].standardizedFileURL.path], width: 96, height: 64, kind: "classic", corners: corners)
    func keepsChart() -> Bool { String(decoding: setup.manifest!, as: UTF8.self).contains("chart") }
    check(keepsChart() && !setup.arguments(output: file, force: false).contains("--groups"), "\(setup.arguments(output: file, force: false))")
    setup.brackets[0].photos.removeFirst()
    check(!keepsChart(), "the chart of other photos")
    setup = FuseSetup()
    setup.add(photos)
    let paths = photos.map { $0.standardizedFileURL.path }
    equal(setup.sameView(as: [paths[1]]), [paths[1], paths[0], paths[2]])
    equal(setup.sameView(as: ["/x"]), ["/x"])
    setup.align = .apply  // Each photo of a hand-held bracket shows another view
    equal(setup.sameView(as: [paths[1]]), [paths[1]])
    equal(memory.marks.map(\.photos), [["/c"]])
}

/// A project opens with the image made from it, and knows whether it still fits.
func testProject() async throws {
    var setup = FuseSetup()
    setup.add(photos)
    check(!setup.isEdited, "photos that were only added are no loss")
    setup.demosaic = .mhc
    check(setup.isEdited, "settings are")
    let output = folder.appending(path: "project.exr"), file = setup.manifestURL(for: output)
    equal(file.lastPathComponent, "project.project.json")
    setup.output = output
    try setup.save(to: file)
    check(!setup.isEdited && setup.file == file && setup.outputChosen, "saved")
    var opened = FuseSetup()
    try opened.load(file)
    equal(opened.result, nil)  // Not fused yet
    equal(opened.replacements().confirm, [])  // Its own project is no file to replace
    var other = FuseSetup()
    other.output = output
    equal(other.replacements().confirm, [file])
    check(!other.replacements().force, "only the project exists")
    try await fuse(setup, output)
    equal(other.replacements(approved: output).confirm, [file])
    check(other.replacements(approved: output).force, "the image exists too")
    equal(opened.replacements(approved: output).confirm, [])
    // Made by hand or an earlier version: the image beside it, if its report fits.
    try opened.load(file)
    equal(opened.result?.url.path, output.path)
    check(opened.isResultCurrent && !opened.isEdited, "found beside the project")
    let own = FuseSetup.oldReport(of: output)
    try setup.finish(FusedResult(url: output, digest: setup.digest(for: output), report: FusedResult.report(at: own)))
    let root = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as! [String: Any]
    equal((root["result"] as! [String: Any])["file"] as? String, "project.exr")
    try FileManager.default.removeItem(at: own)  // The project has it all
    try opened.load(file)
    equal(opened, { var same = setup; same.brackets = opened.brackets; return same }())
    check(opened.isResultCurrent, "up to date")
    equal(opened.result?.report, setup.result?.report)
    check(try LoadedImage(url: output).report?.inputs.count == 3, "the report is in the project")
    check(try await Explanation.run(LoadedImage(url: output), row: 9, col: 13, scratch: folder).matchesImage, "and tells how to repeat the fuse")
    let copy = folder.appending(path: "project-copy.exr")
    try FileManager.default.copyItem(at: file, to: folder.appending(path: "project-copy.project.json"))
    check(Report(url: folder.appending(path: "project-copy.project.json"), of: copy) == nil, "a project about another image")
    let mask = Mask(width: 96, height: 64), url = folder.appending(path: "project-mask.png")
    mask.fillAll { _ in 255 }
    try mask.write(to: url)
    opened.brackets[0].masks[.valid] = url
    check(!opened.isResultCurrent && opened.isEdited, "another mask")
    opened.result = FusedResult(url: output, digest: opened.digest(for: output), report: opened.result?.report)
    check(!opened.isResultCurrent, "a mask painted after the fuse")
    try FileManager.default.removeItem(at: url)
    check(!opened.isResultCurrent, "a missing mask")
    opened.brackets[0].masks = [:]
    opened.brackets[0].photos.append(folder.appending(path: "missing.dng"))
    opened.result = FusedResult(url: output, digest: opened.digest(for: output), report: opened.result?.report)
    check(!opened.isResultCurrent, "a missing photo")
    opened.brackets[0].photos.removeLast()
    opened.result = setup.result
    let photo = opened.brackets[0].photos[0], shot = try FileManager.default.attributesOfItem(atPath: photo.path)[.modificationDate]!
    try FileManager.default.setAttributes([.modificationDate: Date.now + 3600], ofItemAtPath: photo.path)
    check(opened.isResultCurrent, "a camera whose clock is ahead")
    try FileManager.default.setAttributes([.modificationDate: shot], ofItemAtPath: photo.path)
    opened.white = .reference
    try opened.save(to: file)
    var again = FuseSetup()
    try again.load(file)
    equal(again.result?.url.path, output.path)
    check(!again.isResultCurrent && !again.isEdited, "saved since, but not fused")
    // rawfuse reads the project as it is.
    let log = Lines(), status = try await Tool().run(Tool.rawfuse, ["--groups", file.path, "-o", folder.appending(path: "again.exr").path]) { log.add($0) }
    check(status == 0, "\(log.all)")
    check(try LoadedImage(url: output).report != nil, "saving keeps the report")
    // Without photos it is another project.
    var next = again
    next.brackets[0].photos = []
    check(next.file == nil && next.result == nil && !next.outputChosen && !next.isEdited, "emptied")
    // Another place for the result.
    try again.finish(FusedResult(url: folder.appending(path: "elsewhere.exr"), digest: "x"))
    equal(again.result?.url.path, output.path)
    // The kind of name that others give such a file says nothing about the result.
    let plain = folder.appending(path: "bracket/groups.json")
    try Data(#"{"groups": [{"name": "a", "frames": ["a1.dng"]}]}"#.utf8).write(to: plain)
    try again.load(plain)
    check(again.projectURL == plain && !again.outputChosen && again.result == nil && again.output != output, "\(String(describing: again.output))")
}

/// A folder with photos, a mask, an image and its project can be moved or renamed.
func testMovedProject() async throws {
    let files = FileManager.default, start = folder.appending(path: "trip"), place = folder.appending(path: "moved trip")
    try files.createDirectory(at: start.appending(path: "raw"), withIntermediateDirectories: true)
    let names = ["raw/a1.dng", "raw/a2.dng", "-a10.dng"]  // One looks like an option
    for (photo, name) in zip(photos, names) { try files.copyItem(at: photo, to: start.appending(path: name)) }
    func written(_ file: URL) throws -> [String: Any] { try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as! [String: Any] }
    func groups(_ file: URL) throws -> [[String: Any]] { try written(file)["groups"] as! [[String: Any]] }
    /// As the app does it.
    func make(_ setup: inout FuseSetup, _ output: URL) async throws {
        (setup.output, setup.outputChosen) = (output, true)
        try setup.save(to: setup.manifestURL(for: output))
        let report = folder.appending(path: "scratch.json"), log = Lines()
        let arguments = try setup.queuedArguments(output: output, force: true, in: folder)
        if setup.brackets.count > 1 {
            var edited = setup
            edited.brackets[1].photos = [folder.appending(path: "later.dng")]
            try edited.save(to: edited.projectURL!)
        }
        let status = try await Tool().run(Tool.rawfuse, ["--report", report.path] + arguments, in: output.deletingLastPathComponent()) { log.add($0) }
        check(status == 0, log.all.joined(separator: "\n"))
        try setup.save(to: setup.manifestURL(for: output))
        try setup.finish(FusedResult(url: output, digest: setup.digest(for: output), report: FusedResult.report(at: report, brackets: FuseSetup.queuedBrackets(in: folder))))
        try files.removeItem(at: report)
    }

    var one = FuseSetup(), two = FuseSetup()
    one.add(names.map { start.appending(path: $0) })
    try await make(&one, start.appending(path: "one.exr"))
    let size = try LoadedImage(url: start.appending(path: "one.exr")), mask = Mask(width: size.width, height: size.height)
    mask.fillAll { _ in 255 }
    two.add([start.appending(path: names[1]), start.appending(path: names[2])])
    two.addBracket()
    two.add([start.appending(path: names[0])], to: two.brackets[1].id)
    two.brackets[1].masks[.valid] = start.appending(path: "mask.png")
    try mask.write(to: start.appending(path: "mask.png"))
    two.chart = .init(photos: [start.appending(path: names[0]).standardizedFileURL.path], width: 96, height: 64, kind: "custom", patches: start.appending(path: "chart.csv").path,
                      corners: Array(repeating: CGPoint(x: 1, y: 2), count: 4))
    try await make(&two, start.appending(path: "two.exr"))
    // A bracket name can look like a path. Making it relative would give both brackets the same name.
    var labelled = two
    labelled.brackets[0].name = start.appending(path: "open").path
    labelled.brackets[1].name = "open"
    let labelledImage = start.appending(path: "labelled.exr")
    try await make(&labelled, labelledImage)
    let replay = try await Explanation.run(LoadedImage(url: labelledImage), row: 9, col: 13, scratch: folder)
    equal(replay.trace.groups.map(\.name), labelled.brackets.map(\.name))

    let saved = start.appending(path: "two.project.json")
    equal(try groups(saved).map { $0["frames"] as! [String] }, [[names[1], names[2]], [names[0]]])
    equal(try groups(saved)[1]["valid_mask"] as? String, "mask.png")
    for name in ["one", "two"] {
        let text = String(decoding: try Data(contentsOf: start.appending(path: "\(name).project.json")), as: UTF8.self)
        check(!text.contains(start.path), "a path to the folder itself: \(text)")
    }
    check(two.arguments(output: two.output!, force: false).allSatisfy { !$0.contains("/") || $0.hasPrefix("/") }, "the command works in any folder")

    try files.moveItem(at: start, to: place)
    for (name, count) in [("one", 1), ("two", 2)] {
        var opened = FuseSetup()
        try opened.load(place.appending(path: "\(name).project.json"))
        equal(opened.brackets.count, count)
        check(opened.brackets.flatMap(\.photos).allSatisfy { $0.path.hasPrefix(place.path + "/") && files.fileExists(atPath: $0.path) }, "\(opened.brackets)")
        equal(opened.result?.url.path, place.appending(path: "\(name).exr").path)
        check(opened.isResultCurrent && !opened.isEdited && opened.canMove, "\(name) is still up to date")
        let image = try LoadedImage(url: opened.result!.url)
        equal(Set(image.sources), Set(opened.brackets.flatMap(\.photos).map { $0.standardizedFileURL.path }))
        check(try await Explanation.run(image, row: 9, col: 13, scratch: folder).matchesImage, "\(name) tells how to repeat the fuse")
        opened.demosaic = .mhc
        check(!opened.isResultCurrent, "other settings")
    }
    var opened = FuseSetup()
    let file = place.appending(path: "two.project.json")
    try opened.load(file)
    equal(opened.brackets[1].masks[.valid]?.path, place.appending(path: "mask.png").path)
    equal(opened.chart?.patches, place.appending(path: "chart.csv").path)
    check(opened.chart?.isIn(try LoadedImage(url: opened.result!.url).sources) == true, "the chart is in the moved photos")
    let log = Lines(), status = try await Tool().run(Tool.rawfuse, ["--groups", file.path, "-o", folder.appending(path: "moved.exr").path]) { log.add($0) }
    check(status == 0, "\(log.all)")

    // An image is explained with the brackets it was made from, also when the project has others by now.
    var changed = opened
    changed.brackets[1].photos = [place.appending(path: names[1])]
    changed.brackets[1].masks = [:]
    changed.brackets[1].name = "other"
    try changed.save(to: file)
    let explained = try await Explanation.run(LoadedImage(url: opened.result!.url), row: 9, col: 13, scratch: folder)
    check(explained.matchesImage, "the same value")
    equal(explained.trace.groups.map(\.name), opened.brackets.map(\.name))
    equal(explained.trace.groups.map(\.frames.count), [2, 1])
    equal(explained.report.inputs.map { URL(filePath: $0.path).lastPathComponent }.sorted(), ["-a10.dng", "a1.dng", "a2.dng"])
    try opened.save(to: file)

    // Another folder for the result, which moves the project: files outside it have absolute paths.
    let other = folder.appending(path: "other")
    try files.createDirectory(at: other, withIntermediateDirectories: true)
    (opened.output, opened.file) = (other.appending(path: "two.exr"), nil)
    try opened.save(to: opened.projectURL!)
    check(opened.isResultCurrent, "the image is where it was")
    equal(try groups(opened.file!)[1]["frames"] as? [String], [place.appending(path: names[0]).path])
    equal(try groups(opened.file!)[1]["valid_mask"] as? String, place.appending(path: "mask.png").path)
    var again = FuseSetup()
    try again.load(opened.file!)
    check(again.isResultCurrent && again.canMove && again.result?.url.path == place.appending(path: "two.exr").path, "the same from the other folder")
    equal(again.recipe, opened.recipe)
    // A project above the photos and the image.
    (again.output, again.file) = (folder.appending(path: "above.exr"), nil)
    try again.save(to: again.projectURL!)
    equal(try groups(again.file!)[1]["frames"] as? [String], ["moved trip/" + names[0]])
    equal((try written(again.file!)["result"] as! [String: Any])["file"] as? String, "moved trip/two.exr")
    try opened.load(again.file!)
    check(opened.isResultCurrent, "and from the folder above")

    // Earlier versions wrote absolute paths, also in the digest.
    let old = place.appending(path: "two.project.json")
    try opened.load(old)
    var root = try written(old), result = root["result"] as! [String: Any], entries = root["groups"] as! [[String: Any]]
    for i in entries.indices { entries[i]["frames"] = opened.brackets[i].photos.map(\.path) }
    entries[1]["valid_mask"] = opened.brackets[1].masks[.valid]!.path
    result["made_from"] = opened.digest()
    result["working_directory"] = place.path
    result["command"] = opened.arguments(output: place.appending(path: "two.exr"), force: false)
    (root["groups"], root["result"]) = (entries, result)
    try JSONSerialization.data(withJSONObject: root).write(to: old)
    let recipe = opened.recipe
    try opened.load(old)
    equal(opened.recipe, recipe)
    check(opened.isResultCurrent && !opened.isEdited && !opened.canMove, "opened as before")
    check(try await Explanation.run(LoadedImage(url: opened.result!.url), row: 9, col: 13, scratch: folder).matchesImage, "its command too")
    try opened.save(to: old)
    check(opened.canMove && opened.isResultCurrent, "saving it is enough")
    try files.moveItem(at: place, to: start)
    try opened.load(start.appending(path: "two.project.json"))
    check(opened.isResultCurrent && opened.brackets.flatMap(\.photos).allSatisfy { files.fileExists(atPath: $0.path) }, "to move it")
    check(try await Explanation.run(LoadedImage(url: opened.result!.url), row: 9, col: 13, scratch: folder).matchesImage, "with the command")

    // The same folder by another name, and one whose name only starts the same.
    let link = folder.appending(path: "link")
    try files.createSymbolicLink(at: link, withDestinationURL: start)
    equal(ProjectPath.relative(link.path + "/raw/a1.dng", to: start), "raw/a1.dng")
    equal(ProjectPath.relative(start.path + "/raw/a1.dng", to: link), "raw/a1.dng")
    equal(ProjectPath.relative(start.path + " 2/a1.dng", to: start), start.path + " 2/a1.dng")
}

/// Projects of earlier versions: another name, and the report in a file of its own.
func testOldProject() async throws {
    var setup = FuseSetup()
    setup.add(Array(photos.dropFirst()))
    setup.addBracket()
    setup.add([photos[0]], to: setup.brackets[1].id)
    let output = folder.appending(path: "old project.exr"), new = setup.manifestURL(for: output), old = folder.appending(path: "old project.groups.json")
    setup.output = output
    try await fuse(setup, output)
    var root = try JSONSerialization.jsonObject(with: Data(contentsOf: new)) as! [String: Any]
    root["result"] = ["file": "old project.exr", "made_from": setup.digest()]
    var settings = root["settings"] as! [String: Any]
    settings["noise"] = nil  // It came with aux
    root["settings"] = settings
    try JSONSerialization.data(withJSONObject: root).write(to: old)
    try FileManager.default.removeItem(at: new)
    check(setup.recipe.starts(with: ["--groups", "/.groups.json", "-o", "/"]), "the digests of earlier versions stay valid")
    var opened = FuseSetup()
    try opened.load(old)
    check(opened.isResultCurrent && !opened.isEdited && opened.file == nil && opened.isKnown, "opened")
    check(opened.aux && !opened.noise, "the noise stays off")
    equal(opened.projectURL?.path, new.path)
    try opened.save(to: new)
    for file in [old, FuseSetup.oldReport(of: output)] { try FileManager.default.removeItem(at: file) }
    try opened.load(new)
    check(opened.isResultCurrent && opened.file == new, "saved under the new name")
    check(try await Explanation.run(LoadedImage(url: output), row: 9, col: 13, scratch: folder).matchesImage, "with all that is needed to repeat the fuse")
}

/// What several windows must not mix up.
func testStacks() throws {
    let loose = [URL(filePath: "/a/1.cr3"), URL(filePath: "/a/2.CR3")], other = [URL(filePath: "/b"), URL(filePath: "/c/x.exr")]
    equal(FuseSetup.stacks(in: [other[0]] + loose + [other[1]]), [loose, [other[0]], [other[1]]])
    equal(FuseSetup.stacks(in: []), [])
    var first = FuseSetup(), second = FuseSetup()
    first.add(photos)
    FuseSetup.reserved.insert(first.output!.path)
    second.add(photos)
    equal(second.output, folder.appending(path: "bracket/a1-10-2.exr"))
    equal(first.recipe, second.recipe)
    FuseSetup.reserved = []
    second.align = .apply
    check(first.recipe != second.recipe, "other settings make another image")
}

/// What reaches the screen must be the file's colours, through the published matrices.
func testRendering(_ image: LoadedImage) throws {
    let renderer = try Renderer()
    try renderer.setImage(image)
    let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: Renderer.format, width: image.width, height: image.height, mipmapped: false)
    descriptor.usage = [.renderTarget, .shaderRead]
    let target = renderer.device.makeTexture(descriptor: descriptor)!
    func drawn(_ state: ViewState) -> [SIMD4<Float>] {
        renderer.draw(state, into: target)
        var half = [Float16](repeating: 0, count: image.width * image.height * 4)
        target.getBytes(&half, bytesPerRow: 8 * image.width, from: MTLRegionMake2D(0, 0, image.width, image.height), mipmapLevel: 0)
        return stride(from: 0, to: half.count, by: 4).map { SIMD4(Float(half[$0]), Float(half[$0 + 1]), Float(half[$0 + 2]), Float(half[$0 + 3])) }
    }
    func near(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Bool { (0..<3).allSatisfy { abs(a[$0] - b[$0]) <= 2e-3 * max(0.01, abs(b[$0])) } }
    var state = ViewState(centre: SIMD2(Float(image.width) / 2, Float(image.height) / 2), exposure: 2)
    let bright = drawn(state)
    var wrong = 0, above = 0
    for row in 0..<image.height { for col in 0..<image.width {
        let expected = LoadedImage.ap0ToRec709 * image.rgb(row: row, col: col) * 4, got = bright[row * image.width + col]
        if !near(SIMD3(got.x, got.y, got.z), expected) { wrong += 1 }
        if got.max() > 1.01 { above += 1 }
    } }
    equal(wrong, 0)
    check(above > 0, "highlights stay above 1 for an HDR screen")
    state.highDynamicRange = false
    check(drawn(state).allSatisfy { $0.max() <= 1 }, "without HDR nothing is above 1")
    // The ACES white must be neutral on screen.
    let white = LoadedImage.ap0ToRec709 * SIMD3(repeating: 1)
    check(near(white, SIMD3(repeating: 1)), "ACES white is \(white)")
    // Half size is the mean of the light.
    state = ViewState(centre: state.centre, zoom: 0.5, channel: 1)
    let small = drawn(state), x0 = image.width / 4, y0 = image.height / 4
    var worst: Float = 0
    for y in 0..<image.height / 2 { for x in 0..<image.width / 2 {
        let mean = [(0, 0), (0, 1), (1, 0), (1, 1)].reduce(Float(0)) { $0 + image.rgb(row: 2 * y + $1.0, col: 2 * x + $1.1).y } / 4
        worst = max(worst, abs(small[(y + y0) * image.width + x + x0].x / mean - 1))
    } }
    check(worst < 3e-3, "half size differs by \(worst)")
    // A mask tints only what it selects.
    let mask = Mask(width: image.width, height: image.height)
    try renderer.setMask(mask)
    mask.changed = { renderer.update(mask, $0) }
    mask.shape(.rectangle, [CGPoint(x: 3, y: 4), CGPoint(x: 20, y: 9)], erase: false)
    let plain = ViewState(centre: SIMD2(Float(image.width) / 2, Float(image.height) / 2))
    var tinted = plain
    tinted.showMask = true
    let drawnPlain = drawn(plain)
    let changed = zip(drawnPlain, drawn(tinted)).enumerated().filter { $0.element.0 != $0.element.1 }.map(\.offset)
    equal(changed, mask.data.indices.filter { mask.data[$0] > 0 })
    // Half selected, half the tint.
    let full = drawn(tinted)
    mask.fillAll { $0 / 2 }
    let half = drawn(tinted)
    check(changed.allSatisfy { half[$0] != full[$0] && half[$0] != drawnPlain[$0] }, "grey has a weaker tint")
}

/// The other photos of a bracket are made ready while one is in view, and show the same image.
@MainActor func testLookingAhead() async throws {
    _ = NSApplication.shared
    let folder = folder.appending(path: "ahead"), files = FileManager.default
    try files.createDirectory(at: folder, withIntermediateDirectories: true)
    let copies = photos.map { folder.appending(path: $0.lastPathComponent) }
    for (from, to) in zip(photos, copies) { try files.copyItem(at: from, to: to) }
    let model = AppModel()
    func until(_ what: String, line: Int = #line, _ done: () -> Bool) async throws {
        for _ in 0..<500 where !done() { try await Task.sleep(for: .milliseconds(20)) }
        check(done(), what, line: line)
    }
    model.fuse.add(copies)
    model.preview(copies[1])
    try await until("the photo shows") { model.image != nil && model.busy == nil }
    if ProcessInfo.processInfo.isLowPowerModeEnabled { model.close(); return }  // Then nothing is made ahead
    try await until("its neighbours are ready") { copies.allSatisfy { model.ready($0) != nil } }
    let ready = model.ready(copies[2])
    model.preview(copies[2])
    try await until("a neighbour shows") { model.busy == nil && model.image?.url == ready }
    let direct = folder.appending(path: "direct.exr")
    let status = try await Tool().run(Tool.rawfuse, ["-o", direct.path, "--aux", copies[2].path]) { _ in }
    equal(status, 0)
    let shown = try requireValue(model.image), expected = try LoadedImage(url: direct), count = 4 * expected.width * expected.height
    check(Array(UnsafeBufferPointer(start: shown.pixels, count: count)) == Array(UnsafeBufferPointer(start: expected.pixels, count: count)), "the same image")
    // A photo that changed on disk is made again.
    try files.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1)], ofItemAtPath: copies[0].path)
    equal(model.ready(copies[0]), nil)
    // Clicking through quickly ends at the last one.
    for photo in [copies[0], copies[1], copies[0]] { model.preview(photo) }
    try await until("the last click counts") { model.busy == nil && model.subtitle.contains("a1.dng") }
    check(model.error == nil, model.error ?? "")
    model.close()
    check(!files.fileExists(atPath: model.scratch.path), "nothing is left")
    // A crash leaves its folder, which the next start deletes. Those in use and of others stay.
    let gone = Process()
    gone.executableURL = URL(filePath: "/usr/bin/true")
    try gone.run()
    gone.waitUntilExit()
    let id = UUID().uuidString, temporary = folder.appending(path: "temporary")
    let names = ["rawfuse-app-\(gone.processIdentifier)-\(id)", "rawfuse-app-\(getpid())-\(id)", "rawfuse-app-\(id)", "rawfuse-app-1-mine"]
    for name in names { try files.createDirectory(at: temporary.appending(path: name), withIntermediateDirectories: true) }
    AppModel.clearLeftovers(in: temporary)
    equal(try Set(files.contentsOfDirectory(atPath: temporary.path)), Set(names.dropFirst()))
}

/// Space moves the image while a mask is painted, also in the middle of a shape.
@MainActor func testMovingWhilePainting(_ image: LoadedImage) async throws {
    _ = NSApplication.shared
    let model = AppModel(), canvas = CanvasView(model: model)
    let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 200, height: 200), styleMask: .titled, backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = canvas
    model.canvas = canvas
    model.open(image.url, then: .masks)
    for _ in 0..<200 where model.image == nil { try await Task.sleep(for: .milliseconds(20)) }
    model.newMask()
    let mask = try requireValue(model.mask)
    canvas.zoom(to: window.backingScaleFactor)  // A point is a pixel
    model.view.centre = SIMD2(48, 32)

    func mouse(_ type: NSEvent.EventType, _ x: Double, _ y: Double) {  // Image pixels from its centre, as first shown
        let event = NSEvent.mouseEvent(with: type, location: CGPoint(x: 100 + x, y: 100 - y), modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        switch type {
        case .leftMouseDown: canvas.mouseDown(with: event)
        case .leftMouseDragged: canvas.mouseDragged(with: event)
        case .leftMouseUp: canvas.mouseUp(with: event)
        default: canvas.mouseMoved(with: event)
        }
    }
    func space(_ type: NSEvent.EventType) {
        NSApp.postEvent(NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: " ", charactersIgnoringModifiers: " ", isARepeat: false, keyCode: 49)!, atStart: false)
        while let event = NSApp.nextEvent(matching: [.keyDown, .keyUp], until: Date.now + 0.05, inMode: .default, dequeue: true) { NSApp.sendEvent(event) }
    }

    // Space first: nothing is painted.
    model.brush.tool = .brush
    model.brushSize = 6
    mouse(.mouseMoved, 0, 0)
    space(.keyDown)
    mouse(.leftMouseDown, 0, 0)
    mouse(.leftMouseDragged, 10, 5)
    mouse(.leftMouseUp, 10, 5)
    space(.keyUp)
    equal(model.view.centre, SIMD2(38, 27))
    equal(mask.selected, 0)

    // In the middle of a rectangle, which goes on where it was.
    model.view.centre = SIMD2(48, 32)
    model.brush.tool = .rectangle
    mouse(.leftMouseDown, -10, -10)
    mouse(.leftMouseDragged, 0, 0)
    space(.keyDown)
    mouse(.leftMouseDragged, -20, 0)
    equal(model.view.centre, SIMD2(68, 32))
    space(.keyUp)
    mouse(.leftMouseDragged, -10, 10)
    mouse(.leftMouseUp, -10, 10)
    equal(mask.selected, 20 * 20)  // From 38, 22 to 58, 42

    // A stroke paints nothing on the way.
    model.editMask("Clear") { $0.fillAll { _ in 0 } }
    model.view.centre = SIMD2(20, 32)
    model.brush.tool = .brush
    mouse(.leftMouseDown, 0, 0)
    let dot = mask.data
    check(dot.contains(255), "a dot at the start")
    space(.keyDown)
    for x in stride(from: -5.0, through: -60, by: -5) { mouse(.leftMouseDragged, x, 0) }
    space(.keyUp)
    check(mask.data == dot, "nothing on the way")
    equal(model.view.centre, SIMD2(80, 32))
    mouse(.leftMouseDragged, -60, 10)
    mouse(.leftMouseUp, -60, 10)
    check(mask.data[37 * mask.width + 20] == 255 && mask.data[37 * mask.width + 50] == 0, "the stroke goes on")

    // The wheel changes the brush with ⌘ and ⇧, and only the brush.
    func scroll(_ flags: CGEventFlags, _ x: Int32, _ y: Int32) throws {
        let event = try requireValue(CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 2, wheel1: y, wheel2: x, wheel3: 0))
        event.flags = flags
        canvas.scrollWheel(with: try requireValue(NSEvent(cgEvent: event)))
    }
    let view = model.view
    model.brushSize = 100
    try scroll(.maskCommand, 0, 1)
    check(model.brushSize > 100 && model.brushFeather == 0, "⌘ grows the brush: \(model.brushSize)")
    try scroll(.maskCommand, 0, -1)
    check(abs(model.brushSize - 100) < 1e-6, "and back: \(model.brushSize)")
    for _ in 0..<200 { try scroll(.maskCommand, 0, 5) }
    equal(model.brushSize, 1000)
    for _ in 0..<200 { try scroll(.maskCommand, 0, -5) }
    equal(model.brushSize, 1)
    try scroll(.maskShift, 1, 0)  // As the system turns it
    check(model.brushFeather > 0 && model.brushSize == 1, "⇧ grows the feather")
    let feather = model.brushFeather
    try scroll(.maskShift, 0, 1)
    check(model.brushFeather > feather, "also if it does not")
    for _ in 0..<200 { try scroll(.maskShift, 5, 0) }
    equal(model.brushFeather, 1)
    for _ in 0..<200 { try scroll(.maskShift, -5, 0) }
    equal(model.brushFeather, 0)
    mouse(.leftMouseDown, 0, 0)
    try scroll(.maskShift, 5, 0)
    equal(model.brushFeather, 0)  // Not within a stroke
    mouse(.leftMouseUp, 0, 0)
    equal(model.view, view)
    model.brush.tool = .lasso
    try scroll(.maskCommand, 0, 1)
    check(model.view.zoom > view.zoom && model.brushSize == 1, "without the brush the wheel zooms")
    try scroll(.maskShift, 3, 0)
    check(model.shapeFeather > 0 && model.brushFeather == 0, "⇧ grows a shape's own feather")
    for _ in 0..<200 { try scroll(.maskShift, 5, 0) }
    equal(model.shapeFeather, 500)
    for _ in 0..<200 { try scroll(.maskShift, -5, 0) }
    equal(model.shapeFeather, 0)
    model.shapeFeather = 4
    model.brush.tool = .rectangle
    model.view = view
    model.editMask("Clear") { $0.fillAll { _ in 0 } }
    mouse(.leftMouseDown, -10, -10)
    mouse(.leftMouseDragged, 10, 10)
    mouse(.leftMouseUp, 10, 10)
    check(mask.data.contains(255) && mask.data.contains { $0 > 0 && $0 < 255 }, "a soft rectangle by hand")
    model.brush.tool = .brush

    // The middle button moves the image in every panel, and does nothing else.
    func middle(_ type: CGEventType, _ x: Double, _ y: Double) throws {
        let event = try requireValue(CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: CGPoint(x: 100 + x, y: 100 + y), mouseButton: .center))
        let sent = try requireValue(NSEvent(cgEvent: event))
        switch type {
        case .otherMouseDown: canvas.otherMouseDown(with: sent)
        case .otherMouseDragged: canvas.otherMouseDragged(with: sent)
        default: canvas.otherMouseUp(with: sent)
        }
    }
    let painted = mask.data, picked = model.pixel?.row, corners = model.colour.corners
    for panel in Panel.allCases {
        model.panel = panel
        model.view.centre = SIMD2(48, 32)
        try middle(.otherMouseDown, 0, 0)
        try middle(.otherMouseDragged, 6, 2)
        try middle(.otherMouseDragged, 10, 5)
        try middle(.otherMouseUp, 10, 5)
        equal(model.view.centre, SIMD2(38, 27))
        try middle(.otherMouseDragged, 20, 20)  // Released
        equal(model.view.centre, SIMD2(38, 27))
    }
    check(mask.data == painted && model.pixel?.row == picked && model.colour.corners == corners, "only the view changes")
    model.view.centre = SIMD2(80, 32)

    // The ring in the middle of a chart bends the grid; beside it the image moves.
    let saved = model.colour
    model.panel = .colour
    model.colour.kind = .classic
    (model.colour.corners, model.colour.bend) = ([CGPoint(x: 60, y: 12), CGPoint(x: 100, y: 12), CGPoint(x: 100, y: 52), CGPoint(x: 60, y: 52)], .zero)
    let still = model.view, step = canvas.toImage(CGPoint(x: 9, y: -6)), zero = canvas.toImage(.zero)
    let start = canvas.toView(CGPoint(x: 80, y: 32)), x = start.x - canvas.bounds.midX, y = start.y - canvas.bounds.midY
    mouse(.leftMouseDown, x + 2, y)
    mouse(.leftMouseUp, x + 2, y)
    equal(model.colour.bend, .zero)  // A click
    mouse(.leftMouseDown, x + 2, y)
    mouse(.leftMouseDragged, x + 4, y - 1)
    mouse(.leftMouseDragged, x + 11, y - 6)
    mouse(.leftMouseUp, x + 11, y - 6)
    let bend = model.colour.bend
    check(abs(bend.x - (step.x - zero.x)) < 1e-6 && abs(bend.y - (step.y - zero.y)) < 1e-6 && bend.x > 0, "the ring follows the pointer: \(bend)")
    equal(model.view, still)

    // A corner moves by itself, inside the image, and is remembered once it is let go.
    model.rememberChart()
    let marked = model.colour.corners, first = canvas.toView(marked[0]), cx = first.x - canvas.bounds.midX, cy = first.y - canvas.bounds.midY
    func remembered() -> [CGPoint]? { ChartMemory.saved.mark(in: image.sources, image.width, image.height)?.corners }
    equal(remembered(), marked)
    mouse(.leftMouseDown, cx - 2, cy)
    mouse(.leftMouseUp, cx - 2, cy)
    equal(model.colour.corners, marked)  // A click
    mouse(.leftMouseDown, cx - 2, cy)
    mouse(.leftMouseDragged, cx + 7, cy - 6)
    model.rememberChart()
    equal(remembered(), marked)
    mouse(.leftMouseUp, cx + 7, cy - 6)
    let moved = model.colour.corners[0]
    check(abs(moved.x - marked[0].x - (step.x - zero.x)) < 1e-6 && abs(moved.y - marked[0].y - (step.y - zero.y)) < 1e-6 && moved.x > marked[0].x, "the corner follows the pointer: \(moved)")
    equal(Array(model.colour.corners.dropFirst()), Array(marked.dropFirst()))
    equal(remembered(), model.colour.corners)
    check(model.colour.bend == bend && model.view == still, "only the corner")
    mouse(.leftMouseDown, cx + 7, cy - 6)
    mouse(.leftMouseDragged, cx + 7, cy - 9000)
    mouse(.leftMouseUp, cx + 7, cy - 9000)
    equal(model.colour.corners[0].y, 0)
    model.colour.corners.removeLast()  // Undo Last
    model.rememberChart()
    equal(remembered(), nil)
    // While marking, a click beside a corner still marks the next one, and a drag moves the first.
    (model.colour.corners, model.colour.bend) = ([marked[0]], .zero)
    mouse(.leftMouseDown, cx + 5, cy)
    mouse(.leftMouseUp, cx + 5, cy)
    equal(model.colour.corners.count, 2)
    model.colour.corners.removeLast()
    mouse(.leftMouseDown, cx, cy)
    mouse(.leftMouseDragged, cx + 9, cy - 6)
    mouse(.leftMouseUp, cx + 9, cy - 6)
    check(model.colour.corners.count == 1 && model.colour.corners[0].x > marked[0].x, "one corner, moved")

    model.colour.startOver()
    check(model.colour.grid == nil && model.colour.bend == .zero, "nothing is left")
    model.rememberChart()
    equal(remembered(), nil)
    model.colour = saved
    model.view.centre = SIMD2(80, 32)

    // Elsewhere the key does nothing.
    model.panel = .inspect
    space(.keyDown)
    model.panel = .masks
    mouse(.leftMouseDown, 0, 0)
    mouse(.leftMouseDragged, 5, 0)
    mouse(.leftMouseUp, 5, 0)
    equal(model.view.centre, SIMD2(80, 32))
}

do {
    try testCommand()
    try testMask()
    try testStacks()
    testChartSettings()
    try testChartGrid()
    try testChartMemory()
    try await testProject()
    try await testMovedProject()
    try await testOldProject()
    try await testStopping()
    await testTurns()
    try await testOrientation()
    let image = try await testFuseAndExplain()
    try testRendering(image)
    try await testLookingAhead()
    try await testMovingWhilePainting(image)
} catch { failures += 1; print("error: \(error.localizedDescription)") }
print(failures == 0 ? "all passed" : "\(failures) failed")
exit(failures == 0 ? 0 : 1)
