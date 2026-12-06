# MacRepeat

MacRepeat is a small macOS menu bar app that repeats whatever you're holding down: **mouse buttons** (auto-click) and **keyboard keys you choose**. Hold the button or key, and it repeats at that item's own speed. Release, and it stops.

It's a single Swift/AppKit source file with no dependencies and no Xcode project. It builds with Apple's free Command Line Tools.

## Features

- **Hold-to-repeat mouse clicks.** Left, right, middle, back (Mouse 4) and forward (Mouse 5), each with its own on/off checkbox and clicks-per-second slider (1-100).
- **Hold-to-repeat keys, mapped by you.** Click **Add key**, press any key, and it's added with its own speed slider (1-100 presses/sec). Click a key's name to re-map it, or **Remove** to delete it. Works with letters, digits, space, return, arrows, F-keys, keypad keys and more.
- **Start delay for keys.** A slider sets how long you hold a key before repeating begins (50-1000 ms).
- **Global hotkey.** `F8` or `⌃⌥A` toggles everything on or off from any app.
- **Menu bar app.** Green icon = active, red = paused. The menu has Show window, Active, Key repeating, Mouse repeating and Quit. Closing the window can keep the app running in the menu bar.
- **Saved key list.** Your keys, their speeds and the start delay persist between launches (stored in `UserDefaults`). Mouse settings reset on launch.

## Requirements

- macOS 11 or later
- Apple Command Line Tools (`xcode-select --install`)

## Build and run

```bash
chmod +x build.sh
./build.sh
open MacRepeat.app
```

`build.sh` compiles `main.swift` for your architecture (Apple silicon or Intel), writes the `Info.plist`, and ad-hoc signs the bundle so macOS has a stable identity for the permission entries.

## Permissions

On first launch, grant both in **System Settings → Privacy & Security**:

| Permission | Why it's needed |
| --- | --- |
| **Accessibility** | To send clicks and key presses, and to block macOS's own key auto-repeat for keys you've mapped. |
| **Input Monitoring** | To see which mouse button or key you're holding, and to detect the hotkey. |

The window shows the current permission status and has buttons that jump to each settings pane. After granting, you may need to quit and reopen the app once so macOS applies the change.

## Usage

1. Open the app. Use the **Keys** and **Mouse** tabs to configure what repeats.
2. Make sure the **Master switch** is on (or press `F8` / `⌃⌥A`).
3. In any other app, hold a mapped key or an enabled mouse button. It repeats until you release it.

### Keys tab

- **Add key**: click it, then press the key you want. `Esc` cancels.
- **Name button** (on each row): click, then press a different key to re-map the row.
- **Checkbox**: turns that key's repeating on or off without removing it.
- **Slider**: that key's repeat speed.
- **Delay before repeating starts**: applies to all keys.

### Mouse tab

Tick the buttons you want to repeat and set each one's speed. By default only the left button is enabled, at 10 clicks/sec. The first auto-click fires one interval after you press.

## Behavior notes

- **Nothing repeats while the app's own window is focused**, so you can drag sliders and map keys without side effects.
- **Cmd and Ctrl shortcuts are not repeated** (for example, Cmd+C).
- **Shift, Option and Caps Lock are carried over** onto repeated keys, so holding Shift+A repeats `A`.
- **F8 is reserved** for the master toggle and can't be mapped as a repeat key. On many Mac keyboards you need to hold `fn` for F8 to register as F8; `⌃⌥A` works without it.
- **macOS's own key repeat is suppressed** for keys you've mapped, so the repeat rate is exactly what you set. This needs Accessibility. Without it, the app falls back to a listen-only mode where mouse repeating works but key repeats can double up with the system's own.

## How it works

- A **CGEvent tap** on the session watches physical mouse, keyboard and hotkey events and tracks which buttons and keys are held.
- A **background thread** wakes every millisecond and fires synthetic clicks or key presses for anything that is held and enabled, paced per item at its own interval.
- **Synthetic events are tagged** with a marker and the app's process ID so the tap ignores its own output and can't feed back on itself.
- Mouse repeats are sent as release + re-press, since the physical button is already down. Key repeats are sent as key-down + key-up.

## Troubleshooting

- **Nothing happens when I hold a key or button.** Check the status text in the window for missing permissions, and make sure the master switch, the section checkbox (Keys or Mouse) and the item's own checkbox are all on.
- **Permissions stopped working after a rebuild.** Ad-hoc signing gives each build a new identity, so macOS can treat it as a different app. Remove the app from the Accessibility and Input Monitoring lists, add it again, and relaunch. You can also reset the entries from the terminal:
  ```bash
  tccutil reset Accessibility com.local.macrepeat
  tccutil reset ListenEvent com.local.macrepeat
  ```
- **Keys double up or repeat at the wrong speed.** The app is probably in listen-only mode. Grant Accessibility and relaunch.
- **F8 doesn't toggle.** Hold `fn` as well, or use `⌃⌥A`.

## Project layout

```
.
├── main.swift   # the whole app (event tap, repeat thread, AppKit UI)
├── build.sh     # compiles main.swift and assembles MacRepeat.app
├── icon.png     # 1024×1024 app icon (build.sh turns it into AppIcon.icns)
├── icon.svg     # editable source for the icon
└── README.md
```

## License

Add a license of your choice.
