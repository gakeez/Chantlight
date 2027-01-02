<p align="center"><img src="previews/logo-app-icon.png" width="128" alt="Chantlight"></p>

# Chantlight

[中文](README.md) | **English**

🌐 Website: [chantlight.com](https://chantlight.com/)

A macOS menu-bar app that lights up the edges of your screen while your microphone is in use, and shows a short caption at the top (for example "Chanting · interrupt at your own risk"), so people walking by know you are talking to your computer and should not interrupt.

[![A tour of the themes. Click to watch the full video](previews/demo-en.gif)](https://x.com/gakeez1/status/2138852302777966930)

▶ [Watch the full demo video (50 s, in Chinese)](https://x.com/gakeez1/status/2138852302777966930)

### ⬇️ [Download the latest Chantlight.zip](https://github.com/gakeez/Chantlight/releases/latest/download/Chantlight.zip)

The link above starts the download right away. macOS 14 or later, Apple silicon and Intel, free. See the [install steps](#install) below, or [all versions and release notes](https://github.com/gakeez/Chantlight/releases/latest).

> The interface follows your system language (Chinese on a Chinese system, English everywhere else), and you can switch it any time from the 语言 / Language menu. The Chinese name 声人勿近 is a pun on "strangers, keep away", with "stranger" swapped for "voice". A few decorative glyphs inside the cockpit and alert panels stay in Chinese as part of the look.

## Why

More and more people talk to AI assistants instead of typing. In an open office they speak quietly, so a colleague only notices once they are standing right next to the desk, and by then they have already interrupted. The only system indicator is a small orange dot in the menu bar, which nobody can see from a few metres away. Chantlight scales that signal up to the whole edge of the screen.

## Features

- Reads only whether the microphone is in use. **It does not record**, needs no microphone permission and makes no network requests.
- Fully automatic: the glow appears when the mic opens and disappears when it closes. You can also dismiss the current session from the menu bar.
- The glow and the caption stay at the screen edges and let clicks pass through, so they do not get in the way.
- Triggered by any app that uses the microphone (dictation, meetings, calls).
- Sixteen themes across four styles (neon, terminal warnings, spellcraft, games), and captions you can customise.
- Requires macOS 14 or later. Runs on both Apple silicon and Intel Macs.

## Themes

![All sixteen themes](previews/themes-en.png)

Each picture has a dark left half and a light right half, to show how the glow looks over both kinds of screen content.

| Theme | Colours | Motion | Caption examples |
| --- | --- | --- | --- |
| Arcane · Violet | Electric violet + cyan | Two streaks of light chase each other around the screen | Chanting · do not interrupt, Talking to the gods |
| Wish · Gold | Gold | Streaks plus sparkles drifting off the edges | Making a wish, Rolling gacha · shh |
| Cyber · Acid | Acid green + neon pink | Scrolling dashed data line plus streaks | Neural link active, Dialing the cyber oracle |
| Boss Fight · Red | Alert red + yellow | Scrolling hazard line, fast blink | Boss fight · no invites, Ultimate charging |
| Cockpit · Launch | Warning orange + red + neon green | Honeycomb warning border; a warning panel with a condensed heavy serif headline, hazard stripes and an active-time counter | Sync rate 400%, Berserk · keep clear |
| Title Card · Mono | Black + white | Black card with heavy white serif type, small line top left and large line bottom right | On voice · do not disturb, Showdown · at the mic |
| Council · Three Votes | Amber + neon green | The motion on the left, three machines in the middle each showing their vote; the one still undecided blinks | Voice in session, Consulting the oracle |
| Red Alert · Hive | Alarm red + black | Dense red honeycomb border; black type inside a stretched red hexagon with blinking side badges | Voice alert issued, Emergency · keep clear |
| Cultivation · Talisman | Talisman yellow + cinnabar red | Golden streaks; the caption is a paper talisman with a red seal on the left | Tribulation · keep clear, In seclusion · DND |
| Academy · Parchment | Candlelight orange + parchment | Sparkles; a parchment scroll with wooden rollers, ink lettering, and the timer inside a wax seal | Casting a spell · do not disturb, Mid-incantation |
| Sigil · Runes | Teal | A slowly rotating hexagram circle in each corner, with a scrolling dotted border | Circle active · do not enter, Runes charging |
| Astro · Tarot | Night blue + gold | Sparkles; a navy card with a gold double frame and a slowly turning star | Reading the stars · shh, Drawing a card |
| Summon · Eldritch | Neon green + dark violet | A wavy border with streaks, like creeping ink | Summoning · do not look, Sanity check in progress |
| Cast Bar · MMO | Spell blue + gold | A skill icon on the left and a looping cast bar on the right, with the caption on the bar | Casting · do not interrupt, Burning mana |
| Pixel · Hero | Black + white + yellow | Scrolling blocky dashes; an old-school RPG dialogue box in monospace type with a blinking ▼ | Hero is chanting..., NPCs, do not talk |
| Alchemy · Circle | Copper + teal | Streaks; a slowly rotating transmutation circle in each corner | Transmuting · equal trade, Ingredients are in |

Single-image previews of the first eight themes are in the `previews/` folder.

## Install

### Download

1. **[Download Chantlight.zip](https://github.com/gakeez/Chantlight/releases/latest/download/Chantlight.zip)** (always the latest version; release notes are on the [releases page](https://github.com/gakeez/Chantlight/releases/latest)).
2. Double-click to unzip, then drag `Chantlight.app` into the Applications folder.
3. Open it. The first time, macOS says the developer cannot be verified, because the app is not notarised by Apple.
   Open System Settings → Privacy & Security, scroll to the bottom and click "Open Anyway". You only need to do this once.
4. When the Chantlight icon (a rounded frame with three sound bars) appears in the menu bar, the app is running. Open the menu and tick Launch at Login.

You can replace step 3 with one command:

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

From left to right: idle, detection paused, and the icon while the glow is on (shown in the colours of the first eight themes). While the glow is on, the icon becomes a solid badge in the current theme colour.

## Menu options

| Menu item | Meaning |
| --- | --- |
| Dismiss Now | Shown only while the glow is on. Turns off this session only; the next one triggers as usual |
| Preview (5 s) | Shows the current look |
| Theme | Pick one of the sixteen themes, or a random one per session |
| Caption | Random from the theme, a fixed one, your own text, or none. Picking a caption from a theme also switches to that theme |
| Caption Position | Top of the screen (below the menu bar) or bottom (above the Dock) |
| Show On | All screens, the main screen only, or one specific screen when several are connected. If the chosen screen is unplugged, the glow goes back to all screens |
| Hide from Screen Sharing and Recording | On by default: the glow shows on your own screen but stays out of screen sharing, recordings and screenshots. Turn it off when you want to record the glow |
| Caption Size | Standard / Large / Extra large (default) / Huge. Pick a larger one for longer viewing distances |
| Glow Intensity | Soft / Standard / Bold. Controls the width of the glow |
| Hold After Mic Closes | Off by default. Raise it if the glow flickers between turns of a back-and-forth conversation |
| Pause Detection | Turns the app off temporarily |
| 语言 / Language | Follow System, 中文 or English. Takes effect immediately; a fixed built-in caption is swapped for its counterpart in the new language |
| Launch at Login | Starts the app when you log in |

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
| `--lang zh` / `--lang en` | Forces the interface language for this launch |
| `--snapshot <png> [--theme <id>] [--caption <text>]` | Renders a theme to an image. Theme ids: `arcane`, `wish`, `cyber`, `boss`, `plug`, `title`, `council`, `alarm` |

## How it works

The whole app is one source file, `Sources/main.swift`, with no third-party dependencies.

- It asks CoreAudio which processes are currently using audio input. That interface only says who is using it and gives no access to the audio itself, which is why no microphone permission is needed.
- The glow is a transparent window on top of each screen that ignores mouse events, so clicks go straight through.
- It makes no network requests and writes no logs. It only stores your menu settings in the system preferences.

## Credits and notes

The typography of some themes is a tribute to the look of computer screens in Japanese mecha anime. This project is not affiliated with any anime or game, or with their rights holders, and uses none of their assets.

## License

[MIT](LICENSE)
