<p align="center"><img src="previews/logo-app-icon.png" width="128" alt="Chantlight"></p>

# Chantlight

[中文](README.md) | **English**

A macOS menu-bar app that lights up the edges of your screen while your microphone is in use, and shows a short caption at the top (for example "Chanting · interrupt at your own risk"), so people walking by know you are talking to your computer and should not interrupt.

![The Arcane theme](previews/arcane.png)

> **Language note:** the menu and the built-in captions are in Chinese. You can type your own caption in any language. The Chinese name 声人勿近 is a pun on "strangers, keep away", with "stranger" swapped for "voice".

## Why

More and more people talk to AI assistants instead of typing. In an open office they speak quietly, so a colleague only notices once they are standing right next to the desk, and by then they have already interrupted. The only system indicator is a small orange dot in the menu bar, which nobody can see from a few metres away. Chantlight scales that signal up to the whole edge of the screen.

## Features

- Reads only whether the microphone is in use. **It does not record**, needs no microphone permission and makes no network requests.
- Fully automatic: the glow appears when the mic opens and disappears when it closes. You can also dismiss the current session from the menu bar.
- The glow and the caption stay at the screen edges and let clicks pass through, so they do not get in the way.
- Triggered by any app that uses the microphone (dictation, meetings, calls).
- Eight themes, and captions you can customise.
- Requires macOS 14 or later. Runs on both Apple silicon and Intel Macs.

## Themes

![All eight themes](previews/themes.png)

Each picture has a dark left half and a light right half, to show how the glow looks over both kinds of screen content.

| Theme | Colours | Motion | Caption examples (translated) |
| --- | --- | --- | --- |
| Arcane | Electric violet + cyan | Two streaks of light chase each other around the screen | Chanting · interrupt at your own risk |
| Wish | Gold | Streaks plus sparkles drifting off the edges | Making a wish |
| Cyber | Acid green + neon pink | Scrolling dashed data line plus streaks | Neural link active |
| Boss Fight | Alert red + yellow | Scrolling hazard line, fast blink | Boss fight in progress · no party invites |
| Cockpit | Warning orange + red + neon green | Honeycomb warning border; a warning panel with a condensed heavy serif headline, hazard stripes and an active-time counter | Sync rate 400% |
| Title Card | Black + white | Black card with heavy white serif type, small line top left and large line bottom right | On a voice call · do not disturb |
| Council | Amber + neon green | The motion on the left, three machines in the middle each showing their vote; the one still deliberating blinks | Voice session under deliberation |
| Red Alert | Alarm red + black | Dense red honeycomb border; black type inside a stretched red hexagon with blinking side badges | Emergency · keep clear |

Static previews of each theme are in the `previews/` folder.

## Install

### Download

1. Download `Chantlight.zip` from the [Releases](https://github.com/gakeez/Chantlight/releases) page, unzip it and drag `Chantlight.app` into the Applications folder.
2. Open it. The first time, macOS says the developer cannot be verified, because the app is not notarised by Apple.
   Open System Settings → Privacy & Security, scroll to the bottom and click "Open Anyway". You only need to do this once.
3. When the Chantlight icon (a rounded frame with three sound bars) appears in the menu bar, the app is running. Open the menu and tick 登录时自动启动 (Launch at login).

You can replace step 2 with one command:

```bash
xattr -dr com.apple.quarantine /Applications/Chantlight.app
```

### Build from source

An app you build yourself is not blocked by macOS. You need the Xcode command line tools (`xcode-select --install`).

```bash
./build.sh
```

The result is `build/Chantlight.app`, together with `build/Chantlight.zip`.

## Menu-bar icon

![Menu-bar icon states](previews/logo-menubar.png)

From left to right: idle, detection paused, and the icon while the glow is on in each of the eight themes. While the glow is on, the icon becomes a solid badge in the current theme colour.

## Menu options

| Menu item | Meaning |
| --- | --- |
| 立即关闭光效 (Dismiss now) | Shown only while the glow is on. Turns off this session only; the next one triggers as usual |
| 预览（5 秒）(Preview, 5 s) | Shows the current look |
| 主题 (Theme) | Pick one of the eight themes, or a random one per session |
| 提示语 (Caption) | Random from the theme, a fixed one, your own text, or none |
| 提示语位置 (Caption position) | Top of the screen (below the menu bar) or bottom (above the Dock) |
| 提示语大小 (Caption size) | Standard / Large / Extra large (default) / Huge. Pick a larger one for longer viewing distances |
| 光效强度 (Glow intensity) | Soft / Standard / Bold. Controls the width of the glow |
| 麦克风关闭后保持 (Hold after mic closes) | Off by default. Raise it if the glow flickers between turns of a back-and-forth conversation |
| 暂停检测 (Pause detection) | Turns the app off temporarily |
| 登录时自动启动 (Launch at login) | Starts the app when you log in |

The timer on the right of the caption shows how long the current session has lasted.

## Troubleshooting

Run this in Terminal to see which process is using the microphone right now:

```bash
/Applications/Chantlight.app/Contents/MacOS/Chantlight --status
```

Other command-line flags:

| Flag | What it does |
| --- | --- |
| `--status` | Prints the processes currently using the microphone |
| `--preview` | Keeps the glow on after launch, for tuning the look |
| `--dismiss` | Tells the running Chantlight to turn off the current glow |
| `--snapshot <png> [--theme <id>]` | Renders a theme to an image. Theme ids: `arcane`, `wish`, `cyber`, `boss`, `plug`, `title`, `council`, `alarm` |

## How it works

The whole app is one source file, `Sources/main.swift`, with no third-party dependencies.

- It asks CoreAudio which processes are currently using audio input. That interface only says who is using it and gives no access to the audio itself, which is why no microphone permission is needed.
- The glow is a transparent window on top of each screen that ignores mouse events, so clicks go straight through.
- It makes no network requests and writes no logs. It only stores your menu settings in the system preferences.

## Credits and notes

The typography of some themes is a tribute to the look of computer screens in Japanese mecha anime. This project is not affiliated with any anime or game, or with their rights holders, and uses none of their assets.

## License

[MIT](LICENSE)
