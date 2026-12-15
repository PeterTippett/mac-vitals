# Mac Vitals

A native macOS app that shows how hot and busy your Mac is, what is causing it, and what is filling the disk. It lives in the menu bar and needs no admin password to run.

## What it shows

- **Overview:** CPU and GPU temperature, fan speed, CPU and GPU load, memory, free disk space, whole-Mac power draw, up to 30 minutes of history, and a plain-English list of what is straining the Mac right now.
- **What's using it:** CPU, GPU, memory, disk and power for every app or process. Helpers count toward the app that started them, so a Safari tab counts as Safari.
- **High-load log:** every stretch of sustained heavy load, with its peaks and the apps behind it. "Repeat offenders" shows what keeps causing it.
- **Disk space:** finds build output, caches and simulator data that can be made again, and deletes what you pick.
- **Sensor health:** every temperature sensor on a scale from normal to too hot.
- **Menu bar:** CPU load and hottest CPU temperature, with a panel of the top apps.

## Requirements

- macOS 14 or later to run.
- Xcode to build. It was built with Xcode 27 and Swift 6.4.
- It has only been tested on one Mac, a MacBook Pro with an M1 Max. Other Apple Silicon Macs should work, but their sensors differ. Intel Macs are untested.

## Build and run

```bash
git clone https://github.com/PeterTippett/mac-vitals.git
cd mac-vitals
./build-app.sh
open "build/Mac Vitals.app"
```

`./build-app.sh --install` also copies the app to `~/Applications`. The app is signed for local use only, not notarised, so build it yourself rather than passing the built app around.

Run the tests with `swift test`.

## Disk cleanup: read this first

**Deleting is permanent. Nothing goes to the Trash.** A scan deletes nothing, and the app asks before it deletes.

| Kind | Ticked after a scan | What you lose |
|---|---|---|
| Project build output | Yes | The next build is slower |
| Xcode build data | Yes | The next build is slower |
| Developer tool caches | Yes | Refill as you work |
| `node_modules` and Pods | No | Needs an install before the project runs |
| Simulator contents | No | Apps, sign-ins and test data in the simulator |
| iPhone and iPad debug files | No | Copied again when you next plug the device in |

How it decides what is safe:

- In a git project it only offers folders that git ignores **and** that hold no tracked files.
- Outside git it only offers folders laid out like Xcode build data.
- It does not follow links, and it skips a folder that has another git checkout near its top level.
- It skips anything a running program has open, and anything used in the last 3 days. You can change the number of days. Tool caches skip the age check, because they are always in recent use.
- It checks all of this again just before deleting.

An ignored folder can still hold something you put there by hand. Look through the list before you delete.

It looks in `Documents`, `Developer`, `Projects`, `Code`, `src` and `repos` in your home folder, a few AI coding tools' worktree and temporary folders, and the standard Xcode and tool cache locations. macOS may ask for access to Documents.

The same cleaner works from the command line:

```bash
swift run -c release vitals-disk scan --days 7
swift run -c release vitals-disk clean --only builds,xcode --days 7        # shows what would go
swift run -c release vitals-disk clean --only builds,xcode --days 7 --yes  # deletes it
```

## Privacy

The app makes no network connections. The high-load log stays on your Mac, in `~/Library/Application Support/MacVitals/incidents.json`.

## Limits

- Some readings come from macOS functions and data Apple does not document. An update to macOS could break them, and the app could not go in the Mac App Store as it is.
- Temperature ranges are general guides. Apple does not publish a limit for each sensor.
- "Freed" sizes are estimates of the least you get back, because copies of files can share disk space.

## How the code is laid out

| Folder | What it does |
|---|---|
| `Sources/CVitals` | Small C layer: sensors, fans, process usage, folder sizes |
| `Sources/VitalsCore` | Reads the Mac, records high load, finds and clears disk space. No UI |
| `Sources/MacVitals` | The SwiftUI app |
| `Sources/vitals-probe` | Prints one reading, for checking the sensors |
| `Sources/vitals-disk` | Disk cleanup from the command line |
| `Tests` | Tests for the disk cleanup safety rules |

## More

- [How it was built](docs/HOW-IT-WAS-BUILT.md)
- [Rebuild it with your own AI](docs/REBUILD-PROMPT.md)

## Licence

[MIT](LICENSE). Use it, change it and share it, as long as you keep the copyright notice. It comes with no warranty.
