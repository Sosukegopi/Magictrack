# MagicTrack Manual QA & Verification Checklist

Use this step-by-step checklist to verify **MagicTrack** (`dist/MagicTrack.app`) on real hardware (MacBook built-in Force Touch / Multi-Touch trackpad and/or Apple Magic Trackpad) across macOS 13 Ventura through macOS 26.

---

## Pre-Flight Preparation

1. Build or locate the signed universal bundle:
   ```bash
   ./scripts/build_app.sh
   ```
2. If testing from an iCloud Drive workspace where FileProvider attaches `com.apple.FinderInfo`, copy the bundle to `/Applications` (or `/tmp/magictrack-tmp/stage/MagicTrack.app`) and clear extended attributes if needed:
   ```bash
   ditto --noextattr --norsrc dist/MagicTrack.app /Applications/MagicTrack.app
   xattr -cr /Applications/MagicTrack.app
   ```
3. Launch `/Applications/MagicTrack.app` (or `open dist/MagicTrack.app`).

---

## 1. First Launch & Permissions Onboarding

- [ ] **Regular Dock App Presence**: Confirm MagicTrack appears in the **macOS Dock** with an active running indicator, opens its main window (`MagicTrack`, `NavigationSplitView` sidebar + detail pane), and does **not** add an unwanted menu-bar extra.
- [ ] **Sidebar Warning Badge**: Before permissions are granted, confirm an orange warning triangle appears next to **Permissions** in the sidebar and a `"Permissions Needed"` banner appears on **Overview** with an **Open Permissions** button.
- [ ] **Accessibility Permission Onboarding**:
  1. Navigate to **Permissions** in the sidebar.
  2. Confirm **Accessibility** displays `"Not Granted"` / `"Action Needed"` when untrusted.
  3. Click **Request Accessibility** (or **Open System Settings**) to open **System Settings → Privacy & Security → Accessibility**.
  4. Enable the toggle for **MagicTrack**.
  5. Return to MagicTrack (status auto-refreshes every 2 seconds, or click **Refresh**): confirm the **Accessibility** card turns green (`"Granted"` / `"Active"`).
- [ ] **Post-Event Access Onboarding**:
  1. In **Permissions**, inspect the **Post-Event Access** card.
  2. If `"Not Granted"`, click **Request Post-Event Access** (or **Open System Settings**) and allow **MagicTrack** under **Input Monitoring / Post-Event Access** if prompted by macOS.
  3. Click **Refresh** (or relaunch if macOS requires it) and confirm **Post-Event Access** shows `"Granted"` / `"Active"` and the sidebar warning badge disappears.
- [ ] **First-Run Config Creation & Permissions**:
  1. Modify any setting (e.g., toggle a slider off and back on).
  2. In Terminal, verify `~/Library/Application Support/MagicTrack` has mode `drwx------` (`0700`) and `config.json` has mode `-rw-------` (`0600`):
     ```bash
     ls -ld "$HOME/Library/Application Support/MagicTrack"
     ls -l "$HOME/Library/Application Support/MagicTrack/config.json"
     ```

---

## 2. Critical Zero-Interference Check (No Modifier Held)

> **Pass Criterion:** With MagicTrack running and **no activation modifier held**, the trackpad must behave **100% identically to stock macOS** with zero lag, swallowed clicks, or altered gestures.

Release all modifier keys (confirm the sidebar footer says **`Ready`** — `Hold ⌥ to activate`, and the Overview pill says `Hold ⌥`), then verify every native gesture:

- [ ] **1-Finger Pointing**: Move cursor smoothly across all edges, corners, top row, and center of the trackpad — cursor never stalls or jumps when crossing MagicTrack zone boundaries.
- [ ] **1-Finger Tap-to-Click & Physical Click**: Tap and click UI buttons, text fields, and links in Finder/Safari while touching the trackpad's top row, corners, left/right strips, and center.
- [ ] **1-Finger Click-and-Drag / Text Selection**: Click and drag a window title bar and highlight text across paragraphs.
- [ ] **2-Finger Scroll & Momentum**: Scroll vertically and horizontally in a browser or long document (including starting the 2-finger scroll near the left or right edge of the trackpad) — verify smooth native scrolling and momentum, with **no** brightness/volume/backlight/scrub changes.
- [ ] **2-Finger Right-Click (Secondary Click)**: Two-finger tap/click to open context menus.
- [ ] **2-Finger Pinch-to-Zoom & Rotate**: Pinch in/out on a webpage, PDF, or Preview image.
- [ ] **3-Finger / 4-Finger System Swipes**:
  - Swipe up for **Mission Control**.
  - Swipe down for **App Exposé** (if enabled in macOS Trackpad settings).
  - Swipe left/right to switch **Spaces / Full-Screen Apps**.
  - Pinch thumb and three fingers for **Launchpad / Show Desktop**.
