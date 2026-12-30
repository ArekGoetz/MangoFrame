import AppKit
import AVFoundation

// The two recording buttons, end to end, on the synthetic picture: countdown, record, pause, resume,
// stop, then the saved movie's place, name and length. Writes only to a temporary folder.
extension App {
    @MainActor func checkRecordingFlow(_ expect:(Bool,String)->Void) async {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent("MangoFrame-record-check-"+UUID().uuidString,isDirectory:true)
        recordFolder = folder
        defer { recordFolder = nil; try? fm.removeItem(at:folder); syncFrameRecorder() }
        // The frame check runs without the app's timer, so this drives what a tick would: countdown, picture, movie, bar.
        func wait(_ seconds:Double) async {
            let end = CACurrentMediaTime()+seconds
            while CACurrentMediaTime() < end {
                let now = CACurrentMediaTime()
                stepCountdown(now)
                draw(now)
                if recorder.recording { _ = try? recorder.append(gpu,framing,now) }
                refreshRecordingHUD(now)
                try? await Task.sleep(nanoseconds:1_000_000_000/60)
            }
        }
        var shown: String { countdownText?.string as? String ?? "" }
        if framing.blank { framing.setBlank(false) }
        draw(CACurrentMediaTime())
        syncFrameRecorder()
        expect(frameRecord.isEnabled && !stopColumn.open && frameRecord.toolTip == "Record video","before recording: only ●")

        frameRecord.performClick(nil)
        expect(countingDown && !recorder.recording && shown == "5" && countdownPanel?.isVisible == true && !stopColumn.open,"● starts 5, 4, 3, 2, 1 across the frame")
        expect(countdownNote?.isHidden == false && countdownWarning.contains("Camera is off") && countdownWarning.contains("Microphone is off"),"the countdown says that the camera and the microphone are off")
        if let crop = guide.screenCrop, let p = countdownPanel { expect(p.frame == crop && p.ignoresMouseEvents,"the countdown covers the frame and lets the mouse through") }
        frameRecord.performClick(nil)
        expect(!countingDown && !recorder.recording && countdownPanel?.isVisible != true,"pressing again cancels the countdown")

        frameRecord.performClick(nil)
        await wait(1.3)
        expect(shown == "4" && countingDown,"then 4")
        await wait(4.0)
        expect(recorder.recording && !recorder.paused && shown == "REC" && guide.border == .recording && guide.recordActive,"after 1 the recording starts, REC shows and the frame pulses")
        expect(frameRecord.toolTip == "Pause ⌥P" && !stopColumn.open && frameRecord.image === FrameButton.rec(.recording) && !frameResolution.isEnabled,"the inner circle is red, its tip names the key, there is no stop button yet, resolution locked")
        autoStop.set(120); let most = autoStop.minutes; autoStop.set(0); let least = autoStop.minutes; autoStop.set(AutoStop.usual)
        expect(most == 99 && least == 1 && autoStop.minutes == 70,"the longest video: 70 minutes, never more than 99")
        expect(guide.restLayer.opacity == 1 && !guide.restLayer.isHidden && frameResolution.attributedTitle.attribute(.foregroundColor,at:1,effectiveRange:nil) as? NSColor == NSColor(srgbRed:1,green:0.25,blue:0.2,alpha:1),"the rest of the bar flashes green and the recorded resolution shows red")
        await wait(1.5)
        expect(countdownPanel?.isVisible != true,"REC goes away")
        let hud = frameStop.toolTip ?? "", share = autoStop.share
        expect(hud.contains(" s recorded") && hud.hasSuffix(" GB") && share > 0 && guide.progress == share && !guide.progressLayer.isHidden,"the red line grows, and the stop button's tip has the time and the size: "+hud.replacingOccurrences(of:"\n",with:" · "))
        frameRecord.performClick(nil)
        expect(recorder.paused && guide.border == .paused && frameRecord.toolTip == "Resume ⌥P" && frameRecord.image === FrameButton.rec(.paused),"a click pauses, and the button shows two bars")
        await wait(1.0)
        let bar = guide.recordPanel?.frame ?? .zero, out = stopColumn.targetFrame
        expect(stopColumn.open && out.minY == bar.maxY && abs(out.midX-(stopColumn.place?.midX ?? -99)) <= 1 && frameStop.window === stopColumn.panel && frameStop.isEnabled && overControls(CGPoint(x:out.midX,y:out.midY)),"paused, Stop comes out above the record button \(out) \(bar)")
        refreshRecordingHUD(CACurrentMediaTime()+1)
        let held = autoStop.progress ?? -1
        refreshRecordingHUD(CACurrentMediaTime()+9)
        expect((frameStop.toolTip ?? "").hasPrefix("Stop and save\n") && frameStop.toolTip?.contains(" s recorded") == true && autoStop.progress == held,"its tip says how much has been recorded, and the line stands still")
        frameRecord.performClick(nil)
        expect(recorder.recording && !recorder.paused && guide.border == .recording && !stopColumn.open,"the same button resumes, and Stop is gone")
        // Sound that arrives late still finds its place around a pause.
        await wait(0.3)
        let t0 = CACurrentMediaTime()
        pauseKey(); let stopped = recorder.paused && guide.border == .paused && stopColumn.open
        let before = recorder.movieTime(t0-0.1), during = recorder.movieTime(CACurrentMediaTime()+1)
        await wait(0.3); let there = recorder.elapsed(at:CACurrentMediaTime())
        pauseKey(); let goes = recorder.recording && !recorder.paused && guide.border == .recording && !stopColumn.open
        let t1 = CACurrentMediaTime(), inside = recorder.movieTime(t1-0.15), after = recorder.movieTime(t1+0.5) ?? -9, late = recorder.movieTime(t0-0.1)
        expect(stopped && goes && !keys.pauseOn && !keys.navOn,"Option and P pauses, and goes on \(stopped) \(goes)")
        let same = before != nil && before == late, dropped = during == nil && inside == nil, onward = abs(after-there-0.5) < 0.1
        expect(same && dropped && onward,"sound from before, during and after a pause: \(before ?? -1) \(late ?? -1) \(during ?? -1) \(inside ?? -1) \(after) \(there)")
        await wait(1.0)
        recorder.cameraMoved("small, left",at:CACurrentMediaTime())
        frameRecord.performClick(nil)
        frameStop.performClick(nil)
        for _ in 0..<100 where recorder.recording || recorder.finishing { await wait(0.1) }
        expect(!recorder.recording && !recorder.finishing && guide.border == .normal && !stopColumn.open && frameRecord.toolTip == "Record video" && frameRecord.image === FrameButton.rec(.ready),"Stop saves; the button is white again")

        let place = folder.appendingPathComponent(ClipWriter.folderName,isDirectory:true)
        var thursday = DateComponents(); thursday.year = 2026; thursday.month = 12; thursday.day = 24; thursday.hour = 14; thursday.minute = 5; thursday.second = 33
        expect(Calendar(identifier:.gregorian).date(from:thursday).map(ClipWriter.stem(for:)) == "12_24_14_05" && Calendar(identifier:.gregorian).date(from:thursday).map(ClipWriter.weekday) == "R","names: month, day, time to the minute, underscores only; R is Thursday")
        expect(guide.progressLayer.isHidden && frameStop.toolTip == "Stop and save","the red line goes with the recording")
        let movies = ((try? fm.contentsOfDirectory(atPath:place.path)) ?? []).filter { $0.hasSuffix(".mp4") && !$0.hasPrefix(".") }
        let pattern = try! NSRegularExpression(pattern:"^[0-9]{2}_[0-9]{2}_[0-9]{2}_[0-9]{2}_[0-9]{2}[MTWRFSU]\\.mp4$")
        let named = movies.count == 1 && pattern.firstMatch(in:movies[0],range:NSRange(movies[0].startIndex...,in:movies[0])) != nil
        expect(named,"saved as videos / MM_dd_HH_mm_NNW.mp4, W the weekday letter: "+movies.joined(separator:", "))
        expect(!frameFolder.isHidden && lastRecording?.lastPathComponent == movies.first && (frameFolder.toolTip ?? "").contains(place.path),"after stopping, a folder button beside record shows where the movie is")
        if let name = movies.first {
            let scenes = SceneLog.place(for:place.appendingPathComponent(name))
            let read = (try? Data(contentsOf:scenes)).flatMap { try? JSONDecoder().decode(SceneLog.File.self,from:$0) }
            expect(read?.video == name && (2...3).contains(read?.recordingPauses.count ?? 0) && (1...3).contains(read?.cuts.count ?? 0) && (read?.length ?? 0) > 2,"a scene file beside the movie notes where the recording was paused")
            expect(read?.cameraMoves?.map(\.to) == ["small, left"],"and where the camera picture was moved")
            expect(VideoPlayer.videos(in:place).map(\.lastPathComponent) == [name],"the last video is found")
            videoPlayer.open(VideoPlayer.videos(in:place),over:guide.screenCrop ?? .zero,isolated:isolated,play:false)
            expect(videoPlayer.shown && videoPlayer.panel?.frame == guide.screenCrop && videoPlayer.buttons.count == 7 && !videoPlayer.buttons[0].isEnabled,"and opens inside the frame with its own controls")
            expect(videoPlayer.stops.count == 1 && videoPlayer.seekBar.ticks.count == 1 && videoPlayer.buttons[3].toolTip == "Next scene","its places are marked on the bar, and the skip buttons go to them")
            // Cutting: the desk opens, proposals and marks lead to a new file, and the recording stays as it is.
            videoPlayer.edit(true); let desk = videoPlayer.editing && videoPlayer.keys.count == 11
            let film = place.appendingPathComponent(name), copy = place.appendingPathComponent(EditPlan.name(for:name,length:2,taken:[name])), size = Compressor.bytes(film)
            var plan = EditPlan(length:read?.length ?? 2.5); plan.cut(EditPlan.Span(start:0.7,end:1.5)); var wrong = ""
            do { try await videoPlayer.export.write(film,plan.kept,to:copy) { _ in } } catch { wrong = error.localizedDescription }
            let long = (try? await AVURLAsset(url:film).load(.duration))?.seconds ?? 0, short = (try? await AVURLAsset(url:copy).load(.duration))?.seconds ?? 0
            let heard = (try? await AVURLAsset(url:copy).loadTracks(withMediaType:.audio).count) ?? -1, had = (try? await AVURLAsset(url:film).loadTracks(withMediaType:.audio).count) ?? -2
            expect(desk && wrong.isEmpty && abs(long-short-0.8) < 0.12 && size == Compressor.bytes(film) && copy.lastPathComponent.hasSuffix("_edited_0m02s.mp4") && (heard == had || had == 0),"a piece is cut out into a new video, the recording stays \(long) \(short) \(heard) \(had) \(wrong)")
            let ears = await SceneLog.listen(to:film); expect(ears != nil && abs((ears?.length ?? 0)-long) < 0.1,"without a scene file the sound itself is listened to")
            var shown2 = EditPlan(length:2.6,proposals:[.init(span:.init(start:0.3,end:0.8),why:"Silence, nothing moves"),.init(span:.init(start:1.4,end:1.7),why:"Quick changes on the screen",choice:.cut)]); shown2.cut(.init(start:2.1,end:2.3))
            videoPlayer.adopt(shown2); videoPlayer.pick(0); try? await Task.sleep(nanoseconds:400_000_000)
            // A cut says how much it takes out, and stays the one that can be brought back until the next.
            let cutKey = videoPlayer.keys[4], backKey = videoPlayer.keys[7], was = videoPlayer.plan?.saved ?? 0
            cutKey.performClick(nil); try? await Task.sleep(nanoseconds:300_000_000)
            let told = videoPlayer.said ?? "", now = videoPlayer.plan?.saved ?? 0, offered = backKey.isEnabled && backKey.ring && backKey.title == "Bring back 0.5 s"
            picturesOf("desk",videoPlayer.deskView); picturesOf("cutnote",videoPlayer.noteView)
            backKey.performClick(nil); try? await Task.sleep(nanoseconds:300_000_000); let undone = videoPlayer.plan?.saved ?? 0
            expect(abs(now-was-0.5) < 0.01 && told.hasPrefix("− 0.5 s") && offered && abs(undone-was) < 0.01 && videoPlayer.picked == 0,"a cut tells its length and can be brought back \(was) \(now) \(undone) \(told) \(backKey.title)")
            // All long silences at once, and all of them back.
            videoPlayer.adopt(EditPlan(length:60),calm:[.init(start:6,end:20),.init(start:30,end:41)]); try? await Task.sleep(nanoseconds:200_000_000)
            let autoKey = videoPlayer.keys[10], says = autoKey.title, can = autoKey.isEnabled; picturesOf("auto",videoPlayer.deskView)
            autoKey.performClick(nil); try? await Task.sleep(nanoseconds:200_000_000); let went = videoPlayer.plan?.saved ?? 0, back3 = backKey.title, off2 = !autoKey.isEnabled
            backKey.performClick(nil); try? await Task.sleep(nanoseconds:200_000_000)
            expect(can && says == "Auto cut 25 s" && abs(went-25) < 0.01 && back3 == "Bring back 25.0 s" && off2 && videoPlayer.plan?.saved == 0,"Auto cut shortens all long silences at once \(says) \(went) \(back3)")
            var idle = SceneLog.File(video:"a.mp4",length:120,sound:true,audioPauses:[.init(start:5,end:30),.init(start:40,end:49),.init(start:60,end:90)],transitions:[],recordingPauses:[],cuts:[],removable:[]); idle.still = [.init(start:0,end:120)]; idle.writing = [.init(start:70,end:72)]
            expect(EditPlan.calm(idle,moved:[17]) == [.init(start:6,end:15.5),.init(start:18.5,end:29),.init(start:73.5,end:89)],"only where nothing moves and nobody writes, two seconds stay \(EditPlan.calm(idle,moved:[17]))")
            let turns = await SceneLog.moves(in:film,[.init(start:0,end:long)],much:0.015); print("INFO  picture changes seen in the film: \(turns)")
            // Compressed, the small file takes the recording's place.
            let one = place.appendingPathComponent("two.mp4"), less = Compressor.small(for:one); try? Data([1,2,3]).write(to:one); try? Data([4]).write(to:less)
            let made = try? Compressor.replace(one,with:less,trash:false); expect(made == one && Compressor.bytes(one) == 1 && !FileManager.default.fileExists(atPath:less.path) && !UserDefaults.standard.bool(forKey:"CompressRecordings"),"compressed, only the small file is left, under the recording's name; off at first")
            let names = [EditPlan.name(for:"a.mp4",length:184,taken:[]),EditPlan.name(for:"a_edited_3m04s_2_small.mp4",length:3725,taken:[]),EditPlan.name(for:"a_edited2.mp4",length:184,taken:["a_edited_3m04s.mp4"])]
            expect(names == ["a_edited_3m04s.mp4","a_edited_1h02m05s.mp4","a_edited_3m04s_2.mp4"],"the new video is named with its new length \(names)")
            offerVideo(film,length:754); picturesOf("offer",offer?.panel.contentView); let asked = offer != nil; dropOffer(); expect(asked,"after a recording one is asked to look at it")
            videoPlayer.close(); if offer != nil { dropOffer() }
            expect(!videoPlayer.shown && videoPlayer.panel?.isVisible != true && VideoPlayer.clock(3725) == "1:02:05","and closes")
            let asset = AVURLAsset(url:place.appendingPathComponent(name))
            let seconds = (try? await asset.load(.duration))?.seconds ?? 0
            let tracks = (try? await asset.loadTracks(withMediaType:.video)) ?? []
            // About 1.8 s before the pause and 1 s after it; the paused second is left out (with it: 3.8 s).
            expect(tracks.count == 1 && seconds > 2.2 && seconds < 3.4,"the movie plays and leaves out the paused time: "+String(format:"%.2f s",seconds))
        }
    }
}
