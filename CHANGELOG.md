# Changelog

## [0.41.0-beta] - 2027-01-01

### Added
- **Show every key you press, not only shortcuts.** Turn on Show all keys in Settings > Recording (or right-click the ⌘ button in the recording bar) before you record, and what you type appears in the video too: a line fills in as you type, Backspace corrects it, and single keys and arrows show as keycaps. The keys stay in place and readable when the video zooms in. It's off unless you turn it on, because the text is kept with the recording on your Mac. Password fields are left out. In the editor you can hide one line, or all typed text and keep the shortcuts.

### Changed
- **Record Window picks a window by pointing at it.** It used to open a list of the windows on the current desktop. Now it works like Capture Window: the window under the pointer lights up, and a click takes you to the recording controls. To record a window on another desktop, switch to it while you pick. Press Tab for the list, and Tab again to go back to pointing. Capture Window also highlights the right window as soon as you switch desktops. Thanks to Edson Boldrini, who built it.

### Fixed
- **The list of windows opens at the top.** With more windows than fit, Record Window's list opened scrolled to the last ones. It now starts with the first. Each row also leads with the window's name, which sat at the bottom, and a scroll bar that always shows no longer covers the edge.

## [0.40.0-beta] - 2026-12-28

### Added
- **Export Several Videos can edit your recordings for you.** Turn on Edit them for me, and recordings you never opened in the editor get the look and zooms a new recording opens with, then export with the rest. Add captions transcribes them on your Mac too. Each edit is saved, so you can open it and change it. Change your look for new recordings and export again, and those edits follow it; recordings you've opened in the editor keep your edit.
- **Export the same videos again.** When Export Several Videos is done, Export Again sends the whole list out once more, with another resolution or look, without adding the videos again.

## [0.39.0-beta] - 2026-12-28

### Fixed
- **Menus, popovers and launcher panels can be captured.** Raycast, Maccy, a menu bar app's popover or Shotnix's own Command Center closed the moment you pressed a capture shortcut, and Capture Window couldn't pick them. Now they stay on screen while you select, for area, text and QR code captures too, and Capture Window takes one on its own, like any other window. Open menus can be picked the same way, and so can each notification. Point at a window to get it with the menus open over it and, on macOS 15 and earlier, at a menu bar icon to get it with its panel.

## [0.38.0-beta] - 2026-12-27

### Added
- **Hide the file extension of what you save.** Hide file extension, in Settings > Screenshots under File Name, leaves .png or .mp4 out of the names Finder shows for new screenshots, recordings and exports. The files keep their extension, so they open and upload as before.

### Changed
- **The sound on the timeline is easy to see.** Each clip draws its sound along the bottom, but white bars on a light recording were nearly invisible. They now sit on a dark strip of their own, so you can spot where you spoke, paused or started over, and cut there.

### Fixed
- **Shotnix's menu bar icon stays put while you capture.** With the screen frozen for a selection, the icon left a gap in the menu bar, and it was missing from screenshots too. It now shows in both.
- **Screenshots show the windows you set up a recording with.** Choose window, the display chooser and the recording controls were on screen but missing from the picture. Now they're in it, like Settings and the editors.
- **Esc always closes a selection.** After a swipe up to Mission Control, a Space switch or ⌘Tab, the selection was still on screen but Esc did nothing, for windows and areas alike. Now Esc closes it whichever app has the keyboard. Capture Window's hint also has an X, to cancel with the mouse.
- **The Command Center's pointer matches the panel.** The popover arrow picked up the blue highlight of the status item behind it, leaving a mismatched triangle over a blue-purple band. The Command Center now draws the pointer as part of the panel, in the same background as its header in light and dark, and no longer shows a rectangular focus outline around the rounded shape. Thanks to Edson Boldrini, who found and fixed all four of these.

## [0.37.0-beta] - 2026-12-19

### Added
- **Load an image or video from the clipboard.** Load from Clipboard, under Tools in the menu, opens what you copied in Shotnix: a picture (copied from an app or an image file in Finder) is added to History and opens in the screenshot editor, and a video file opens in the video editor. A movie copied as data is saved in your save folder first, like a recording. When the clipboard has neither, or the copied file has since been moved or deleted, a message says so. Thanks to Edson Boldrini, who built it.

### Fixed
- **Window recordings show the views you open while recording.** Recording one window of an app left out a view opened from it when the app had shown that view before and kept it hidden, as many apps do with a viewer, an inspector or a compose window: your clicks on it were in the video, the view wasn't. Now whatever the app shows after recording starts is in the video, also a window you bring back from the Dock. The app's other windows that are already open when you start still stay out.

## [0.36.1-beta] - 2026-12-14

### Fixed
- **Typing in Edit by text fixes the word.** Edit by text shows your words as text, but typing there didn't change them: the letters went to the editor's one-key shortcuts, so typing a word could add a text, add an arrow, split the clip or mute the sound without saying so. Now typing goes into the words. Select a word and type, click inside one and type, paste over it, press Return, or right-click and choose Fix Spelling…: a small box opens over the words, Return or a click elsewhere keeps what you typed, and Esc leaves the words as they were. Only the caption text changes, never the video, and the word keeps its timing, so cutting by text still lands on the voice. ⌫ outside the box still cuts words from the video, and Space still plays. The hint above the transcript says how.
- **Edit by text's lines wrap at the panel's edge.** Long lines ran past the right edge of the panel and were cut off. Every line now wraps where the panel ends.

## [0.36.0-beta] - 2026-12-05

### Added
- **Video clips play on your videos, with their sound.** Add an MP4 or MOV the way you add a picture or a GIF: from the image tool, Add Image, Logo, GIF or Video… in the command palette, or by dropping it onto the preview, where it lands right where you let go. A clip plays at its own speed while its bar is on the timeline, the same in the preview and in the export, also over a sped-up part, and a cut under it doesn't make it skip. It plays once and stays on its last frame, or starts over with Loop, sound included. Its sound plays along with the recording's: the video panel has a Play its sound switch and a Volume slider, and the clip's bar on the timeline shows whether it's heard. A small clip starts in the bottom-right corner and a big one in the middle, each on screen for one play. Clips with transparency (HEVC with alpha, ProRes 4444) keep it, a phone clip filmed upright shows upright, and up to four clips can play at the same moment. A part of the timeline exported on its own picks a clip up where it is at that point. The clip's sound is part of the video's mix, and of Even out loudness, but not of the separate voice and computer sound files; a GIF export shows the clip without its sound. A draft with a clip still opens in older versions of Shotnix, without the clip.

## [0.35.0-beta] - 2026-12-05

### Added
- **GIFs play on your videos.** Add an animated GIF (or an animated PNG) the way you add a picture, from the image tool or Add Image, Logo or GIF… in the command palette, or drop it straight onto the preview, where it lands right where you let go. Pictures can be dropped there too. A GIF plays at its own speed while it's on screen, the same in the preview and in the export, also in a sped-up part, and keeps its transparency, so stickers and reaction GIFs sit cleanly on the recording. The image panel says how long one play takes and has a Loop switch: on, the GIF starts over while it's on screen; off, it plays once and stays on its last frame. A GIF made to play once starts with Loop off and stays on screen for as long as it plays, and a small GIF starts in the bottom-right corner at a sticker's size.

## [0.34.2-beta] - 2026-12-04

### Fixed
- **A menu that's open when you start an area screenshot stays in the shot.** With a dropdown, a context menu or a menu from the menu bar open in another app, starting Capture Area closed it, because Shotnix came to the front for the selection. Now Shotnix freezes the screen for that selection, the way "Freeze the screen while selecting" does, so the open menu is still there to select and capture. It does this only while a menu is open: otherwise the crosshair appears at once as before. Capture Text and Scan QR Code do the same.
- **A callout's tail leaves the bubble as a full wedge at any angle.** With the tip at a shallow angle from a wide bubble, the tail came out as a thin sliver and a corner of its base poked out under the bubble. The tail now leaves from the side facing its tip, see-through colors no longer show a darker band where tail and bubble meet, and clicking anywhere on the drawn tail selects the callout. Thanks to Edson Boldrini, who found and fixed it.

## [0.34.1-beta] - 2026-11-30

### Changed
- **The picture's fades are in the clip panel, next to the sound's.** Selecting a clip showed "Fade in" and "Fade out" for its sound only, and the fade to black for the picture sat in the Style tab, so it looked like there was none. Now a Picture section above Sound offers what fits each end of the clip: Fade in from black where the clip starts the video, Fade out to black where it ends it, and the transition into the clip before or after it (Hard cut, Dissolve or Dip to black) where there's a cut. A recording you haven't cut shows both fades right there. These are the same settings as in the Style tab, now called Fades and transitions. The clip's own sound fades are called Sound fade in and Sound fade out, and read Off when they are.

## [0.34.0-beta] - 2026-11-29

### Added
- **Export several videos in one go.** Export Several Videos… opens a window for exporting recordings you've already edited, all with the same settings: under Tools in the menu, or in the File menu while the video editor is open. Add recordings or whole folders (subfolders too), pick the resolution, frame rate, quality and encoding, choose the folder, and press Start Export. Shotnix exports them one after another, each with its own edit, exactly as its editor would, and names them as an export from the editor ("Lesson 1 (edited).mp4"). When a video with that name is already in the folder, Shotnix keeps both (the new one gets a number), replaces it, or skips it, as you choose; Skip also picks up a run you stopped earlier. A recording never opened in the editor has no edit and is skipped: a folder's are left out of the list, and one you add on its own says so, with a button that opens it in the editor. Captions, subtitle files and the separate sound files follow your last export from the editor. Your Mac stays awake until the last video is done, the window can be closed in the meantime, and quitting finishes the video in progress and leaves the rest.

## [0.33.3-beta] - 2026-11-28

### Changed
- **Shotnix only warns about macOS's screenshot shortcuts when the keys really clash.** It used to report a conflict whenever the macOS shortcuts were on, whatever keys Shotnix had. Give Shotnix other keys and you can keep both sets: no prompt when it starts, and the menu's Health section stays green. macOS's copy-to-clipboard shortcuts (⌃⌘⇧3 and ⌃⌘⇧4) never counted as a clash with ⌘⇧3 and ⌘⇧4, and no longer raise one.
- **The shortcut prompt is a choice, with a way to keep both.** It names the keys Shotnix and macOS share and offers two answers. "Disable Apple Shortcuts" gives the keys to Shotnix. "Change Shotnix Shortcuts" opens Settings on the Shortcuts tab and leaves macOS alone; the middle button used to send you to System Settings. The Welcome window offers the same two.
- **Settings > Shortcuts shows which keys are shared.** A notice at the top names them, and each field that sits on shared keys carries a mark that goes the moment it gets other keys. The notice goes with the last one. "Restore Apple Shortcuts" is greyed out while there is nothing to restore.
- **"Fix" in the menu's Health section asks first.** One click used to turn the macOS shortcuts off without saying so. It now opens the same choice, with Cancel.