- [ ] **Native Force Click / Look Up**: Deep-press (Force Click) on a word in Safari or Notes with **no modifier held** — verify standard macOS Look Up / Quick Look triggers normally and does **not** fire any MagicTrack top-button action.
- [ ] **Normal Typing & Shortcuts**: Type text and press standard shortcuts (`⌘C`, `⌘V`, `⌘Tab`, `⌥`-character typing like `⌥e` or `⌥3` while **not** touching the trackpad) — verify zero interference with keyboard input.

---

## 3. Modifier-Gated Zones & Changing Activation Modifier

### 3A. Overview Live Trackpad Map & Zone Resizing
1. Open **Overview** in the sidebar.
2. [ ] **Live Contact Dots & Pressure Rings**: Touch the trackpad with 1, 2, and 3 fingers. Confirm numbered contact dots appear in real time (`y=1` nearest the keyboard displays at the top of the map) and pressing harder visibly expands the accent pressure ring around each finger dot.
3. [ ] **Modifier Indicator**: Press and hold **`⌥ Option`**. Confirm:
   - Top-right pill turns green: **`Modifier Held (⌥)`**.
   - Sidebar footer turns green: **`Zones Active`**.
   - Trackpad map border highlights in accent color.
4. [ ] **Pointer Suppression During Active Zone Use**: Ensure **Suppress cursor & clicks during zone interactions** is enabled in **Activation**. While holding **`⌥ Option`**, slide along the left edge or draw in the center pad — confirm the macOS cursor stays still and background windows do not receive stray clicks or drags.
5. [ ] **Draggable Zone Boundary Handles**:
   - Drag the **left vertical handle**, **right vertical handle**, **top horizontal handle**, and **bottom horizontal handle** on the Overview map.
   - Verify the summary bar percentages (**Left Strip**, **Right Strip**, **Top Row**, **Bottom Corners**) update live and clamp safely so zones cannot overlap.
   - Click **Reset Layout** and confirm defaults restore (`Left Strip: 12%`, `Right Strip: 12%`, `Top Row: 18%`, `Bottom Corners: 18%`).

### 3B. Changing Activation Modifier & Safety Guards
1. Open **Activation** in the sidebar.
2. [ ] **Empty Modifier Guard**: Attempt to deselect **`⌥ Option`** when it is the only active modifier — confirm MagicTrack keeps `⌥` selected and displays `"At Least One Modifier Required"`.
3. [ ] **Command-Alone Warning**: Select **`⌘ Command`** and deselect **`⌥ Option`** — confirm the warning banner `"⌘ Command Alone May Conflict"` appears.
4. [ ] **Multi-Modifier Combination**: Select **`⌃ Control` + `⌥ Option`** (`⌃⌥`).
   - Hold **only `⌥ Option`** and slide on the right edge → verify **nothing** triggers (normal cursor movement).
   - Hold **`⌃ Control` + `⌥ Option`** together and slide on the right edge → verify system volume changes.
5. [ ] **Restore Default**: Click **Use Default (⌥ Option)** and confirm activation returns to **`⌥`**.
6. [ ] **Global Enable Switch**: Toggle **Enable MagicTrack** **OFF**. Hold `⌥ Option` and touch zones — confirm sidebar shows **`Paused`** and all input passes through untouched. Toggle **Enable MagicTrack** back **ON**.

### 3C. Edge Sliders (1-Finger & 2-Finger)
Open **Sliders** and verify **Show floating slider HUD** is enabled. While holding **`⌥ Option`**:

- [ ] **Left Edge · 1-Finger Slide → Built-in Display Brightness + HUD**:
  - Place **1 finger** inside the left edge strip (between top-left and bottom-left corners) and slide vertically up and down.
  - Confirm built-in display brightness increases smoothly when sliding up, decreases when sliding down, and the translucent MagicTrack **floating HUD** shows the updated brightness level.
  - Adjust **Sensitivity** in **Sliders** and confirm response speed scales accordingly.
