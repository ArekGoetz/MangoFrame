import AppKit

/// A picture from the clipboard, above all a screenshot (⌃⇧⌘4), on the chalkboard: there it is one thing like a group of
/// lines, to be moved, made larger or smaller, copied and taken away. One can write over it.
extension App {
    /// The picture in the clipboard and its size in points, or nil.
    static func picture(in board:NSPasteboard) -> (image:CGImage,size:CGSize)? {
        var made: NSImage?
        if let u = (board.readObjects(forClasses:[NSURL.self],options:[.urlReadingFileURLsOnly:true,.urlReadingContentsConformToTypes:["public.image"]]) as? [URL])?.first { made = NSImage(contentsOf:u) }
        guard let i = made ?? NSImage(pasteboard:board), i.size.width >= 1, i.size.height >= 1 else { return nil }
        let sharp = i.representations.compactMap { $0 as? NSBitmapImageRep }.max { $0.pixelsWide < $1.pixelsWide }
        if let c = sharp?.cgImage { return (c,i.size) }
        // A drawing without pixels of its own.
        var r = CGRect(x:0,y:0,width:i.size.width*3,height:i.size.height*3)
        return i.cgImage(forProposedRect:&r,context:nil,hints:nil).map { ($0,i.size) }
    }
    @objc func pasteAction(_ sender:Any?) { pastePicture() }
    /// On the board in sight, under the mouse if it is there, otherwise in the middle.
    @discardableResult func pastePicture(from source:NSPasteboard = .general) -> Int? {
        guard board.on, board.glide == nil, !wall.moving, !wall.overview, let v = boardPlace(wall.current) else { return nil }
        guard let (image,size) = Self.picture(in:source) else { error = "There is no picture in the clipboard. ⌃⇧⌘4 takes one of a part of the screen."; dashboard.refresh(); return nil }
        // Clear of the ledge with the chalk.
        let free = CGRect(x:v.box.minX+v.box.width*0.02,y:v.box.minY+v.box.height*0.03,width:v.box.width*0.96,height:v.box.height*0.89), k = min(1,0.6*v.box.width/size.width,0.7*v.box.height/size.height), w = size.width*k, h = size.height*k
        var c = CGPoint(x:v.box.midX,y:v.box.midY)
        if !synthetic, let s = self.source {
            let m = NSEvent.mouseLocation, p = sourcePoint(m,screen:position(s.frame))
            if slab(at:m) == .board, v.box.contains(p) { c = p }
        }
        let r = CGRect(x:min(max(free.minX,c.x-w/2),free.maxX-w),y:min(max(free.minY,c.y-h/2),free.maxY-h),width:w,height:h)
        // The lasso takes it at once: it can be dragged anywhere inside, and its handles are there.
        if !laser.lasso { setLasso(true) }
        penForBoard = true
        let o = laser.paste(image,in:r,on:v)
        laser.rope(o)
        syncBoardNumbers(); syncLaserButton(); pace(); dirty = true
        return o
    }
}