### Fixed
- **Clicking the speed field selects its number again on macOS 27.** The field showed "1", a click put the caret after it, and typing 1.3 made 11.3×, the problem 0.30 fixed: macOS 27 finishes a click in a text field later than before, after Shotnix had selected the number. Shotnix now selects it again once the click is over.
- **"Hide menu bar icons" works on macOS 27.** macOS 27 draws the menu bar's icons and clock into the menu bar itself, together with the app menus, instead of as windows of their own, so recordings kept all of them. On macOS 27 the option now leaves the whole menu bar out of the video, app menus included, since the icons can't be left out on their own there. Settings and the recording bar say so. On macOS 27 a recording also no longer waits half a second for an indicator macOS doesn't show there. Without the option, the menu bar is recorded as it is on macOS 27, Shotnix's timer and macOS's recording indicator with it.
- **Videos exported to an iCloud Drive folder no longer end up hidden.** Shotnix writes an export to a hidden working file next to where it goes, and gives it its name once it's complete. In an iCloud Drive folder macOS marks such a file hidden after a few seconds, and the mark stayed on the finished video: it was there, and Finder didn't show it. Shotnix now clears the mark when the export is done, for the separate sound files too, and does the same for screenshots saved there. A video exported before this update stays hidden: `chflags nohidden` on it, or ⌘⇧. in Finder, brings it back.
- **The menu keeps working while a prompt of Shotnix's waits for an answer.** Two prompts open by themselves when Shotnix starts, also after an update has restarted it: the one about macOS's own screenshot shortcuts, and the offer to send a report after a crash. Until one was answered, the menu still opened but none of its buttons did anything, Settings included. With the prompt on another desktop there was no sign why, and restarting Shotnix was the way out. These prompts now wait in the middle of the screen while the rest of Shotnix keeps working. They no longer take the keyboard from the app you're in either.
- **Shotnix asks about macOS's screenshot shortcuts once, not at every start.** If you keep ⌘⇧3, ⌘⇧4 and ⌘⇧5 for macOS, the prompt came back each time Shotnix started, and Return on it turned the macOS shortcuts off. Now one answer settles it, whichever button it is, Return no longer picks "Disable Apple Shortcuts", and "Restore Apple Shortcuts" in Settings isn't followed by the question. The menu's Health section still shows the conflict.
- **Settings opens on the desktop you're on.** With the Settings window still open on another desktop, the menu's Settings button seemed to do nothing. The window now comes to you, also over a full-screen app.
- **A dialog left open somewhere no longer leaves the menu dead.** If a folder picker or a confirmation of Shotnix's is still waiting for an answer, clicking the menu bar icon brings that dialog to you.

## [0.33.2-beta] - 2026-11-22

### Fixed
- **Settings shows a new save folder as soon as you choose it.** After picking a folder under Settings > Screenshots > Save Location, the row kept showing the old path until you opened another tab and came back. The folder itself was saved either way, so screenshots already went to the right place. The row also follows a folder chosen from the menu while Settings is open.

## [0.33.1-beta] - 2026-11-22

### Fixed
- **Taking a screenshot no longer brings an open editor to the front.** With a video editor left open behind other apps (after a recording, say), or Settings or History, Shotnix stayed the active app the moment you finished or cancelled a selection, so macOS brought that window in front of the app you were in. Now the app you were in gets the keyboard back as the selection closes, and Shotnix's own windows stay where they were. Timed screenshots, scrolling captures, Capture Text and the QR code scan do the same. A screenshot you take while working in the editor still leaves you in the editor.

## [0.33.0-beta] - 2026-11-20

### Added
- **Light mode.** Shotnix now looks like your Mac: light when your Mac is light, dark when it's dark, and it changes along with it if your Mac switches by itself in the evening. To keep one whatever the Mac does, pick Light or Dark in Settings > General > Appearance. The command center, Settings, History, the screenshot editor and the video editor all have a light look of their own, drawn for it rather than inverted: text keeps the contrast it has in the dark, and the colors on the timeline are deepened so they read on a white panel. A window that's open turns at once, without a restart. What floats over your screen while you capture (the selection, the recording bar, the countdown) stays dark in either, like macOS's own capture tools.

### Changed
- **If your Mac is set to Light, Shotnix is light after this update.** It used to be dark whatever the Mac was set to. To have it back that way, choose Dark in Settings > General > Appearance.

## [0.32.0-beta] - 2026-11-20

### Added
- **Freeze the screen while you select an area.** With the new switch in Settings > Screenshots > Selection, the screen holds still from the moment you press the shortcut: you select on a still picture, and the screenshot shows what was there at that moment, however long you take. A video is caught on the frame that was playing, and what would have changed or closed while you select is still there. It works for Capture Area, Capture Text and the QR code scan, on every display. Off unless you turn it on.
- **Hide the menu bar icons in a recording** (macOS 26 or later). Turn on Hide menu bar icons in Settings > Recording > Privacy, or Menu Bar Icons under Hide While Recording in the recording bar's options menu: the icons and the clock on the right of the menu bar stay out of the video, while you still see them on your screen. The app's menus on the left stay in.
- **Hide the desktop icons while recording.** In the same two places: the files, folders and widgets on the display you record are covered until the recording stops, then they're back. It's a switch of its own, apart from the one for screenshots, which is now called "Hide desktop icons in screenshots".

### Fixed
- **Shotnix's recording timer and macOS's purple recording indicator are out of your recordings on macOS 26.** macOS 26 moved every menu bar icon into Control Center, so the timer that counts in the menu bar while you record ended up in the video, next to the purple indicator and the dot macOS shows while the screen is recorded. All three are left out again from the first frame, and every other icon stays as it is. The icons also no longer slide aside at the start of the video: the menu bar holds still from the first frame.
- **Area screenshots on a Retina display are sharp wherever the selection lands.** When the edges of a selection fell on half points, the shot could come out slightly soft, with text and thin lines losing a little of their edge. Every area screenshot is now pixel for pixel what's on the screen.

## [0.31.1-beta] - 2026-11-15

### Changed
- **The one-time GitHub star ask reaches people who record, too.** Shotnix has asked once after your tenth screenshot; now it also asks once after your third finished video export, with a line under "Export complete". It's still a single ask: click Star on GitHub or Not now and it's gone for good, in the export sheet and in History.

## [0.31.0-beta] - 2026-11-13

### Added
- **Turn a sound up past 100%.** Volume, Voice and Computer sound now go up to 300%, for the whole video, a clip or a part you ⇧-drag, so a quiet recording gets louder without another app. 100% sits two-thirds along the slider and the knob catches there on the way past, so turning a sound down is as precise as before. Past 100% the value turns orange and says how many decibels it adds (a lowered level says its decibels too), and the clip shows a louder speaker on the timeline. The preview, the export and the separate sound files all play it. Loud moments are turned down just enough that they never crackle, instead of being clipped; the same limiter now also catches the moment where your voice and the computer sound add up past full scale, which used to clip. The video's and a clip's levels together go up to four times as loud (+12 dB).

### Changed
- **Even out loudness gets quiet recordings all the way to −16 LUFS, even with a click or a cough in them.** One loud moment used to stop it short, sometimes several decibels too quiet. Now the limiter holds those moments under −1 dBFS and the rest of the recording comes up to the level video sites expect. Recordings without such a moment export exactly as before.

### Fixed
- **The first screenshot after waking the Mac, plugging in a display or opening Shotnix is quick again.** On a Mac that had been running for weeks it could take several seconds to appear, over 10 with two displays or if you pressed the shortcut again while waiting. Shotnix asked macOS for every window the Mac had, thousands of hidden ones included, several times in a row, and macOS takes longer and longer the more windows there are. Now it asks once, for the windows on screen, which takes a few hundredths of a second. Starting a recording no longer waits on that list either, and recordings of the whole screen no longer risk failing on a Mac with that many windows.
- Shotnix's preview and pinned screenshots stay out of every screenshot, including the first one after a display change, when they could sometimes end up in it.

## [0.30.0-beta] - 2026-11-07

### Added
- **Type any speed.** Next to the speed buttons for a clip or a selected part, a small field takes any speed from 0.25× to 16×, like 1.3×. Click it and type over the speed shown, then press Return (Esc keeps the old one): the button with the same speed lights up, and the timeline shows the exact speed.
- **Pick a font, a weight and a color for text.** A text annotation can use the rounded, serif or monospaced version of the system font, in four weights from Regular to Heavy, and its letters can have their own color. Auto keeps the choice made for you: dark letters on a light tag, white otherwise. New text starts with the last font, weight and color you picked.
- **Set how far a spotlight dims.** A spotlight's Dimming goes from 20% to 100% (58%, as before, to start), and it can dim toward white or any color instead of black. New spotlights start with your last setting.
- **Save the voice and the computer sound as their own files.** When they were recorded on separate tracks, the export sheet's Separate sound files option also saves "Name - Voice.m4a" and "Name - Computer sound.m4a" next to the video, cut and timed like it, to mix somewhere else. The computer sound keeps its level where the video lowered it under your voice, and both get the same loudness change as the video, so their balance matches it. Music and click sounds aren't in either file. Show in Finder selects them along with the video.

### Changed
- When a selected clip's settings run past the bottom of the panel, the last visible row fades out instead of being cut in half, so it's clear there's more to scroll to.

## [0.29.0-beta] - 2026-11-06