- [ ] **External Monitor DDC/CI Brightness** *(on Macs connected to a DDC/CI-capable external monitor)*:
  - In **Sliders**, check the availability badge (`DDC Ready (N)` when supported, or `No DDC Display` when none is connected).
  - With **Adjust external displays via DDC/CI** toggled **ON**, hold `⌥ Option` and 1-finger slide on the left edge → confirm external monitor hardware luminance changes smoothly without crashing or stalling UI.
  - Toggle **Adjust external displays via DDC/CI** **OFF** → confirm left-edge slide adjusts only the built-in display (or fallback brightness keys).
- [ ] **Right Edge · 1-Finger Slide → System Volume + HUD**:
  - Hold `⌥ Option`, place **1 finger** in the right edge strip (between top-right and bottom-right corners), and slide up and down.
  - Confirm system output volume rises and falls smoothly via CoreAudio (or media key fallback on fixed-volume outputs like HDMI/DisplayPort without software volume) and the **floating HUD** updates cleanly.
- [ ] **Left Edge · 2-Finger Slide → Keyboard Backlight** *(on supported MacBooks)*:
  - Verify **Diagnostics → Adapter Capabilities → Keyboard Backlight** status:
    - If **Supported**: confirm the **Left Edge · 2-Finger — Keyboard Backlight** card is visible in **Sliders**. Hold `⌥ Option` and slide **2 fingers** vertically along the left edge → confirm keyboard illumination increases/decreases and HUD feedback appears.
    - If **Unavailable** (e.g., desktop Mac with external keyboard lacking backlight): confirm the Keyboard Backlight card is cleanly hidden in **Sliders** and 2-finger left-edge slides do not error.
- [ ] **Right Edge · 2-Finger Slide → Media Scrub**:
  - Start playing audio/video in Music, QuickTime Player, or Podcasts.
  - Hold `⌥ Option` and slide **2 fingers** up on the right edge → confirm Fast Forward media events fire; slide **2 fingers** down → confirm Rewind media events fire.

### 3D. Top Row Buttons (5 vs 6 Buttons, Primary Tap vs Force Press)
1. Open **Buttons** in the sidebar.
2. [ ] **5 vs 6 Button Count Switch**:
   - Switch **Number of Buttons** between **5 Buttons** and **6 Buttons**.
   - Check both the compact preview strip in **Buttons** and the **Overview** trackpad map to confirm the top strip divides evenly into 5 or 6 equal-width buttons between the top corners.
3. [ ] **Primary Tap vs Force Press (Deep Click)**:
   - Configure **Button 1**:
     - **Label**: `Test Btn 1`
     - **Tap**: `System Action` → `Mission Control`
     - **Force Press**: `System Action` → `Show Desktop`
   - Hold **`⌥ Option`** and **lightly tap** Button 1 (top-row leftmost button, just right of Top-Left Corner) → confirm **Mission Control** triggers (and **not** Show Desktop).
   - Hold **`⌥ Option`** and **press firmly (Force Press / deep click)** on Button 1 past the pressure threshold → confirm **Show Desktop** triggers (and primary Tap action does **not** also fire).
   - Adjust **Force-Press Pressure Threshold** slider in **Buttons** and verify higher values require firmer pressure.
4. [ ] **Remaining Top Buttons**: Test tapping Buttons 2–5 (and Button 6 when set to 6 Buttons) while holding `⌥ Option` to verify accurate horizontal hit-testing across the top row.

### 3E. Four Corner Quick Actions
1. Open **Corners** in the sidebar.
2. Assign distinct actions to all four corners, for example:
   - **Top-Left Corner**: `System Action` → `Spotlight`
   - **Top-Right Corner**: `System Action` → `Mission Control`
   - **Bottom-Left Corner**: `Window Action` → `Snap Left`
   - **Bottom-Right Corner**: `Window Action` → `Snap Right`
3. [ ] Hold **`⌥ Option`** and tap **Top-Left**, **Top-Right**, **Bottom-Left**, and **Bottom-Right** corners on the physical trackpad:
   - Confirm each corner fires its assigned quick action cleanly.
   - Confirm tapping inside a corner triggers the **corner action** rather than starting an edge slider (corner priority over edge strips).

### 3F. Center Gesture Pad (Presets, Custom Recording & Dry-Run Test Pad)
1. Open **Gestures** in the sidebar. Ensure **Enable center-pad gesture recognition** and **Show brief toast notification when a gesture is recognized** are toggled **ON**.
2. [ ] **Test Pad (Dry Run — Actions Are Not Executed)**:
   - Enable a few presets (e.g., `Circle`, `Check Mark`, `Arrow Right`, `Z`).
   - Drag with your cursor directly inside the **Test Pad** canvas to draw a circle → confirm `"Match: Circle — XX% confidence"` appears and **no action is executed**.
   - Toggle **Capture Trackpad** **ON** in the Test Pad header, draw a check mark on the physical trackpad → confirm the stroke renders in the Test Pad with its match score without executing its bound action. Toggle **Capture Trackpad** **OFF** when done.
