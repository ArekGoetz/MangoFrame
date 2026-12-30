import AppKit

/// The panel with everything that can be tuned.
extension App {
    func checkFeel(_ expect:(Bool,String)->Void) {
        let keys = Feel.knobs.map(\.key)+Feel.allTints.map(\.key), sane = Feel.knobs.filter { !$0.range.contains($0.usual) || abs($0.round($0.usual)-$0.usual) > 1e-6 }.map(\.name)
        expect(Set(keys).count == keys.count && Feel.knobs.count > 50 && Feel.allTints.count == 19 && sane.isEmpty && !Feel.changed,"everything that can be tuned has a name of its own, and its usual value lies on its scale \(Feel.knobs.count) \(sane)")
        showFeel(nil)
        guard let v = feelPanel?.contentView as? FeelView else { expect(false,"the Advanced panel"); return }
        let boxes = v.sheet.subviews.map(\.frame), whole = v.sheet.bounds
        let apart = boxes.indices.allSatisfy { a in boxes.indices.allSatisfy { a == $0 || !boxes[a].insetBy(dx:0.5,dy:0.5).intersects(boxes[$0].insetBy(dx:0.5,dy:0.5)) } }
        expect(v.rows.count == Feel.knobs.count && apart && boxes.allSatisfy { whole.contains($0) } && whole.height < 1100,"all of it in two columns, nothing over anything \(whole.size) \(boxes.filter { !whole.contains($0) })")
        // A slider changes the thing itself at once, only that is kept, and the small arrow brings the usual back.
        if let r = v.rows.first(where:{ $0.knob.key == "stay" }) {
            r.slider.doubleValue = 6.2; r.move(r.slider); let now = Ink.stay, kept = Feel.kept.numbers, shown = r.value.stringValue, arrow = r.back.isHidden
            Feel.reset(); let usual = Ink.stay; Feel.load(kept,nil); let loaded = Ink.stay; r.home(nil)
            Feel.load(["stay":900.0,"chalk":"wide","glide":-3.0],["menu":[2.0,0,0],"accent":[0.1]]); let clamped = Ink.stay == 15 && Ink.broad.chalk == 1 && Self.cameraGlideTime == 0.2 && Feel.kept.colors.isEmpty
            Feel.reset()
            expect(now == 6 && kept == ["stay":6] && shown == "6.0 s" && !arrow && usual == 3 && loaded == 6 && r.back.isHidden && clamped && !Feel.changed,"a slider works at once, comes back after a new start, and a wrong value does no harm \(now) \(kept) \(shown) \(usual) \(loaded) \(clamped)")
        } else { expect(false,"a slider for the yellow laser") }
        // A colour, and the menus' background wherever it is painted.
        let first = Ink.pairs(.pen(.chalk))[0].bright, bar = guide.recordRow?.layer
        v.colors.fields[0].performClick(nil); v.colors.sliders[0].doubleValue = 0.33; v.colors.sliders[1].doubleValue = 1; v.colors.move(v.colors.sliders[1])
        let green = Ink.pairs(.pen(.chalk))[0], other = Ink.pairs(.pen(.chalk))[1]
        if let r = v.rows.first(where:{ $0.knob.key == "bar" }) { r.put(0.5) }
        let shade = bar?.backgroundColor, thin = shade?.alpha ?? 0, column = penColumn.box.layer?.backgroundColor == shade
        picture("advanced",v)
        feelReset(nil)
        expect(green.bright[1] > green.bright[0]+0.3 && green.dark == Ink.usualPairs(.pen(.chalk))[0].dark && other.bright == Ink.usualPairs(.pen(.chalk))[1].bright && Ink.pairs(.pen(.chalk))[0].bright == first && abs(thin-0.5) < 0.01 && column && bar?.backgroundColor == Self.barShade.cgColor && abs(Self.barShade.alphaComponent-0.82) < 0.001 && !Feel.changed,"a colour changes one ink on one background, the menus' background everywhere, and one button brings all of it back \(green.bright) \(thin) \(column)")
        showFeel(nil); expect(feelPanel == nil,"and the same command closes it")
    }
    private func picture(_ name:String,_ v:NSView) {
        v.layoutSubtreeIfNeeded(); v.window?.displayIfNeeded()
        guard let rep = v.bitmapImageRepForCachingDisplay(in:v.bounds) else { return }
        v.cacheDisplay(in:v.bounds,to:rep)
        if let png = rep.representation(using:.png,properties:[:]) { print("PICTURE \(name) "+png.base64EncodedString()) }
    }
}