### Added
- **Shape how Enhance voice sounds.** With Enhance voice on, two new sliders in the Audio tab set the voice's tone: Low cut takes out rumble and boom below the frequency you pick (80 Hz to start), and Presence brings the voice forward, or softens it when it sounds sharp. Handy when your voice changes between recordings: another room, a cold, the mic in a new place. Each video keeps its own setting, in steps easy to repeat on the next one. The first change takes as long as cleaning up the voice did; after that a change is ready in a few seconds, because the cleaned-up voice is kept and only the tone is made again. Voices you already enhanced sound exactly as before.
- **⌘A selects the whole video.** In the video editor, ⌘A (or Edit > Select All when you're not typing) selects the whole video as one part, so one click sets the speed or sound of every clip.

### Changed
- **The video editor says how to change more than one clip.** A selected clip's panel now says its speed and sound change only that clip, that ⇧-dragging across the timeline selects a longer part, and offers to select the whole video. The shortcut list and the tips under the video now say a selected part is for cutting and for its speed and sound, not just cutting.
- **Remove all captions in one click.** A Remove all button sits next to the caption lines, and the menu that held Transcribe Again, Language and Remove is now called Transcript instead of an unlabeled "···" button. It also moved above the lines with Save Subtitles, so a long video's hundreds of lines no longer push them out of reach. ⌘Z brings removed captions back.

## [0.28.0-beta] - 2026-10-30

### Added
- **The computer sound gets quieter while you talk.** In a recording with your voice and your Mac's sound on separate tracks, the computer sound now dips under your voice on its own and comes back up when you stop, easing in and out so it doesn't jump, with short pauses between sentences bridged. Sound from your speakers that the microphone picks up isn't mistaken for talking. A new Computer sound lane under the clips shows what played, what you'll hear and where it dips. Drag a dip to make just that place quieter or louder, or right-click it to leave the sound alone there. Under Sound in the Audio tab, "Lower under your voice" turns it on or off and "Under the voice" sets how far it dips (30% to start). It's on for new videos; videos you were already editing stay as they were. The preview, the export and Even out loudness all follow the dips.
- **Turn one sound down for just part of a video.** In the video editor, a clip, or a part you mark by ⇧-dragging across the timeline, now has its own Voice and Computer sound sliders, or one Volume slider when the recording has a single sound track. Turn the computer sound down while you talk over a demo and your voice stays as it is. The level glides to the new setting at a split instead of jumping, and the preview, the export and Even out loudness all follow it. Until now the only choice was muting the clip, which silenced your voice too.

## [0.27.3-beta] - 2026-10-28

### Added
- **Outlined text.** Text in the screenshot editor can get an outline, so a label stays easy to spot wherever it sits on the screenshot. Turn it on with the new Outline button next to Bold. The edge is black around colored and light text and white around dark text, and new text keeps your choice.

### Changed
- **New installs save screenshots as files.** Save automatically is now on from the start, so a screenshot lands on your Desktop, or the folder you pick in Settings > Screenshots, as well as on the clipboard and in History, like the Mac's own screenshots. If you used Shotnix before, your setting stays as it was.
- **Shotnix says where an unsaved screenshot went.** Screenshots go to the clipboard and History unless you save them, so when the preview closed by itself it could look like the screenshot was gone. The first time that happens, Shotnix now says it's in History, opens History with a click, and points to Save automatically for anyone who wants a file every time.

### Fixed
- **Save on the preview doesn't make a second copy.** With Save automatically on, pressing Save on the preview after a screenshot wrote the same screenshot again under a new name. Now it shows the file that was already saved. Delete on the preview also moves that file to the Trash, so a deleted screenshot is gone from your folder too.

## [0.27.2-beta] - 2026-10-20

### Fixed
- **The timeline shows that it scrolls.** Zoomed in, the video editor's timeline only showed its scroll bar while you were scrolling, so nothing told you there was more to the left or right. Now the scroll bar shows whenever the pointer is over the timeline, and once right after you zoom. Lanes too tall for the view show their scroll bar the same way.

## [0.27.1-beta] - 2026-10-15

### Fixed
- **Zooms move straight to what they show.** Zooming in on something near the edge of the video swung toward the corner first, then stopped panning partway in while the zoom kept going, so the move bent before it landed. Now the camera zooms in one straight, steady move toward the shot and back out the same way, and a zoom that follows the pointer heads for where the pointer lands instead of trailing it on the way in. A pan between two shots with different zoom levels stays straight too. Exports and the preview both get the new moves, no new recording needed.

## [0.27.0-beta] - 2026-10-11

### Added
- **Shotnix speaks Japanese.** The whole app now also comes in 日本語: the menu bar, Settings, the welcome window, the screenshot editor, capture and recording, History, text recognition, and the video editor, in the words Apple's own Japanese apps use. It follows your Mac's language, or pick 日本語 in Settings → General → Language.
- **Remove Ums catches Japanese hesitations.** In Japanese recordings, えー, えーと and えっと count as filler words, and each goes in one cut with the words around it left whole. あの and うん, which are real words too, stay.
- **A blur has its own strength.** A blur in the video editor now has a Strength slider, from a light softening to fully unreadable, and new blurs remember the last strength you chose. The background's slider is now called Background blur, so the two are never confused.

### Fixed
- **Chinese and Japanese captions break between words.** The speech recognizer writes these languages one character at a time, so a caption line ended every seven characters, often in the middle of a word. Shotnix now joins the characters into words first: lines are as wide as English ones, end at a full stop, and the transcript cuts whole words. Generate the captions again to give an earlier recording the new lines.

## [0.26.5-beta] - 2026-10-11

### Fixed
- **Starting a recording on macOS 26 could crash Shotnix.** The menu bar's windows there can report numbers bigger than Shotnix expected, and converting them made Shotnix quit as an area or full-screen recording started. Those windows are skipped now, and screenshots skip them too.

## [0.26.4-beta] - 2026-10-11

### Fixed
- **Cutting words no longer clips the next one.** Remove Ums and deleting words in the transcript cut by the speech recognizer's word times, which can be a fraction of a second off, so the start of the next word often went too. Cuts now follow the recording's sound: each filler goes completely, the word after it stays whole, and Shorten Pauses only ever removes silence.

## [0.26.3-beta] - 2026-10-04

### Added
- **After a crash, Shotnix offers to send the report.** If Shotnix quit unexpectedly, or macOS closed it because it ran out of memory, the next launch asks once whether to send a report: by email, with macOS's crash report attached, or as a GitHub issue with the summary filled in and the report ready to drag in. Nothing is sent unless you send it yourself: you see everything first, your home folder and account name are hidden, and a report never includes your screenshots or recordings. A normal quit, an update or a restart never asks, and Don't ask again turns it off.

## [0.26.2-beta] - 2026-09-27

### Changed
- **Recordings are up to 10 times smaller, with the same picture.** Shotnix now lets the encoder decide how much each frame needs instead of spending a fixed bitrate: a still screen costs almost nothing, text stays sharp, and a playing video gets what it needs. A minute of scrolling text on a Retina screen went from 392 MB to 48 MB, dragged windows are about 40% smaller, and videos playing on screen keep their size and look. Balanced, High, and Max still choose how close to the screen it stays.
- **The “Made with Shotnix” end card is off unless you switch it on.** It used to be on for every export, and its only switch was in the Export window. Switch it on there if you'd like it.

## [0.26.1-beta] - 2026-09-27

### Fixed
- **Exporting a long recording no longer runs out of memory.** Every frame of an export stayed in memory until the export ended, so a few minutes of Retina recording could fill the Mac's memory until macOS closed Shotnix, sometimes in the middle of a new recording. An export now uses about the same memory from its first frame to its last: a 5-minute 3010 × 1716 recording exports in 4K in under 1.5 GB. Edits are never lost this way: open the recording again and export.
- **Automatic updates install on their own.** With automatic updates on, a downloaded update waited for Shotnix to quit, which a menu bar app rarely does. Shotnix now installs it once nothing is going on (no recording or export, no window open, and a minute without typing or clicking), then quits and reopens in a moment. On an older version, choose Check for Updates… in the Shotnix menu once to get here.
- **Recordings play everywhere.** Screen recordings were saved in a rare H.264 profile (High 4:4:4 Predictive) that some players, browsers, and websites can't open, and came out larger than the quality setting planned. They now use the standard High profile, at the bitrate of the quality you picked.
- **A long recording's timeline fills in faster.** The video editor reads its pictures in one pass through the recording instead of starting a decoder for each one, about a quarter faster for a 5-minute recording.

## [0.26.0-beta] - 2026-09-27

### Added
- **Shotnix speaks Russian and Ukrainian.** The whole app now also comes in Русский and Українська: the menu bar, Settings, the welcome window, the screenshot editor, capture and recording, History, text recognition, and the video editor. The translations use Apple's own words, including the exact names of System Settings panes, and every count reads right (1 снимок, 2 снимка, 5 снимков). Pick either one in Settings → General → Language, or let Shotnix follow your Mac.
- **Remove Ums knows more languages.** In Chinese, Russian, and Ukrainian recordings, hesitations like 嗯 and 呃, э and эм, е and ем count as filler words. Real words people also hesitate with, such as 那个 or ну, stay.

### Fixed
- **Longer words fit.** The Copy and Edit buttons on History cards, the Open and Copy buttons in text recognition, the capture thumbnail's buttons, and the buttons after an export make room for longer words instead of cutting them off or breaking them in two. English looks as before.

## [0.25.0-beta] - 2026-09-27

### Added
- **Shotnix speaks German, French, and Simplified Chinese.** Every menu, window, and notice is translated: Settings, the welcome window, the screenshot editor, capture and recording, History, pins, text recognition and QR results, and the whole video editor, down to its undo names. The translations use the words macOS itself uses, including the exact names of System Settings panes, and Shotnix follows your Mac's language.
- **Pick Shotnix's language in Settings → General.** Choose English, Deutsch, Français, or 简体中文 for Shotnix alone, or keep System Default. Shotnix offers to restart, asks about unsaved edits first, and comes back in the new language. It's the same setting as System Settings → General → Language & Region → Applications, so the two always agree.

### Changed
- **New text starts in your language.** New text annotations, captions, and title cards, and the "(edited)" name of exported copies, use Shotnix's language. Text you already have never changes.
- **Clearer wording in English too.** The window chooser's button says Choose, the transition option is Hard cut, the menu's recording section is Recording, a Wi-Fi QR code shows "Hidden network: Yes", counts read right in the singular ("1 zoom follows your clicks"), and export and transcription errors say what to do next.

### Fixed
- **Toasts wrap between words** instead of breaking a word in the middle.
- **Quit & Reopen after granting screen recording permission restarts safely.** It no longer reopens Shotnix when an unsaved edit cancels the quit, or misses when quitting takes a moment.
- **Buttons that were cut off now fit:** the QR window's Compose Email and Open Messages, and the welcome window's rows after it asks for permission.

## [0.24.1-beta] - 2026-09-26

### Fixed
- **The screenshot editor's toolbar sits straight.** Clicking a tool left it shrunk toward its bottom-left corner, so the selected tool looked shifted; it now presses in about its center and springs back. Every tool has the same room on all sides, the rows sit centered in the toolbar, and hovering a tool shows the same rounded shape as selecting it.
- **Buttons spring back after a click everywhere.** The Copy and Edit buttons on History cards and the thumbnail's corner buttons stayed pressed in after a click, and toasts, the Copied badge, the countdown and the recording pickers grew from a corner instead of their center.

## [0.24.0-beta] - 2026-09-26

**Three changes to know about:**
- **Esc no longer stops a recording from other apps.** Closing a dialog or leaving full-screen video used to end the take. Press ⌃⌘Esc to stop from anywhere, Esc while Shotnix is in front, or use the HUD or menu-bar timer.
- **Scrolling Capture and Capture Text have no shortcut on new installs.** ⌘⇧S and ⌘⇧O are Save As and Open in most apps, and a global shortcut takes them away everywhere. If you already use them, they stay. Assign any shortcut in Settings → Shortcuts.
- **Recordings move to 60 fps once.** Pressing Record used to save whatever the recording bar showed, so many people stayed at 30 fps without choosing it. If you want 30 fps, pick it again in Settings → Recording; Shotnix won't change it after this.

### Screenshots

#### Added
- **New tools in the screenshot editor:** Spotlight (S) dims everything except what matters, Callout (O) adds a speech bubble that points at something, the freehand highlighter (⇧H) marks up anything, and ⌥R draws rectangles with rounded corners.
- **Text that fits:** any size from 10 to 96 pt, bold or regular, several lines (Return adds a line, ⌘Return finishes), and double-click to edit again.
- **Adjust a selection before the shot.** Hold ⇧ as you let go (or turn off Settings → Screenshots → "Capture immediately after selecting") and the selection stays on screen: drag its edges or corners, drag inside to move it, nudge with the arrow keys (⇧ for 10 pt), then press Return or click Capture.
- **Capture All Displays** takes every connected display at once, one image each, from the menu or a shortcut you assign.
- **Scrolling capture stitches for real.** Scroll a long page and Shotnix lines up each frame with the last, so the result is the page itself: no repeated bands, sticky headers and footers shown once, and no blank strip from a trackpad bounce at the end. Press Esc or the shortcut again to finish from any app; very long pages stop at a safe size and say so.
- **Text recognition keeps the layout.** Columns come out in reading order, tables can be copied as tab-separated rows (paste straight into a spreadsheet), and links and email addresses in the result can be opened or copied. Choose the languages and Accurate or Fast in Settings → Screenshots; Chinese, Japanese, Korean, Thai and Arabic mix correctly with English, slightly tilted text still reads line by line, and Hebrew and Arabic read right to left. Capture Text also saves the image to History.
- **History that stays tidy.** Keep captures forever (the default), for 7, 30 or 90 days, or only the last 100, 500 or 1,000. Settings shows how much space History uses and has a Clean Up button. Filter by capture type, select with the keyboard or ⌘-click, press ⌫ to delete and ⌘Z to undo (even after the notice is gone), drag captures out as their original PNG under their capture-time name, and just start typing to search.
- **Edits show up in History.** Saving or copying an edited screenshot updates its History entry; the original capture is kept beside it.
- **Quitting asks about unsaved screenshot edits.** One editor asks Save / Cancel / Don't Save; with several, you can review them one by one or discard them all.

#### Changed
- **The screenshot editor is a normal window.** It no longer floats above every other app.
- **Crop can be undone and changed later.** Cropping no longer flattens your annotations into the picture: they stay editable, and Return applies the crop.
- **Saved at full resolution on any display.** A Retina capture edited on a non-Retina monitor used to save at half size.
- **Hiding desktop icons no longer restarts Finder.** Shotnix covers the icons with your desktop picture for the moment of the capture, so Finder windows stay open and the shot never fires before the icons are gone.
- **Pinned screenshots** take keyboard focus without bringing Shotnix forward: Esc closes one and ⌘C copies it.
- **File ▸ Close Window (⌘W)** closes the editor, History, Settings, pins and the thumbnail.
- **WebP** is only offered when macOS can write it (current macOS versions can't); a saved WebP setting falls back to PNG.
- **Shortcut hints name your real shortcuts**, and shortcuts work on non-Latin keyboard layouts (Russian, Greek, Hebrew and others).

#### Fixed
- **Blur and pixelate fully cover what's under them.** Text could show through at the edges, and blur was half as strong on Retina displays. There's now a strength slider, and pixelate uses real mosaic blocks.
- **Two screenshots taken in the same second no longer overwrite each other** when auto-saving; each gets its own numbered file, and a failed auto-save says why and how to fix it.
- **Exports never include the dashed hover outline or selection handles** from the editor.
- **"Copied" appears only when the copy worked.**
- **Clicks pick the annotation you see on top.** Blur, pixelate and spotlight draw beneath other annotations, so clicking a label inside a spotlight edits the label.
- **The editor works with VoiceOver**, and so do History and the capture tools.

### Recording

#### Added
- **Pause and resume** from the HUD, the menu, or a shortcut you assign. Paused time is cut from the video, the voice and the camera.
- **Discard a take** from the HUD, with a confirmation.
- **Countdown:** an optional 3, 5 or 10 seconds before recording starts.
- **Recordings survive crashes.** If Shotnix quits unexpectedly or the Mac loses power, the recording (and your camera) is recovered the next time Shotnix opens. Quitting, logging out or installing an update stops and saves first.
- **A dashed outline** shows the area being recorded, and the recording bar and Settings show an estimated size per minute.
- **More in the recording bar:** a "…" menu with camera choice, the editable cursor, "open editor after recording", and the countdown. The controls work with the keyboard and VoiceOver, and Return starts recording.

#### Changed
- **Shotnix's own toasts, menus, timer, HUD and camera bubble never appear in recordings.** Its editor and Settings windows still record normally.
- **Window recordings show the window you picked with its menus, popovers and sheets**, leave the app's other windows out, and follow the window when you move or resize it, even onto another display.
- **The HUD never takes focus** from the app you're recording, remembers where you put it, and keeps off the recorded area. It shows the camera and shortcut state, warns about dropped frames and low disk space, and says "Saving…" while it saves.
- **5K, 6K and "More Space" displays record in HEVC** (H.264 can't encode frames that large), and 60 fps recordings get a bitrate to match.
- **Sizes are shown in pixels.**

#### Fixed
- **The voice lines up with the picture from the first frame.** Sound captured just before the first frame was played at the start and pushed the rest late.
- **A microphone that drops out or is unplugged** no longer shifts the rest of the audio; Shotnix switches to another microphone and tells you.
- **Recording with no microphone connected works** and says so, instead of failing with a message about permissions and leaving a broken file.
- **A full disk stops the recording cleanly** and keeps what was recorded, and slow saves are never cancelled. Recording only starts when there's room for it, and says how much space it needs.
- **The display no longer sleeps mid-recording.**
- **Starting a new recording while the last one saves** waits for the save instead of failing.
- **The saved-recording panel** has a close button, closes with Esc, and appears on the screen you recorded.

### Video editor

#### Added
- **Add a logo, watermark or screenshot over your video:** place it, resize it, set its opacity, snap it to a corner, and time it on the timeline.
- **Background music** with volume, fades, looping, a start point, and automatic ducking under your voice (detected on your Mac). It plays across the title cards and fades out at the very end.
- **Intro and outro title cards** on your project's background.
- **Transitions:** Dissolve and Dip to black between clips, for every cut or one at a time, plus fades in from and out to black.
- **Click sounds**, if you want them.
- **Several recordings in one video:** append more recordings, then reorder or remove them. Each keeps its own cursor, clicks, keystrokes and camera.
- **Caption looks:** Classic, Bold outline, Minimal and Highlight, with your own highlight color; choose whether captions are burned into the video, and save WebVTT (.vtt) subtitles as well as .srt.
- **Translate captions on your Mac** (macOS 15 and later, with the language installed in System Settings). Nothing is uploaded.
- **A Spotlight annotation** (rectangle or ellipse), arrows that point any way (drag either end, or Turn Around), and a size control for text.
- **Select several items** with ⇧- or ⌘-click and move or delete them together; **drag clips to reorder** them; give **just part of a clip** its own speed or mute.
- **Exports run in the background:** progress and Cancel sit in the toolbar, exports queue up, you can keep editing (Esc hides the export sheet), and quitting asks first. Export a selection or an In/Out range, then Share or Reveal in Finder straight away.
- **A File menu** with Export Video… (⌘E), Save Subtitles and Recent Exports (also in the command palette).
- **Settings → Recording shows how much space video data uses**, with a Clean Up button that lists everything it would remove and asks first. Old clipboard exports and interrupted export files are cleaned up on their own; your recordings' data stays until you clean it up.

#### Changed
- **M mutes only the preview.** Exports keep their sound, and the export sheet warns (with a Turn On button) if an export would be silent.
- **The Script tab is now Captions**, and narrated recordings suggest transcribing with a banner.
- **Selecting something keeps the inspector's tabs in place**, and the tab keeps its scroll position.
- **The timeline zooms to frame level on any length**, keeps your spot when zooming, follows playback page by page, and groups crowded cut markers. Every bar snaps to the others.
- **Exports and subtitles are named after the recording** ("Demo (edited).mp4"), even after renaming it.
- **Undo says what it undoes** ("Undo Delete Zoom") and survives closing and reopening the editor until you quit.
- **Transcription shows its progress**, and editing a caption keeps the timing of the words you didn't change.
- **The tips bar has more pages, the shortcut list is complete, and ⌘F finds in the transcript.** ⌥← and ⌥→ step through the timeline's items.
- **Safer exports:** a failed export never damages an existing file, free space is checked first, error messages say what to do next, GIFs too large to finish are caught before they start, and there's a note that some browsers and Windows PCs can't play HEVC.

#### Fixed
- **Captions come from your voice alone**, not from music or the computer's sound.
- **Shorten Pauses and Speed Up Idle leave typing, scrolling and keyboard shortcuts alone.**
- **Clicking an annotation on the video selects it** (drag to move it, double-click text to type) instead of playing or pausing.
- **The keyboard works inside the export sheet**, and messages show on top of it.
- **Quitting during an export, transcription or voice cleanup asks first**, and your last edits are always saved.
- **Enhance voice reached the export again.** The cleaned-up voice could be missing from exported videos.
- **Long recordings stay smooth:** trimming, transcript edits and 4K previews no longer stall the editor, and closed editors free their memory.
- **Files that can't open explain why** and offer to open another, show it in Finder, or close.
- **Every timeline item works with VoiceOver.**

## [0.23.1-beta] - 2026-09-26

### Changed
- **Recordings default to 60 fps.** Scrolling, animations, and video in your recordings now stay smooth in the editor's 60 fps exports. If you picked 30 fps in Settings → Recording or the recording bar, Shotnix keeps it.

### Fixed
- **Captions keep sentences together.** When a long sentence has to split across two caption lines, its last word no longer rides along into the next sentence.

## [0.23.0-beta] - 2026-09-26

**Updating from an earlier version on macOS 26?** If installing stops with "An error occurred while running the updater", download Shotnix from shotnix.com and replace the app in Applications — your recordings and settings stay. Updates install normally from this version on.

### Changed
- **The video editor, rebuilt from the ground up.** A new layout: a big preview, a tabbed inspector (Style · Cursor · Zoom · Camera · Script · Audio) whose panel turns into a dedicated editor when you select something, and a full-width timeline. The toolbar lives in the title bar with crop, aspect ratio, undo/redo, commands, and Export.
- **One renderer for preview and export.** Every preview frame and every exported frame is drawn by the same Core Image pipeline at the output's own resolution, so what you see is exactly what you get — crisp text (proper downscaling of Retina recordings), squircle corners, soft layered shadows, and camera/cursor motion that runs at the display's refresh rate (and at the export frame rate, even for 30 fps recordings).
- **Zooms are blocks, not keyframes.** Each zoom is one block on the Zoom track: hover the track and click to add one (or press Z), drag to move, drag an edge to change how long it lasts, click to edit. The camera eases in at the block's start and is fully back out by its end; blocks close together chain into a smooth pan instead of zooming out and back in. Transitions are paced by depth, zoom in log space, and motion-blur like a real camera. Edges snap to the playhead, clip boundaries, clicks, and other zooms when you let go.
- **The camera can follow your cursor.** A zoom set to "Follow cursor" keeps the pointer in view and glides after it with a calm dead zone; "Aim by hand" shows the whole frame with a draggable target rectangle — drag it to aim, drag a corner to zoom in or out.
- **Auto Zoom lands before the click.** Fresh recordings open already produced: each burst of clicks gets its own zoom, timed so the camera has arrived before you click, following the cursor in between. Re-running Auto Zoom keeps zooms you placed by hand, and "Remove all zooms" clears them in one step.
- **Timeline editing, done right.** Split (S), drag clip edges to trim (the preview shows the exact edge frame while you drag), ⇧-drag to select a range and cut it, speed from 0.5× to 16×, per-clip mute and fades, and yellow markers where material was removed — click one to put it back. Real thumbnails and an audio waveform on every clip, a ghost playhead that follows the mouse, and pinch or ⌘-scroll to zoom the timeline. Drags follow the pointer exactly and snap when you let go.
- **Annotations stack like layers.** The timeline stacks the way the picture does: captions and keyboard shortcuts on top (they always draw in front), then annotation lanes (the highest lane draws in front), the camera moves, and the recording at the base. A new annotation that overlaps others goes on top, and dragging a bar up brings it forward.
- **Undo covers everything** — every edit, and each drag or slider scrub is exactly one step.
- **Timed-capture countdown redesigned** — the number sits optically centered in the circle, an accent ring depletes smoothly across the wait, each tick lands with a soft pop, and the cancel hint moved into a readable capsule below the circle.

### Added
- **A smooth, real macOS cursor.** Recordings now capture the pointer as data (on by default — Settings → Recording → Editable cursor), including the actual system cursor artwork at high resolution, so the editor redraws the real arrow, hand, and text beam crisply at any size and zoom. Zero-lag smoothing (Off / Light / Smooth / Silky) that still lands exactly on every click, sizes from 0.6× to 4×, motion blur, hide when idle, click effects (ripple or a springy press), "always show the arrow", and "hide the move to Stop" — the final dash to the Stop button disappears. The pointer is sampled at 60 Hz with button presses and releases.
- **Backgrounds:** 12 built-in gradient wallpapers, 8 gradients, solid colors plus a custom color picker, your own image, and the desktop pictures on your Mac — with blur, padding, roundness, shadow, and an edge highlight. "Full frame" drops the background in one click, a dice shuffles it, and "Use for new recordings" saves your look for every future recording.
- **Aspect ratios:** Auto, 16:9, 4:3, 1:1, 4:5, and 9:16. Tall recordings open in their own shape.
- **Annotations:** text, arrows, highlights, and a real blur that keeps private details hidden even through zooms — all draggable and resizable right on the preview. The tools sit in a dock centered above the preview (Text · Arrow · Highlight · Blur · Zoom): one click adds the effect at the playhead, in view even while zoomed in, ready to drag into place. Double-click text on the preview to type, and ⌘D duplicates. Give arrows, highlights, and text tags any color (swatches or the full color picker) and a thin, regular, or bold line; text can drop its tag for plain lettering with a soft shadow, and light tags switch to dark lettering on their own. New annotations start with the color and weight you used last.
- **Export sheet:** MP4 (720p, 1080p, 1440p, 4K · 24/30/60 fps · Web/Social/Studio quality · H.264 or HEVC, hardware-encoded) or GIF (small/medium/large, 10–24 fps), exact pixel size and a size estimate before you export, a warning when the output is larger than the recording, live progress with time remaining, cancel, and **Copy** — export straight to the clipboard to paste into chat or mail. The optional end card now plays after your video on your own background instead of covering its last moments.
- **Speed Up Idle** fast-forwards stretches where nothing happens (no movement, no clicks, no sound).
- **Keyboard-first:** Space, J/K/L, frame stepping, S, Z, T/H/A/B, I/O, 1–5 for zoom levels, ⌘D, ⌘C to copy the current frame, ⌘E to export, ⌘K for every command, and ? for the shortcut sheet.
- **Open videos in Shotnix** — "Open With" in Finder (or dropping a video on the app) opens it in the editor, portrait phone clips included.
- **Your camera, as its own layer.** Turn on the camera in the recording bar (or Settings → Recording → Camera) and a round live preview floats on screen while you record — it never appears in the screen capture. The camera is saved as a separate track that follows every cut and speed change, so in the editor's Camera tab you can pick a circle, rounded, or wide bubble, resize it, mirror it, drag it anywhere on the preview (it snaps into one of eight spots), let it shrink out of the way during zooms, or hide it.
- **Captions from your voice, made on your Mac.** The Script tab transcribes the narration on-device — nothing is uploaded — and times every word: short, readable lines that follow your cuts, with words lighting up as they're spoken. Edit any line (timing adapts), drag or trim caption chips on their own timeline lane, add lines by hand, pick size and position, choose the language, and save a subtitles file (.srt) that matches the edited video exactly.
- **Keyboard shortcuts on screen.** With "Show keyboard shortcuts" on (the ⌘ button in the recording bar), the shortcuts you press appear in the video as keycaps — ⇧ ⌘ 4 — with repeats stacking into "⌘Z ×3". Only ⌘ and ⌃ combinations (and ⌥ with keys that don't type, like arrows), Esc, and function keys are recorded; plain typing never is, including characters typed with ⌥. Hide any single shortcut (a stray ⌘Tab) from its chip on the timeline. Needs Accessibility access, which Shotnix asks for the first time — the button switches on by itself once you allow it.
- **Edit the video by editing its words.** In the Script tab's "Edit by text", select words in the transcript and press ⌫ to cut them from the video (⌫ again on crossed-out words puts them back); click a word to jump there, ⌘F to find. **Remove ums** cuts every um and uh in one click (in the transcript's own language), and **Shorten pauses** trims long silences to a breath — but only where nothing happens on screen, so the time you spend clicking through the demo is never cut. Captions drop the words you cut.
- **Better sound.** Separate **Voice** and **Computer sound** levels when you recorded both (so your narration sits over the app's sound), **Enhance voice** (removes background noise and hum and evens out your level, processed on this Mac and kept in sync with the picture), and **Even out loudness** on export (the whole mix lands at −16 LUFS without clipping). Volume and mute changes apply instantly without interrupting the preview.
- **More ways to show your camera.** Blur or remove what's behind you (your video's own background shows through), a **Cutout** look with just you over the screen, and **camera layouts** on their own timeline lane: **Full camera** for talking points (the bubble grows to fill the frame), **Side by side** with the screen, and **Camera hidden** — each eases in and out. One click adds a full-camera intro and outro.
- **Vertical videos that follow you.** Switch a screen recording to 9:16, 4:5, or 1:1 and it fills the frame instead of shrinking into a letterbox: the view pans with your cursor (calmly, and never losing it), while the camera, captions, and shortcuts stay put in the vertical frame. Turn it off from the aspect menu.
- **Crop.** Trim browser chrome or a busy desktop out of any recording: drag the crop frame (with a thirds grid, eight handles, and Free/16:9/4:3/1:1/9:16 locks) over the full, uncropped recording. Cursor, clicks, and zooms follow the crop automatically. Esc cancels, Return keeps it.
- **Start over anytime.** ⌘K → "Start Over from the Original Recording" clears every edit — and ⌘Z brings them all back.
- **Long recordings stay fast.** A 30-minute take with hundreds of zooms, captions, and shortcuts edits as smoothly as a short one.

### Fixed
- **Recordings keep their data when you rename or move them.** Renaming or moving a recording in Finder lost its editable cursor, clicks, shortcuts, camera, and every edit. They now travel with the file. Recordings saved in deep folders (long or non-English paths) no longer lose them either.
- **The editor stays in front after a recording.** It could open, then slip behind the app you'd been recording and need reopening from the menu bar. Opening the Shotnix menu, taking a screenshot, or opening Settings while an editor is open also no longer removes the editor's Dock icon and ⌘-Tab entry.
- **Recordings keep their exact colors.** Reds, greens, and brand colors were slightly shifted when encoded; they now match the screen. Area recordings capture whole pixels at exactly the recorded size (no soft or empty edge on odd-sized selections).
- **Exports look like the preview.** Mid-tones came out lighter than in the editor; exported videos now match it.
- **GIF export works at any length.** It failed with "Could not write the GIF" unless the video's length happened to be a whole number of frames.
- **Updates install again on macOS 26.** After downloading an update, installing could fail with "An error occurred while running the updater": Shotnix's identifier ends in ".app", so macOS mistook the updater's working folder for an app and blocked the installer from writing to it. The built-in updater (now Sparkle 2.10) uses a folder macOS doesn't confuse with an app. If an older version still fails to update, download the latest version from shotnix.com and replace the app.

## [0.22.0-beta] - 2026-09-19

### Added
- **Post-capture thumbnails stack** — take several screenshots in a row and the thumbnails pile into a tidy column instead of covering each other: each new capture lands on top of the pile. Dismiss any card (timeout, swipe, Esc, or an action) and the cards above drop down into the freed space with a soft landing. Each screen keeps its own pile, capped at five — beyond that the oldest card bows out. Hover-pause still works per card, even when a card slides under (or away from) a stationary cursor.

### Fixed
- **Swipe-dismiss actually slides now** — the overlay's swipe-away animation silently never moved the window (only the fade ran) because window origin isn't animatable on macOS; the card now visibly slides off toward the swipe direction.

## [0.21.1-beta] - 2026-09-19

### Changed
- **The Select tool got a proper pointer icon** — the old diagonal-arrows glyph read as "resize", so nobody recognized it as Select.

### Fixed
- **Switching tools no longer spawns a surprise text annotation** — an in-progress text field from the Text tool used to stay open across a tool switch and silently commit on the next canvas click, so clicking with Select appeared to create a text out of nowhere. The field now commits (or, if empty, disappears) the moment the tool changes.

## [0.21.0-beta] - 2026-09-19

### Added
- **Recorded clicks are now editable** — a new Clicks lane on the editor timeline shows every recorded click: tap a marker to select it (and jump there), drag to retime it, press Delete to remove it (undoable). Ripples, spotlights, and the next Auto Zoom run follow the edited list.
- **Preview mute button** — a speaker toggle next to the timeline zoom controls silences the editor preview while you review a recording. It never touches the export audio or per-clip mutes. Press M (with no clip selected) to toggle it from the keyboard.
- **Callouts are editable right on the video stage** — highlight, arrow, text, and redact overlays were render-only: clicking one just seeked the video, and position/size could only be nudged from inspector sliders. Now clicking a callout selects it (dashed border + corner handles), dragging moves it, dragging a corner resizes it with the opposite corner anchored, and Delete removes it — each gesture is a single undo step, clamped to the stage, and the preview position matches the export exactly.
- **Effects lane shows duration pills** — each callout is now a color-coded block spanning exactly when it's on screen, instead of a dot at its start time. Drag the pill to move the whole window, drag either edge grip to set when it appears and disappears (snapping to clips, clicks, and other effects), click to select and jump there. One undo step per gesture; timing survives cuts and clip speed changes because windows are stored in source time.

### Removed
- **Copy-video-path button** — the doc-on-doc icon next to Reveal Video in the editor header copied the raw source file path, which nobody needs; Reveal in Finder covers the real use case.

### Changed
- **Timeline redesigned as a pro editing surface** — the boxy per-lane containers and label column are gone; the timeline is now a flat surface with self-describing blocks. Zoom moves are labeled blocks ("1.8×") you drag directly, with compact "1×" chips where the camera resets; callouts are color-coded duration pills; clicks are dots on a hairline; and the big clip strip anchors the bottom under a cleaner ruler and a proper playhead grabber. Rows appear only when they have content, so a simple recording gets a simple timeline, and every marker explains itself on hover.
- **Timeline drags are now precise and undoable** — dragging a zoom block or click dot used to compound its own movement mid-drag (the further you dragged, the faster it ran away) and left nothing on the undo stack. Drags now measure from the gesture's origin and each full drag is exactly one ⌘Z step.
- **Dragging no longer shakes** — while an object moved, snapping still counted the object's own start/end as snap targets, so every tick pulled it back toward where it already was and the drag visibly juddered. A dragged object's own snap points are now excluded; snapping to clips, clicks, and *other* effects still works.
- **Callouts live on real timeline lanes** — overlapping effects used to render on top of each other; now each callout has its own lane, and you can drag a pill up or down to move it to another lane deliberately. Lanes are stable while you drag horizontally (no more re-shuffling under the cursor — the source of the shaking and flashing), conflicts spread onto free lanes and empty lanes compact away when you let go, and the timeline grows to fit. Old drafts pick up lanes automatically on load.
- **Annotations are grabbable with any tool** — clicking an existing highlight, arrow, box, or step while a drawing tool is active now selects and moves it (with resize/endpoint handles), instead of silently drawing a new shape on top — no need to find the Select tool first. Newly drawn annotations select themselves so their handles are visible immediately. Drawing still starts anywhere that isn't an object; freehand always draws, and the text/step tools only grab their own kind so you can still place labels inside shapes.
- **The annotation editor shows you what's draggable** — hovering any annotation outlines it faintly and switches the pointer to an open hand (closed hand while dragging, resize arrows over edge handles, a pointing hand over arrow/line endpoints). Double-clicking a text annotation reopens it for editing in place, keeping its color and size — clearing the text deletes it. The first click into an unfocused editor window now acts immediately instead of just focusing the window.

### Fixed
- **Pressing ⌘X/⌘C with the post-capture thumbnail focused froze the entire app** — the Edit menu's key replay could bounce a shortcut back into menu routing forever when a window was its own key responder, livelocking the main thread until force-quit. The replay now refuses window-as-responder targets and guards against re-entry.
- **Shotnix can screenshot its own windows again** — excluding the app's floating chrome (toasts, overlays, pins) from captures also made the video editor, annotation editor, history, and preferences windows invisible to screenshots. Real titled windows are now excepted back into the capture; only the chrome stays excluded.
- **Area recordings no longer look blurry in the editor and exports** — small recordings (especially from non-Retina displays) were stretched to fill a fixed 1920×1080 canvas, and auto-zoom magnified the stretch further. The canvas now shrinks to match small sources so the video renders at native 1:1 pixels; large captures keep the full canvas as before.
- **Capture feedback appears before you move the mouse** — pressing a capture hotkey now immediately shows the crosshair (or the window highlight) at the cursor's current position and switches the pointer to a crosshair. Previously everything waited for the first mouse movement, so a stationary user saw nothing and assumed capture hadn't started.

## [0.20.5-beta] - 2026-09-14

### Added
- **Menu bar overflow rescue** — on crowded menu bars (especially notched MacBooks) macOS silently hides status icons, and Shotnix looked like it never launched. Now the app detects it: a one-time toast explains the icon is hidden and that hotkeys still work (click it for the menu), relaunching the app from Spotlight/Finder opens the command center as a floating panel instead of doing nothing, and a new assignable "Open Command Center" shortcut summons the menu without the icon at all.

## [0.20.4-beta] - 2026-09-14

### Changed
- **Command center opens instantly** — the menu's interface is built once at launch and reused (instead of rebuilt on every open), and the popover's sluggish zoom animation is gone: click the icon and the menu is simply there. Problem tiles carry proper warning badges (yellow triangle / red octagon) with state-tinted styling instead of a recolored feature icon.
- **Command center slimmed down and smoothed out** — the Health section collapses to a single quiet "Everything is ready" line when nothing needs attention, and problem tiles now span the full menu width so nothing truncates ("Apple Sho…", "Conflict det…", "Updat…" are gone). The always-disabled Cancel Recording row and closed-editor rows are hidden until they're actionable, Capture All Displays no longer takes a menu row, and the thick legacy scrollbar is gone for good — the menu scrolls bar-free with native elastic feel and soft edge fades (an AppKit-level fix, since macOS ignores SwiftUI's indicator hiding whenever a mouse is connected).

### Fixed
- **Exported cursor now follows the recorded timestamps** — with Smooth Cursor on, exports animated the cursor in "paced" mode, which ignores keyframe timing entirely and drifted the cursor uniformly across the clip, out of sync with clicks, zooms, and the preview. Smoothing now uses cubic interpolation that honors the real timeline. Found by frame-diffing a real exported file against the editor preview.
- **Export save panel default filename** no longer reads "Shotnix Demo Shotnix …".

## [0.20.3-beta] - 2026-09-14

### Fixed
- **Health no longer nags about optional shortcuts** — the menu bar Health tile showed a permanent yellow "7/12 configured · Fix" because Timed Capture and the four Recording shortcuts ship unassigned by design. Opt-in shortcuts no longer count against health: a fresh install now reads green "Ready · 5 optional off", and yellow only appears when a core shortcut with a factory default is actually missing.

## [0.20.2-beta] - 2026-09-14

### Changed
- **Post-capture thumbnail fills the card** — the quick-access preview now shows the capture edge-to-edge in a fixed-size card: center-cropped when the shape differs, zoomed to fill when the capture is small. Previews are pre-scaled with high-quality interpolation in the capture's own color space, so small text in menus and dialogs stays crisp instead of going soft.
- **Thumbnail floats higher** — the post-capture overlay now sits comfortably above the bottom edge of the screen instead of hugging the corner.

## [0.20.1-beta] - 2026-09-14

### Fixed
- **Zoom rebuilt on a single scene-camera model** — the editor preview and the export used two different zoom systems (the preview anchor-scaled the video in place, the export re-centered it), so the preview never showed where the camera was going and exports zoomed somewhere else. Both now share one model: the camera zooms the whole composed scene (background and video together), so the point you pick genuinely centers — the background fills the slack near edges — and black regions are impossible. The export animates the identical eased path the preview shows, sampled at 30Hz through cuts and speed changes.
- **Auto-zoom camera no longer darts** — the shot planner allowed transitions as short as 0.18 seconds and pumped the scale down and back up between nearby click bursts, producing quick, jerky camera actions. Every move now gets a real duration (zoom-ins 0.65s, pans 0.55–1.2s scaled by distance — settling a beat late instead of whipping), clicks close together on screen merge into one held shot instead of re-aiming the camera, back-to-back shots glide directly between focus points at hold scale, and zoom-outs are a single smooth motion instead of a two-step stutter.

## [0.20.0-beta] - 2026-09-13

### Added
- **Recordings open already produced** — a fresh recording now lands in the editor with auto-zoom applied: the camera zooms in and follows your recorded clicks with zero editing, ready to export. Undoable, tweakable in the Zoom panel, and can be turned off in Preferences → Recording.
- **GIF export** — the export panel now offers GIF alongside MP4: 15 fps, capped at 1280px wide, looping forever — the format READMEs, pull requests, and chat apps actually embed.
- **Export options** — format, frame rate (30/60 fps), and size (Full/Half) live in the export save panel and are remembered between exports.
- **"Made with Shotnix" end card** — an optional 1.6-second outro on MP4 exports (toggle in the export panel).

### Changed
- **Exports finally match the preview** — video exports now render the same gradient backgrounds the editor shows (instead of a flat color), respect the background blur slider, clip the video to the same rounded corners, and size text callouts with the same width-proportional formula as the preview.

### Fixed
- **Zoom can no longer reveal black beyond the video's edge** — zooming toward a click near a corner used to slide the video inward and expose empty black regions. The camera now clamps to the frame edge (in preview and export), so the zoomed view is always full content.

## [0.19.2-beta] - 2026-09-13

### Added
- **GitHub star nudge** — after the tenth screenshot, a one-time clickable toast asks "Enjoying Shotnix? Click to star it on GitHub". From then on a dismissible line sits at the top of the history panel with Star on GitHub and Not now; either choice retires the nudge for good. The count and state live in UserDefaults and nothing is sent anywhere.

## [0.19.1-beta] - 2026-09-13

### Fixed
- **The app crashed instantly on launch on every Mac except the machine it was built on** (reported as issue #25 against 0.18.0; present in all recent releases). SwiftPM's generated resource-bundle accessor only searched the .app root and the build machine's absolute `.build` path, so the capture-sound bundle lookup fatalErrored at startup for everyone else — local testing never caught it because the build-path fallback exists on the build machine. Shotnix now locates its resource bundle in `Contents/Resources` directly and degrades gracefully if it's missing. The KeyboardShortcuts dependency is vendored with the same one-line fix, since its localization lookup would have hit the identical crash in the Shortcuts preferences pane.

## [0.19.0-beta] - 2026-09-12

### Added
- **True window capture** — window mode now captures the clicked window itself (isolated, nothing overlapping bakes in) with optional transparent padding and a drop shadow (Settings → Screenshots).
- **Timed capture** — select an area, then a cancellable 3/5/10-second countdown runs before the shot; in the menu, with an assignable shortcut, delay configurable in Preferences.
- **Space-drag selection** — holding Space while drag-selecting moves the selection instead of resizing it, matching the native macOS screenshot tool.
- **Menu bar recording indicator** — while recording, the menu bar icon becomes a red dot with a live elapsed timer; left-click stops the recording, right-click still opens the menu.
- **Setup checklist onboarding** — the welcome window is now a live three-step checklist (grant Screen Recording with Quit & Reopen built in, free up Apple's shortcuts, take a test screenshot). It tracks real state, reappears until setup is done or skipped, and finishes by pointing at the menu bar icon.
- **History search** — a search field in the history panel filters captures live by the text inside them (screenshots are OCR-indexed in the background) and by date.
- **Undo delete in history** — deleting a capture moves it to a trash kept for 7 days, with a click-to-undo toast; Clear All is undoable the same way.

### Changed
- **~80ms faster shutter** — the selection overlay no longer waits for the dimming to leave the screen before capturing (Shotnix's own windows are already excluded from captures on macOS 14+). Applies to area, OCR, and barcode captures.
- **Rock-solid recording pipeline** — video and audio buffers are now written on a dedicated queue instead of hopping through the main thread at up to 60fps. Recording no longer stutters or drops frames when you open the menu, hover UI, or the app is otherwise busy.
- **Smooth history scrolling** — grid thumbnails decode off the main thread with an in-memory cache, so scrolling a large library never hitches; the open panel also updates live when captures are added, deleted, or restored anywhere in the app.
- **Video editor scrubbing feels like a real editor** — dragging the playhead now uses chained, keyframe-tolerant seeks (exact on release), the 30Hz playback clock no longer re-renders the entire editor every tick, and timeline snap points are cached instead of recomputed per frame.
- **Screenshots no longer steal focus** — the post-capture overlay is now a non-activating panel: it slides in without interrupting typing in the app you're using. Hovering it engages ⌘C/⌘S/⌘E/Esc without activating Shotnix, and moving the mouse away hands keyboard focus straight back.
- **The crosshair appears instantly** — the selection overlay no longer waits for the frozen screen snapshots; they load in the background and only the magnifier loupe appears a beat later. Window-selection mode skips the snapshots entirely.
- **Smoother post-capture** — clipboard copy and auto-save now encode off the main thread, so the overlay's entrance animation no longer stutters on large captures.
- **Faster window captures** — the isolated window capture reuses the cached window list (refetching only when stale) instead of a fresh 30–100ms system query per shot.
- **⌘⇧3 fullscreen capture is instant again** — no display chooser: it immediately captures the display you're working on (where the mouse is). On multi-monitor setups, "Capture All Displays" is its own menu action.
- **Faster recording window picker** — window previews are captured in parallel instead of one at a time.
- **Choosers open where you are** — the display and window pickers appear on the screen with the mouse instead of always the main display.
- **All Displays capture plays one shutter sound** instead of one per screen.
- **Scrolling capture dedup** — duplicate frames are now detected with a small luminance fingerprint instead of comparing full frame buffers: faster, lighter, and it also catches near-duplicates (cursor blink) the old exact compare missed.

### Fixed
- **History grid corruption after deletes** — recycled tiles no longer carry stale hover effects, and the grid layout is properly invalidated after items are removed.
- **Window-mode selection on secondary displays** — clicking a highlighted window on a non-primary screen captured the wrong region (view-local vs global coordinates).

## [0.18.1-beta] - 2026-09-12

### Fixed
- **Black screenshots on external displays** — capturing an area, window, or fullscreen on a secondary monitor no longer produces an empty black image. The capture engine matched displays by comparing rectangles from two different coordinate systems (AppKit bottom-left vs CoreGraphics top-left), which only agree on the primary display; displays are now matched by their display ID. The same fix applies to screen recordings, scrolling capture, OCR/barcode capture, and the frozen selection preview.

## [0.18.0-beta] - 2026-07-18

### Added
- **Recording hotkeys** — Record Area, Record Window, Record Fullscreen, and Stop Recording can now be assigned global shortcuts in a new Recording section of the Shortcuts preferences, and Escape stops a recording in progress.
- **Fullscreen display chooser** — on multi-monitor setups, fullscreen screenshot now asks which display to capture, including an All Displays option; single-display capture is instant as before.
- **Custom file names** — a new File Name template in Screenshots preferences (date/time tokens with live preview) names every screenshot, recording, and drag export.
- **Copy Text on the overlay** — extract text from a capture directly from the post-capture thumbnail, and click the post-save toast to reveal the saved file in Finder.
- **All barcode types** — barcode scanning now decodes Code 128, EAN, UPC, Aztec, Data Matrix, PDF417 and more (not just QR), and names the detected type in the results window.
- **Annotation editor upgrades** — pinch/⌘+/⌘−/⌘0 canvas zoom with fit-to-window, Shift/Option drawing constraints (squares, circles, 45° arrows, draw-from-center), arrow-key nudging, ⌘S/⌘C/Escape shortcuts, and the editor now remembers your last tool, color, and line width.
- **Video editor transport** — frame-step (,/.), 1-second jumps (Shift+arrows), Home/End, and J/K/L shuttle controls, with shortcuts listed in the command palette.
- **Edit menu** — standard Edit and Window menus so ⌘X/⌘C/⌘V/⌘A/⌘Z work in text fields and save panels.

### Changed
- **Post-capture UI follows the capture** — the quick-access overlay, toasts, and pinned screenshots now appear on the display where the capture happened, and pins open at the exact spot that was captured.
- **The video "Blur" effect is now "Redact"** — it was always an opaque cover, not a blur; it is now named honestly, fully opaque, and holds hard on/off in exports (no fade leaking the covered content).
- **Preview audio matches export** — muted clips and fade ramps are now silent/ramped during editor preview, and export reports audio problems instead of silently dropping tracks.
- **Captures exclude Shotnix** — pinned screenshots, toasts, and HUDs no longer appear inside new captures.

### Fixed
- **Recordings survive errors** — if the screen-capture stream dies mid-recording (display disconnect, sleep), Shotnix now saves everything captured so far instead of discarding the file; disk-full is detected immediately, and recording refuses to start when the disk is critically low.
- **Clipboard safety** — a failed or empty text extraction no longer erases what you had copied, with distinct messages for "failed" vs "no text found".
- **Permission recovery** — the Screen Recording permission alert now offers Open System Settings and Quit & Reopen instead of a dead-end Quit.
- **Cursor timing in the video editor** — click ripples and cursor motion no longer render late relative to the video.
- **Magnifier accuracy** — the selection loupe now samples the correct pixels on secondary and Retina displays.
- **Multi-display selection speed** — the capture crosshair appears faster on multi-monitor setups (screens are snapshotted in parallel).
- **Shortcut-conflict prompt** — declining the Apple-shortcuts takeover is now remembered, and a Restore Apple Shortcuts button was added to preferences.
- **Menu bar icon preference** — the "Show menu bar icon" toggle now works, with a confirmation explaining how to get back (relaunching opens Preferences).

## [0.17.4-beta] - 2026-06-09

### Added
- **Cursor polish pack** — the video editor gains an adjustable cursor size slider, a click spotlight that dims the frame around each click, and an optional motion-blur trail that smears fast cursor moves while keeping slow moves crisp.

### Changed
- **Editors stay reachable** — opening a photo or video editor now gives Shotnix a Dock icon and a ⌘-Tab entry, so you can switch to another app and always return to the editor. The Dock icon appears while either editor is open and disappears once the last one closes; clicking it restores a minimized editor.

## [0.17.3-beta] - 2026-06-08

### Added
- **Video Demo Editor** — recordings can open into a dedicated video editor with a preview stage, frame presets, backgrounds, trim, and MP4 export.
- **Clip timeline** — split at playhead, delete, ripple delete, undo/redo, and selected-clip trim, with a ruler, video/audio track, zoom lane, trim handles, and a full-height playhead.
- **Per-segment speed controls** — 0.5x, 1x, 1.5x, and 2x per clip, plus clip mute and fade-in/fade-out while preserving recorded audio tracks.
- **Premium effects** — text labels, arrows, highlights, and blur boxes exported as callout layers, with auto zoom presets, effect lane markers, smoother cursor interpolation, and social export polish.
- **Command Center video actions** — open a video file or reopen the last recording directly from the menu bar.

### Changed
- **Export pipeline** — exports now stitch multi-segment compositions with cuts, speed, audio, cursor, and zoom mapping into a single MP4.

## [0.16.0-beta] - 2026-05-31

### Added
- **Command Center** — the menu bar dropdown is now an editor-inspired Shotnix command surface with compact groups for health, capture, recording, tools, utilities, and settings.
- **Health status** — Shotnix now surfaces Screen Recording permission, Apple shortcut conflicts, Sparkle updates, save folder writability, shortcut configuration, and current version/build from the menu bar.

### Changed
- **Modern context menus** — Quick Access, History, and pinned screenshot right-click menus now use the shared premium HUD style with icons, grouping, keyboard navigation, and destructive action styling.
- **Modern preferences** — Preferences now use the same compact HUD visual system, with centered tab navigation, consistent dark surfaces, and custom selector controls.
- **Command Center polish** — Capture Area is visually promoted, Health is more compact, settings actions stay pinned in the footer, and recording setup exposes a clear Cancel Recording action.

### Fixed
- **Recording menu state** — Stop Recording now becomes available during active recordings, while recording setup can be cancelled directly from Command Center.

## [0.15.4-beta] - 2026-05-18

### Changed
- **Quick Access thumbnails** — the post-capture thumbnail now keeps a consistent card size while showing the full screenshot over a darker blurred backdrop for a more premium preview.

### Fixed
- **DisplayLink screenshots** — still captures that come back effectively black now retry through a one-frame ScreenCaptureKit stream path, matching the capture route that works on DisplayLink displays.

## [0.15.3-beta] - 2026-05-17

### Added
- **Bundled capture sound** — screenshot captures now use a bundled Shotnix sound effect instead of relying on a macOS system sound ID.

### Fixed
- **Release sound packaging** — the app bundle now includes SwiftPM resources so the capture sound ships with signed builds.

## [0.15.2-beta] - 2026-05-16

### Fixed
- **Quick Access drag-and-drop** — dragging the post-capture thumbnail now exports reliably to Finder and other apps.
- **Overlay action buttons** — Copy and Save remain clickable while thumbnail drag-and-drop stays available from non-button areas.

## [0.15.1-beta] - 2026-05-16

### Changed
- **Annotation editor launch size** — the editor now opens larger by default so captured images start with less scrolling on normal MacBook and desktop displays.
- **Small-screen sizing safety** — the editor still caps its minimum window size to the visible display, preventing oversized windows on accessibility-scaled or low-resolution screens.

### Fixed
- **Crop apply button** — the Crop confirmation button now has enough toolbar width to appear fully instead of clipping at the right edge.

## [0.15.0-beta] - 2026-05-15

### Added
- **First-run onboarding** — Shotnix now guides Screen Recording permission setup and follows with a native shortcut conflict prompt.
- **Ready confirmation** — after setup is complete, Shotnix shows a menu-bar anchored “Shotnix is ready to use!” confirmation.

### Changed
- **Native screenshot shortcuts** — Shotnix can disable conflicting macOS screenshot shortcuts across user and host preference scopes before registering its own capture hotkeys.
- **Overlay default position** — the quick-access thumbnail now defaults to the left side for fresh installs while preserving existing user preferences.

### Fixed
- **Permission handoff** — Screen Recording prompts no longer mark onboarding complete before macOS has registered the permission flow.

## [0.14.1-beta] - 2026-05-14

### Changed
- **Overlay Save flow** — the quick-access Save action now writes directly to the configured Save Location and uses the same immediate confirmation flow as Copy.
- **Record Window quality** — window recordings now use the sharper display-crop pipeline while targeting only the selected window.

## [0.14.0-beta] - 2026-05-12

### Changed
- **Default screenshot copy** — new screenshots are now copied to the clipboard by default, with a Screenshots preference to disable automatic copying.

## [0.13.0-beta] - 2026-05-11

### Changed
- **Capture History redesign** — the history panel now uses a premium dark-glass layout, compact four-column capture cards, smoother preview framing, and refined hover/card polish.

## [0.12.0-beta] - 2026-05-10

### Added
- **Image backdrops** — annotation exports can now use generated image-style backgrounds or a custom user-selected image.

### Changed
- **Editor shell polish** — the annotation editor has a refined stage, floating toolbar dock, compact background popovers, and cleaner toolbar spacing.

### Fixed
- **Editor controls** — numbered markers, color swatches, Background controls, and popover style switching now render cleanly without clipped labels or stale layout.

## [0.11.0-beta] - 2026-05-09

### Added
- **Presentation backdrops** — annotation exports can now include per-image solid or gradient backgrounds with padding, rounded corners, and shadows.

### Fixed
- **Editor export parity** — the annotation editor preview now matches saved and copied output when a backdrop is enabled.
- **Editor save flow** — save panels, copy feedback, and editor restoration are more reliable for the menu bar app lifecycle.
- **Screenshot file promises** — history and overlay drag exports now write PNG data atomically and report encoding failures.

## [0.10.2-beta] - 2026-05-03

### Added
- **Record Window previews** — the Record Window picker now shows premium window preview cards with app icons and clearer target details.

### Fixed
- **Record Window picker polish** — desktop/backstop windows are filtered out and the Select control no longer crowds the scrollbar edge.

## [0.10.1] - 2026-05-03

### Fixed
- **Recording retry** — stopping a recording now clears capture and writer state reliably, so back-to-back recordings and screenshots no longer get stuck.
- **Recording quality** — recordings now preserve Retina-scale capture dimensions and use higher encoder quality for sharper MP4 output.

## [0.10.0-beta] - 2026-05-03

### Added
- **Screen recording** — record an area, selected window, or fullscreen display directly from the menu bar.
- **Recording controls** — choose system audio, microphone input, cursor visibility, quality, and FPS before recording starts.
- **Live recording HUD** — draggable timer island with stop control, active audio state, and live microphone level feedback.

### Fixed
- **Window recording picker** — Record Window now shows a selectable ScreenCaptureKit window list instead of relying on an overlay that blocked clicks on other windows.
- **Recording setup safety** — recording actions are disabled while another recording setup or active recording is in progress.

## [0.9.9-beta] - 2026-05-02

### Added
- **QR code scanning** — scan a selected screen area for QR codes from the Tools menu.
- **Smart QR results** — recognized links, email, phone, SMS, Wi-Fi, and plain text payloads now show friendly fields and explicit actions.

## [0.9.8-beta] - 2026-05-02

### Changed
- **About links** — added Website and Report Issue links next to GitHub so beta users can quickly find the site, source, and issue tracker.
- **Welcome copy** — refreshed the first-launch description to mention annotation, OCR, scrolling capture, pinning, and local history.

## [0.9.7-beta] - 2026-05-01

### Fixed
- **Cmd-Tab visibility** — closing a Shotnix window no longer prematurely drops the app from Cmd-Tab when other Shotnix windows are still open. Replaced hardcoded `NSApp.setActivationPolicy(.prohibited)` calls across the annotation editor, preferences, welcome, history, pinned-window, area-selection, quick-access overlay, and shortcut-permission flows with a centralized helper that only restores background-only mode when no Shotnix windows remain.
- **Annotation editor layout** — the toolbar now reserves space for the macOS traffic-light buttons and enforces a minimum window width, so close/minimize/zoom no longer overlap toolbar controls.
- **Arrow rendering** — arrow shafts now stop short of the arrowhead by half the line width, removing the visible bulge at the tip on thick strokes.

### Changed
- **Multi-screen area capture** — simplified the per-screen freeze-frame capture loop (sequential capture in place of a `TaskGroup`); behavior unchanged but code is easier to follow.

### Internal
- New `ActivationPolicy.swift` helper extends `NSApplication` with `restoreBackgroundOnlyActivationPolicyIfNeeded(excluding:)`, the single source of truth for menu-bar-app activation lifecycle.

## [0.9.6-beta] - 2026-04-29

### Added
- **Fullscreen shortcut alias** — `Cmd + Shift + 3` now triggers Shotnix fullscreen capture when native macOS screenshot shortcuts are disabled, while `Cmd + Shift + 6` remains available.

### Fixed
- **Annotation undo correctness** — moving existing annotations now creates a proper undo checkpoint backed by deep-copied annotation snapshots.
- **Scrolling capture retry after cancel** — canceling scrolling-area selection no longer leaves the controller stuck active.
- **Desktop icon hiding preference** — “Hide desktop icons while capturing” now wraps capture flows and restores Finder state afterward.
- **WebP fallback safety** — unsupported WebP exports now fall back to a real `.png` file instead of writing PNG bytes to a `.webp` filename.

### Changed
- **Performance polish** — reduced annotation redraw work, throttled window-selection hit testing, avoided overlapping scrolling-capture frames, and moved drag file promises off the main queue.
- **Release packaging** — build signing now uses a committed entitlements file with hardened runtime options and no longer strips quarantine from the installed app.

## [0.9.5-beta] - 2026-04-25

### Added
- **Premium branding** — new app icon, menu bar icon, and first-launch welcome screen
- **Adaptive colors** — new `AdaptiveColors` utility for light/dark-aware UI tokens
- **Haptic feedback** — overlay and capture interactions emit subtle haptics on supported trackpads
- **Premium DMG installer** — dark graphite background with inline "INSTALL SHOTNIX" arrow, refined icon spacing, volume icon sourced from `Branding/Shotnix.icns` *(installer-only update; app binary unchanged)*

### Changed
- **Overlay animations** — snappier spring curves and pixel-perfect button alignment
- **Preferences UI** — fully modernized window controller, leaner code, cleaner layout
- **Capture engine** — refactored area/window selection and scrolling capture for clarity and stability
- **History panel** — refined controller and manager (better persistence, smoother grid)
- **Annotation editor** — polished toolbar interactions and window chrome

### Refactored
- **Native macOS APIs** — replaced legacy shell `Process()` calls with native equivalents
- Removed legacy `make-icon.swift` (icon now ships pre-generated under `Branding/`)

## [0.9.4-beta] - 2026-04-14

### Added
- **Numbered step counter annotation** — click-to-place incrementing numbered circles for tutorials and walkthroughs
- `NumberedStepAnnotation` with filled circle, white border, shadow, and centered bold number
- Auto-incrementing via scan of existing steps (`max + 1`); survives undo/redo/delete
- Cached text layout for draw performance
- SF Symbol toolbar icon (`1.circle.fill`) with forgiving circular hit testing

## [0.9.3-beta] - 2026-04-14

### Fixed
- **Annotation editor blank area** — canvas now centers in viewport when window is wider than the image
- **Annotation toolbar clutter** — removed always-visible Undo/Redo/Del buttons (keyboard shortcuts still work: ⌘Z, ⌘⇧Z, Delete); Crop✓ only appears when a crop region is drawn

### Changed
- **Quick access overlay** — refined shadow, corner radius (12px), frosted glass controls, white border for polish
- **Menu bar icon** — switched to `viewfinder` symbol with medium weight for sharper clarity
- **Annotation editor background** — dark gray backdrop instead of system gray for a professional editor feel
- **Overlay context menu** — added Delete option

## [0.9.2-beta] - 2026-04-12

### Fixed
- **Multi-display coordinates** — window capture and coordinate labels now correct on secondary screens
- **Screenshot color accuracy** — uses the display's native calibrated ICC profile
- **DPI metadata** — removed incorrect pHYs chunk; CGImageDestination handles DPI naturally

### Added
- **WebP export** — save screenshots in WebP format (macOS 14+, falls back to PNG on older)
- **First-launch onboarding** — welcome window guides users to grant Screen Recording permission
- **After-capture auto-actions** — auto-copy to clipboard, auto-save to disk (configurable in Preferences)
- **Conditional overlay** — post-capture overlay respects "Show Overlay" preference

## [0.9.1-beta] - 2026-04-12

### Fixed
- **Screenshot quality** — pixel-perfect captures with no CoreGraphics resampling blur
- Correct DPI metadata in PNG/JPEG exports (144 DPI on Retina, 72 on 1x)
- Timestamped filenames — "Shotnix 2026-04-12 at 10.30.48" (prevents conflicts)
- Preferences, history, and annotation windows not coming to front
- Crash guard for empty screen arrays in fullscreen capture
- Async overlay dealloc race in area selection focus callbacks
- Double cleanup race in quick access overlay dismiss
- Silent data loss on disk write failure in history manager
- History panel now restores background-only activation policy on close

### Added
- Auto-detect and disable conflicting macOS native screenshot shortcuts on first launch

## [0.9.0-beta] - 2025-04-08

### Added
- Area, window, fullscreen, previous area, scrolling, and OCR capture
- Full annotation editor with 12 tools (arrows, rectangles, ellipses, lines, freehand, text, highlighter, blur, pixelate, numbered markers, crop)
- Quick access overlay after every capture with copy, save, edit, pin actions
- Keyboard shortcuts on overlay (Cmd+C, Cmd+S, Cmd+E, Escape)
- Right-click context menu on overlay
- Pin screenshots to float on desktop
- Capture history with persistent grid browser
- Global hotkeys (Cmd+Shift+4/5/6/7/O/S)
- Tabbed settings window (General, Shortcuts, Screenshots, About)
- 9 configurable settings (sounds, format, save location, after-capture actions)
- What's New changelog in About tab
- Launch at login support
- Drag-and-drop from overlay to Finder/apps
- Toast notifications for OCR feedback
- Capture flash animation
- Desktop icon hiding during capture

### Known Limitations
- Not notarized (Gatekeeper warning on first launch)
- Multi-display capture coordinates may be incorrect on secondary screens
- Hotkeys are not customizable
- No auto-update mechanism