3. [ ] **Built-In Preset Shapes (All 12)**:
   - Bind actions to and test drawing built-in presets in the center pad while holding **`⌥ Option`**:
     - Geometric shapes: **Circle**, **Check Mark**, **X**, **Triangle**
     - Directional chevrons: **Arrow Left** (`<`), **Arrow Right** (`>`), **Arrow Up** (`^`), **Arrow Down** (`v`)
     - Letters: **Z**, **S**, **M**, **L**
   - Confirm recognized strokes display the brief gesture toast (no persistent on-screen ink trail) and execute the bound action.
   - Draw a tiny or random scribble that scores below **Score Threshold** → confirm nothing executes.
4. [ ] **Record a New Custom Gesture (3+ Samples)**:
   - Click **Record New Gesture**.
   - Enter a **Name** (e.g., `Lightning` or `Heart`) and choose an **Action** (e.g., `Window Action` → `Center`).
   - Verify **Save Gesture** remains disabled while fewer than **3 samples** are recorded (`0/3`, `1/3`, `2/3 minimum samples`).
   - Draw the custom shape **3 or more times** directly on the trackpad (or in the sheet canvas). Verify sample thumbnails `#1`, `#2`, `#3` appear and **Undo Last** / **Clear** work if tested.
   - Click **Save Gesture**. Confirm the new gesture appears under **Custom Gestures (1/64)**.
   - Hold **`⌥ Option`** and draw your custom shape in the center pad on the trackpad → confirm MagicTrack recognizes it, shows the toast with your custom gesture name, and executes the assigned action.

---

## 4. Every `ActionKind` Category Verification

Bind each action category to an easy trigger (such as Top Button 1 Tap or Bottom-Left Corner) and trigger it while holding **`⌥ Option`**:

### 4A. Media Keys (`Media Key`)
- [ ] **Play / Pause** — toggles active media playback.
- [ ] **Next Track** — advances to next track.
- [ ] **Previous Track** — returns to previous track.
- [ ] **Mute** — toggles system audio mute.
- [ ] **Volume Up** / **Volume Down** — steps system output volume up/down.
- [ ] **Rewind** / **Fast Forward** — scrubs or seeks in supported media apps.

### 4B. Launch or Focus App (`Launch / Focus App`)
- [ ] **Choose App… Dialog**: Click **Choose App…**, pick `/Applications/Calculator.app` (or `Safari.app`), and confirm its reverse-DNS bundle ID (`com.apple.calculator` / `com.apple.Safari`) populates with a green checkmark.
- [ ] **Cold Launch**: Quit Calculator, trigger the action → confirm Calculator launches and comes to the foreground.
- [ ] **Focus Running / Hidden App**: Hide or background Calculator (`⌘H` or click another app), trigger the action again → confirm Calculator un-hides and activates immediately without spawning a duplicate instance.
- [ ] **Bundle ID Validation**: Type an invalid string (e.g., `../../bin/sh` or `notabundle`) into the bundle ID field → confirm the red validation indicator appears (`"Enter a valid bundle ID"`) and invalid strings are rejected.

### 4C. Shortcuts.app (`Run Shortcut`) — Including Do Not Disturb / Focus
- [ ] **Shortcut Allowlist Picker & Refresh**:
  1. Open Apple's **Shortcuts.app** and create a shortcut named **`Toggle DND`** (or **`Set Focus`**) using the **`Set Focus`** action (`Turn Do Not Disturb On/Off` or `Toggle`).
  2. In MagicTrack, choose **`Run Shortcut`** on a button or corner (note the inline tip: *"For Do Not Disturb / Focus, create a 'Set Focus' shortcut in Shortcuts.app and select it under Run Shortcut"*).
  3. Click the **Refresh** (`↻`) button next to the shortcut picker and confirm **`Toggle DND`** appears in the dropdown populated from `shortcuts list`.
- [ ] **Execute Focus / DND Shortcut**: Trigger the bound zone while holding **`⌥ Option`** → confirm macOS Do Not Disturb / Focus toggles cleanly without opening a Terminal window or freezing the UI.

