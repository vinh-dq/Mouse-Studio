<h1 align="center">Mouse Studio</h1>

<p align="center">
  Make any mouse work the way you do on a Mac: assign actions to buttons, scroll in any direction by dragging,<br>
  smooth the wheel, zoom and swipe Spaces like on a Trackpad.<br>
  <b>English</b> · <a href="README.vi.md">Tiếng Việt</a>
</p>

<p align="center">
  <img src="docs/images/buttons.png" width="420" alt="Buttons tab with the gestures that are set up">
  &nbsp;
  <img src="docs/images/wheel.png" width="420" alt="Scrolling tab: mouse wheel settings">
</p>

Mouse Studio is a small native macOS app (Swift + SwiftUI). It lives in the menu bar, works with any mouse brand,
keeps everything on your Mac. The only thing it can send out is a website's name, to get its logo in the tabs list, and you can turn that off.

## Contents
- [What you can do](#what-you-can-do)
- [Install](#install)
- [Quick start](#quick-start)
- [The settings, tab by tab](#the-settings-tab-by-tab)
- [The default setup](#the-default-setup)
- [Tips and troubleshooting](#tips-and-troubleshooting)
- [Privacy and safety](#privacy-and-safety)
- [Build from source](#build-from-source)

## What you can do

| Feature | In one sentence |
|---|---|
| **Button gestures** | Give any mouse button an action: click, double-click, hold, drag, or turn the wheel while holding it. |
| **Drag Scroll** | Hold a button and move the mouse to scroll in any direction, with Trackpad-style momentum. |
| **Spaces & Mission Control** | Hold a button and drag: desktops follow your hand, just like a three-finger swipe. |
| **Smooth wheel** | Reverse the direction, change the speed and acceleration, and glide each notch like a Trackpad. |
| **Zoom with the wheel** | Hold a button (or ⌘) and turn the wheel to pinch-zoom in Preview, Photos, Maps, browsers and more. |
| **Keys while scrolling** | ⇧ scrolls sideways, ⌘ zooms, ⌃ scrolls faster, ⌥ scrolls precisely (all changeable). |
| **Leave some apps alone** | Turn Mouse Studio off in games, remote desktops and virtual machines. |
| **Find Windows** | Hold Right Option, type part of a window's title, let go to jump there. A clean list with previews. |
| **Find Tabs** | Press ⇥ in the list (or use the tabs shortcut) to search the tabs of Safari, Chrome and other Chromium browsers, and jump to the exact tab. |
| **Keyboard lock** | Switch off the Mac's own keyboard so an external keyboard can rest on top of it, or to wipe it clean. The external keyboard, mouse and trackpad keep working. |
| **Per-mouse settings** | Switch Mouse Studio off for one mouse, or give it its own speed and Drag Scroll settings. |
| **Menu bar** | Pause, reverse the scroll direction or skip the app in front with one click. |
| **English and Vietnamese** | Pick the language in General. |

## Install

1. Download `Mouse-Studio-<version>.zip` from the [Releases](https://github.com/vinh-dq/Mouse-Studio/releases) page and unzip it.
2. Drag **Mouse Studio.app** into your **Applications** folder.
3. Open it. The app is not notarized by Apple yet, so macOS may say it can't verify the developer:
   right-click the app → **Open** → **Open**, or run
   `xattr -dr com.apple.quarantine "/Applications/Mouse Studio.app"` once in Terminal.
4. When asked, allow **Accessibility** in **System Settings → Privacy & Security → Accessibility**.
   Without it macOS does not let any app read or replace mouse buttons, and Mouse Studio stays idle.

Requirements: macOS 14 or later, Apple silicon Mac.

## Quick start

1. Open **Mouse Studio** and check that **General** says **Active**.
2. Open the **Buttons** tab, move the pointer over **Add a gesture** and press the mouse button you want to customize.
   Mouse Studio recognises the button by itself, so you never need to know its number.
3. Pick **how** you press it (click, hold, drag…) and **what** it should do, then **Add Gesture**.
4. Try it. Changes apply immediately and are saved automatically.

## The settings, tab by tab

### General
<img src="docs/images/general.png" width="440" align="right" alt="General tab">

- **On/off switch** – turning it off gives your mouse back to macOS immediately.
- **Open at login** – start Mouse Studio when you sign in.
- **Language** – English, Vietnamese or automatic (follows macOS). Restart the app to apply.
- **Smooth zoom and Spaces swipe** – these use parts of macOS that Apple doesn't document. If a macOS update ever breaks them,
  turn this off: zoom then uses ⌘+ / ⌘− and Spaces use their keyboard shortcuts.
- **Copy Recent Mouse Events** – copies a short log of recent button, wheel and zoom events to share when something misbehaves
  (button numbers, scroll amounts and the app a zoom went to; never pointer positions, typed keys or screen contents).
- **Export / Import / Reset configuration** – back up your setup, move it to another Mac, or go back to the defaults.
  Script gestures arrive switched off when you import.

<br clear="all">

### Buttons
<img src="docs/images/buttons.png" width="440" align="right" alt="Buttons tab">

Every gesture is one row: **how you press** the button → **what happens**.

**How you press** (the "When I" choices):
- **Click**, **Double Click**, **Hold**
- **Click and Drag** – hold the button and move the mouse
- **Click and Scroll** – hold the button and turn the wheel

Hold **⌘ ⌥ ⌃ ⇧** while you press to make combinations (for example *Left button + ⌃ + drag*).

**What happens** – pick from groups:
- **Mouse** – middle click, or do nothing
- **Navigate** – Back, Forward, move to the Space on the left or right
- **macOS** – Mission Control, App Exposé, Show Desktop, Launchpad, previous app, minimize or close the window
- **Media** – volume, mute, play/pause, next/previous track
- **Custom** – a keyboard shortcut, open an app, open a link, or run a shell command
- Continuous actions: **Drag Scroll**, **Spaces & Mission Control** (drag), **Zoom In or Out** and **Adjust Volume** (scroll)

Use the switch on a row to turn a gesture off without deleting it, and the bin to remove it.

> The left and right buttons always need a key held with them (⌘ ⌥ ⌃ ⇧), and double-click is never remapped on them,
> so you can't lock yourself out and opening files keeps working.

<br clear="all">

### Scrolling
Three pages, switched with the pill at the top.

**Mouse Wheel**
<img src="docs/images/wheel.png" width="440" align="right" alt="Scrolling tab, Mouse Wheel page">

- **Smooth scrolling / Smoothness** – glide each notch to a stop, like a Trackpad.
- **Speed** – how far each notch scrolls.
- **Acceleration** – at 0% every notch is equal; raise it so quick spins travel further.
- **Zoom step** – how much each wheel click zooms while you hold a zoom button or key. Every click counts, so five quick clicks zoom five steps.
- **Direction** – reverse vertical and horizontal scrolling for the wheel (Trackpad and Magic Mouse are never touched).
- **Hold a Key While Scrolling** – click a box, hold the keys you want, let go. Four jobs: scroll sideways, zoom, scroll swiftly (×2), scroll precisely (×0.3).

<br clear="all">

**Drag Scroll**
<img src="docs/images/drag.png" width="440" align="right" alt="Scrolling tab, Drag Scroll page">

Hold a trigger button and move the mouse to scroll in any direction. Flick and let go to keep gliding.
- **Triggers** – the buttons that start Drag Scroll. Add one with **Add Trigger…**, then press the button.
- **Speed** – overall sensitivity, plus separate horizontal and vertical speed.
- **Feel** – smoothness and momentum (how far it keeps gliding after you let go).
- **Behavior** – content follows the mouse or the opposite way, lock to one axis, freeze the pointer while scrolling.

<br clear="all">

**Spaces**
<img src="docs/images/spaces.png" width="440" align="right" alt="Scrolling tab, Spaces page">

How far the desktops move for each bit of mouse movement. Lower is slower and gentler. Use it with a
**Spaces & Mission Control** gesture: drag left or right to move between Spaces, up for Mission Control, down for App Exposé.

<br clear="all">

### Windows
<img src="docs/images/windows.png" width="440" align="right" alt="Windows tab">

Hold **Right Option** (or Left Option, Right Command, Right Control: your choice) for a quarter of a second and a list of every open window appears.
Or record a **shortcut** that opens the list and keeps it open: type, press ↩ to switch, esc to close.
Type part of an app name or a title (accents don't matter: `cua so` finds “Cửa sổ”), then let go of the key to switch.
A quick tap, or any other key pressed sooner, still belongs to your app.

<br clear="all">

<img src="docs/images/finder-guide.gif" width="640" alt="Animation: find a window, go to a desktop from the map, drag a window to another desktop, add and remove desktops, act on a window, search tabs">

<img src="docs/images/finder-search.png" width="640" alt="The window list, filtered by typing">

Each window shows which desktop (and display) it is on. The letters you typed are highlighted, and the windows you pick for a text move up next time (switch it off with **Remember my choices**).
Windows are cards with a picture each, grouped by desktop in columns, side by side. Choose the **Card size** (large, medium or small: 1 to 3 to a row in each desktop) in **Windows → Look**. Rest the pointer on a card and it grows in place, with its whole title (not with Large cards, which are big enough). If that is tiring, turn off **Enlarge the window under the pointer** in the same place: pointing then only selects, and shows a title that was cut short in full.

<img src="docs/images/finder-cards.png" width="640" alt="The window list as cards">

| Key | What it does |
|---|---|
| letters | Filter by app name and window title |
| ⌘A · ⌘C · ⌘X · ⌘V | Select all, copy, cut, paste the typed text |
| ⌫ · ⌥⌫ · ⌘⌫ | Erase a character · the last word · everything |
| ← → ↑ ↓ | Choose a window (or move the pointer over one) |
| ⇥ | Switch between windows and browser tabs |
| ⌘W (in the tabs) | Close the chosen tab |
| ⌘W · ⌘M | Close · minimize the chosen window |
| ⌘Q · ⌘H | Quit · hide its app |
| Space (nothing typed) · ⌘K | Actions on the chosen window |
| ⌥1 to ⌥9 | Go to that desktop (when the list was opened with the shortcut) |
| ↩ · esc | Switch right away · cancel |

While you hold the key that opened the list, it doesn't count as a modifier: ⌫ still erases one character. For ⌥⌫, ⌘A and the like, use the ⌥ or ⌘ on the other side.

Letting go of the key switches only if you typed, chose or looked at a window; otherwise the list just closes.
Pictures of the windows need **Screen Recording** access; without it the list shows app icons. Mouse Studio only reads
titles and takes the pictures while the list is open; the last pictures stay in memory (never on disk) so the next opening shows them at once. Windows on other desktops are listed when Screen Recording is allowed.
You can also open the list with any mouse button: add a gesture and choose **Find Window**.

**Desktops.** With more than one desktop (or display), the list is grouped by desktop in Mission Control's order, three
columns in view. In the tabs list a desktop holds your browser windows with their
tabs. Names are shown whole, over up to two lines. When you type, what doesn't match fades but stays in view, and a desktop
with nothing listed shrinks to its title. A browser window's desktop is found from where the window is on screen; one that
can't be matched is listed first, under "Unknown desktop", and a minimized one under "Minimized or hidden".

**The map of desktops.** Under the columns every desktop is a small screen with its own wallpaper and a little dock of the
apps on it (a number means several windows). While you type, desktops with no match step back.

<img src="docs/images/finder-map.png" width="640" alt="The map of desktops, with the pointer on Desktop 2: its dock shows every app">

| Do this | What happens |
|---|---|
| Point at a desktop | It grows, its dock opens to show every app, and its column comes into view |
| Click a desktop | Go there, even when it is empty |
| Click an app's icon | Go there, with that app in front |
| Drop a window on it | The window moves there |
| Click **+** (macOS 27) | Add a desktop |
| Drag a desktop sideways (macOS 27) | Put it in another place, or on another display with its windows |
| Point at a desktop and click **×** (macOS 27) | Remove it. Its windows go to the desktop on its left (from the first one, to its right); with windows on it, click twice |

The wallpapers need **Screen Recording** access; without it the screens are plain. macOS only lets Mission Control add and
remove desktops, so Mouse Studio opens it for a moment behind a still picture of the screen and presses its buttons. With several displays,
each group carries the name of its display, and the last desktop of a display stays there. All of this relies on private macOS calls, so a macOS update can break it.

**Move a window to another desktop** (macOS 27): drag its card onto another desktop, on this display or another one. The
list stays open, so you can put several windows in order, and you stay on the desktop you were on. Hold the card at the
left or right edge to reach desktops out of view; let go outside the desktops, or press Esc, to cancel. An app with only
the one window moves straight away. Otherwise macOS has to change desktops for about a second to take it there: with
Screen Recording allowed a still picture of the screen is held over that, so only the card is seen to move; without it
the desktops are seen to slide past. It needs
**Move left a space** and **Move right a space** switched on in System Settings → Keyboard → Keyboard Shortcuts → Mission
Control (they are by default). Full screen, minimized, hidden and "all desktops" windows stay where they are. The card you moved stands first on its new desktop, marked "Just moved", while the other cards keep their places; it stays first until you use that window. This relies
on private macOS calls, so a macOS update can break it.

**Actions on a window.** Right-click a card (or Control-click it, or press Space on the chosen one while nothing is typed, ⌘K at any time) for a small bar under the
card: minimize the window, hide its app, close it, close the app's other windows, or quit the app. Choose with the mouse, or with
the arrow keys and ↩. Anything that takes more than that one window has to be chosen twice. It works for windows on other
desktops without going there.

#### Find Tabs

<img src="docs/images/finder-tabs.png" width="640" alt="The tab list, grouped by browser window">

The same list can search the **tabs of your browsers**: Safari and Chromium browsers (Chrome, Edge, Brave, Vivaldi, Opera, Arc).
Pick the way that suits you; they never get in each other's way:

| Do this | What happens |
|---|---|
| Press **⇥** (Tab) | Switches between windows and tabs, back and forth (what you typed stays). Choose with the arrow keys. |
| Click **Windows** or **Tabs** in the search line | Same switch, with the mouse. |
| Press the **tabs shortcut** (record it in Windows → Find Tabs) | Opens the list straight on the tabs. Press it again to close, or from the windows list to switch to the tabs. |

Holding the key and the windows shortcut open only the windows; pressing the windows shortcut again closes the list. The two shortcuts must be different. The hold key has its own switch in **Windows → Find Windows**: turning it off leaves both shortcuts working.
Tabs are grouped by browser window (the window you are in first), the current tab of each window is marked with a blue bar, and the list opens on the tab you are in.
While you type, the best matches come first across all windows; the search looks at the title **and** the address (`docs sheets`, `github pulls`).
<img src="docs/images/finder-tabs-search.png" width="640" alt="The tab list, filtered by typing">

Press ↩ and Mouse Studio selects that very tab, raises its window and goes to the desktop it is on. Tabs of private windows are listed, but what you pick there is never remembered.

macOS asks once for each browser whether Mouse Studio may control it (**Automation**). Mouse Studio only reads titles and addresses while the list is open and does not save them. Website logos are the one exception: the site's name (such as `docs.google.com`, never the full address, never from a private window) is sent once to Google's favicon service, and the logo is kept in `~/Library/Caches` so that site is not asked about again. Turn this off with **Show website logos** in **Windows → Find Tabs**; tabs then show a letter.
If you said no, the list tells you and the **Open Settings** link takes you to Privacy & Security → Automation. Firefox can't be searched: it doesn't offer a way to read its tabs.

### Keyboard
Switches off the **keyboard of this Mac** (not an external one), so you can rest an external keyboard on top of it, or wipe it clean without typing anything by accident.
- Turn it on with the **switch**, from the **menu bar** (**Lock Built-in Keyboard**), or with the **shortcut** (default ⌃⌥⌘L).
- An external keyboard (cable, Bluetooth, wireless), the mouse and the trackpad keep working. The power button and Touch ID are not affected.
- **To unlock:** the menu bar icon (it shows a padlock while locked), the shortcut on an external keyboard, or lock and unlock the Mac (the keyboard works again straight away, so a password can be typed).
- If the external keyboard disconnects, the Mac's keyboard **stays locked** and a short notice tells you how to unlock.
- The lock is never saved: Mouse Studio always starts unlocked. Quitting Mouse Studio unlocks.
- Needs **Input Monitoring** (asked for the first time you lock) besides Accessibility, to tell the two keyboards apart. Mouse Studio never records what you type.

### Apps
<img src="docs/images/apps.png" width="440" align="right" alt="Apps tab">

Apps in this list get your mouse exactly as macOS delivers it while they are in front: no gestures, no smooth scrolling, no zoom.
Good for games, remote desktops and virtual machines.
Add an app with **Choose App…** or **Add a Running App**, or from the menu bar with **Leave <app> Alone**.

<br clear="all">

### Devices
<img src="docs/images/devices.png" width="440" align="right" alt="Devices tab with one mouse expanded">

Every mouse you use shows up here (press a button or turn the wheel on it; the one used last is on top).
- The **switch** turns Mouse Studio off for that mouse completely.
- Open the **arrow** to give the mouse **its own wheel settings** (speed, acceleration, direction) and/or **its own Drag Scroll settings**.
- Mice without their own settings use the shared ones from Scrolling.
- Trackpads and Magic Mouse are never listed and never changed.

<br clear="all">

### Menu bar
<img src="docs/images/menu.png" width="260" align="right" alt="The menu bar menu">

Click the mouse icon in the menu bar for quick switches: enable or pause Mouse Studio, reverse the scroll direction, turn smooth
scrolling on or off, leave the app in front alone, open the settings, copy the recent events, quit.

<br clear="all">

## The default setup

A fresh install starts with this setup (you can change everything):

| You do | Mouse Studio does |
|---|---|
| Hold **Button 4** or **Button 5** and move the mouse | **Drag Scroll** |
| Hold **Button 4** or **Button 5** and turn the wheel | **Zoom** in or out |
| Hold the **middle button** and drag | **Spaces & Mission Control** swipe |
| Hold **left button + ⌃** and drag | **Drag Scroll** |
| Hold **left button + ⌘** and drag | **Spaces & Mission Control** swipe |
| Turn the wheel | Smooth, reversed vertical scrolling |
| Hold **⇧ / ⌘ / ⌃ / ⌥** and turn the wheel | Scroll sideways / zoom / scroll faster / scroll precisely |

## Tips and troubleshooting

- **Nothing happens.** Check **General** says *Active* and that Mouse Studio is allowed in *Privacy & Security → Accessibility*.
  If you rebuilt or replaced the app, remove it from that list and add it again.
- **A button does the wrong thing.** Open **Buttons** and look at that button's rows; a plain click on a button that only has a drag gesture still works as a normal click.
- **Zoom is odd in one app.** Open **General → Copy Recent Mouse Events** right after it happens and read the `zoom target` line: it
  tells you which app got the zoom and how. Browsers' pinch-zoom has a floor of 100% (it is a zoom of the picture of the page,
  not the page size): use a gesture with **Zoom In** / **Zoom Out** (⌘+ / ⌘−) for page zoom.
- **A game or remote desktop misbehaves.** Add it in **Apps**.
- **Something broke after a macOS update.** Turn off **General → Smooth zoom and Spaces swipe**.
- **Sharing a problem.** Paste the output of **Copy Recent Mouse Events**; it contains no keystrokes or pointer positions.

## Privacy and safety

- The only network use is the website logos for the tabs list (site name only, once per site, off with **Show website logos**). Settings are stored in `~/Library/Application Support/Mouse Studio` (readable only by you).
- A press that Mouse Studio swallows always has its release swallowed too, so buttons can't get stuck.
- Left and right buttons need a modifier key; double-click is never remapped on them.
- Modifier keys must match exactly; with no matching gesture the mouse is not touched.
- If macOS switches the event tap off, or after the Mac wakes up, state is reset and rebuilt.
- Script gestures are never switched on by an import, and switching one on asks for confirmation. A script is stopped after 30 seconds.
- While locked, Shift, ⌘, ⌥, ⌃ and Fn held on the Mac's keyboard are also removed from clicks, scrolls and the other keyboard's typing, and its Caps Lock is put back.
- The keyboard lock only drops key presses of the Mac's own keyboard; nothing typed is stored or sent. A key release always passes, so no key or modifier can stay stuck.
- Letting go of Drag Scroll after a flick keeps the content gliding; touching the mouse again stops it.

More detail: [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) and [docs/TECH_REVIEW.md](docs/TECH_REVIEW.md).

## Build from source

Needs only the Xcode Command Line Tools (full Xcode is not required).

```sh
./scripts/build_app.sh          # builds build/Mouse Studio.app
open "build/Mouse Studio.app"
swift test -Xswiftc -plugin-path -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing   # unit tests
```

- With only the Command Line Tools, `swift test` needs the `-plugin-path` flag shown above, otherwise it may report "TestingMacros plugin not found".
- Always launch the built `.app`, not the bare executable, so the Accessibility permission attaches to the app.
- `UI/LocalState.swift` replaces `@State` because the SDK's `@State` macro plugin ships only with full Xcode.
- Translations live in `Resources/vi.lproj/Localizable.strings`, generated by `scripts/vi_strings.py`; a test keeps every `%@` / `%lld` placeholder intact.
- Smooth pinch zoom and the Spaces swipe use undocumented macOS behaviour (see the notes in `docs/ARCHITECTURE.md`); they may need updates after macOS releases.
