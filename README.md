<div align="center">

<img src="Assets/icon.png" width="128" alt="Fil icon">

# Fil

**Chess App that lives in your menu bar.**

Play on Lichess and solve puzzles without ever leaving what you were doing.

[![License: GPL v3](https://img.shields.io/badge/License-GPLv3-blue.svg)](LICENSE)
[![Platform](https://img.shields.io/badge/platform-macOS%2014%2B-black)](#requirements)
[![Made with Swift](https://img.shields.io/badge/made%20with-Swift-orange)](https://www.swift.org)

[![Download for macOS](https://img.shields.io/badge/Download_Latest_Release-macOS-black?style=for-the-badge&logo=apple&logoColor=white)](https://github.com/rendinjast/fil/releases/latest)

</div>

---

## Preview

<div align="center">
<table width="100%">
  <tr>
    <td><img src="Assets/screenshot-games.png" alt="Games" width="100%"></td>
    <td><img src="Assets/screenshot-puzzle.png" alt="Puzzles" width="100%"></td>
  </tr>
  <tr>
    <td align="center"><sub>Play live games from the menu bar</sub></td>
    <td align="center"><sub>Endless puzzles, rated on Lichess</sub></td>
  </tr>
</table>
</div>

## Features

♟️ **Live games** — pools (bullet, blitz, rapid, classical), challenges, open
challenges or the Lichess AI. Premoves (castling included!), draw offers, resigns and
aborts. Clocks tick locally between stream updates.

🧩 **Puzzles** — the daily puzzle or an endless stream picked for your rating. Hints,
the full solution line, auto-next with instant prefetching, and results recorded back
to your Lichess account.

⚡ **Premove everything** — queue moves while the opponent is thinking. Click a
premoved piece again to take it back. The result shows right on the next-action
button: a green check when you solve it, a red cross when you don't.

🎨 **Make it yours** — board themes, piece sets, sound sets, coordinates, three
popover sizes, and a keyboard-free flow throughout.

🔔 **Your-move dot** — an orange dot on the menu bar icon while it is your turn, so an
ongoing game is never missed.

## Install

Download the latest `Fil.app` from
[Releases](https://github.com/rendinjast/fil/releases/latest) and drag it into
`/Applications`.

> The app is not notarized yet, so macOS may ask you to approve it the first time:
> right-click → **Open**. If it still refuses to launch, remove the quarantine
> flag:
>
> ```sh
> xattr -dr com.apple.quarantine /Applications/Fil.app
> ```

## Build from source

```sh
git clone https://github.com/rendinjast/fil.git
cd fil
brew install xcodegen
xcodegen generate
open Fil.xcodeproj
```

Run the **Fil** scheme (⌘R). The app lives in the menu bar — there is no dock icon.

Run the tests with ⌘U, or:

```sh
xcodebuild -project Fil.xcodeproj -scheme Fil -destination 'platform=macOS' test
```

## License

Rend © [GNU General Public License v3.0](LICENSE).