### 4D. Window Management (`Window Action` via Accessibility)
Focus a resizable standard window (e.g., Finder or Safari) and trigger each action while holding **`⌥ Option`**:
- [ ] **Snap Left** — resizes window to occupy the left 50% of the current screen's visible frame (respecting menu bar & Dock).
- [ ] **Snap Right** — resizes window to occupy the right 50% of the visible frame.
- [ ] **Maximize** — expands window to 100% of the current screen's visible frame (without entering macOS separate-Space fullscreen).
- [ ] **Center** — centers window on the current screen's visible frame while preserving reasonable dimensions.
- [ ] **Move to Next Screen** *(multi-display setup)* — moves and scales the focused window onto the next connected display's visible frame (on a single display, verify it fails gracefully or keeps the window valid without crashing).

### 4E. System Actions (`System Action`)
- [ ] **Mission Control** — opens Mission Control overview.
- [ ] **App Exposé** — shows windows of the frontmost application.
- [ ] **Show Desktop** — reveals the Desktop.
- [ ] **Spotlight** — toggles Spotlight search bar.
- [ ] **Screenshot (Area)** — enters interactive crosshair selection screenshot mode (`Esc` to cancel).
- [ ] **Screenshot (Window)** — enters window-capture camera cursor mode (`Esc` to cancel).
- [ ] **Screenshot (Full Screen)** — captures full-screen screenshot.
- [ ] **Lock Screen** *(test last in this group)* — immediately locks the macOS session to the login/lock screen.

---

## 5. Window Close Behavior, Dock Reopen & Launch at Login

- [ ] **Close Window Keeps Engine Running**:
  1. Close the MagicTrack settings window using the red close button or **`⌘W`**.
  2. Confirm the MagicTrack icon **remains in the Dock** with its running indicator dot.
  3. Hold **`⌥ Option`** and slide on the right edge (volume) or tap a configured corner → confirm MagicTrack **continues processing trackpad zones seamlessly** while the window is closed.
- [ ] **Reopen Window from Dock**:
  1. Click the **MagicTrack** icon in the Dock (or switch to MagicTrack and press **`⌘0`** / **Window → Show MagicTrack**).
  2. Confirm the Settings window reopens immediately with live touch visualization active.
- [ ] **Launch at Login (`SMAppService`)**:
  1. Open **General** in the sidebar.
  2. Confirm **Launch MagicTrack at login** defaults to **OFF**.
  3. *(When running from `/Applications/MagicTrack.app`)* Toggle **Launch MagicTrack at login** **ON** → confirm no error banner appears and **MagicTrack** is listed under **System Settings → General → Login Items**.
  4. Toggle **Launch MagicTrack at login** back **OFF** → confirm it unregisters cleanly from Login Items.
- [ ] **Clean Quit**: Press **`⌘Q`** (or Dock menu → **Quit**). Confirm MagicTrack terminates cleanly and normal trackpad operation remains intact.

---

## 6. Diagnostics Tab & Opt-In Touch Fixture Recorder

1. Relaunch MagicTrack and open **Diagnostics** in the sidebar.
2. [ ] **Adapter Capabilities Matrix**: Confirm all 12 capability indicators render accurately for the test Mac (`Multitouch Hardware`, `Built-in Brightness`, `External DDC Brightness`, `System Volume`, `Keyboard Backlight`, `Media Key Synthesis`, `Pointer Event Tap`, `Accessibility Trust`, `Post-Event Access`, `Shortcuts Runner`, `Window Manager`, `App Launcher`).
3. [ ] **Recent Engine Events (Privacy Check)**:
   - Trigger a slider, top button, or gesture while holding `⌥ Option`.
   - Confirm **Recent Engine Events (In-Memory, Last 30)** lists high-level event summaries (timestamp, category, summary) and **never displays or logs raw touch `(x, y)` coordinates**.
   - Click **Clear** and confirm the in-memory list empties.
4. [ ] **Opt-In Touch Fixture Recorder**:
   - Confirm no fixture recording is active by default (no red dot on **Diagnostics** in the sidebar).
   - Click **Record Touch Fixtures…** and choose a destination file (e.g., `/tmp/test-fixture.json`) in the save panel.
   - Confirm a red recording dot appears on **Diagnostics** in the sidebar and the frame counter (`N frames`) increments as you touch the trackpad.
   - Click **Stop Recording**.
   - Inspect `/tmp/test-fixture.json` to confirm valid JSON `TouchFrame` array output was written, then delete the temporary file (`rm /tmp/test-fixture.json`).
