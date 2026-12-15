# Rebuild Mac Vitals with your own AI

Use an AI coding tool that can run commands on your Mac, such as Claude Code, with Xcode installed. Start it in an empty folder and paste everything in the box below.

The result will not match this repository line for line. Your Mac's sensors may differ too, so the prompt has the AI check them first.

Before you let it clean a real disk, read the list of what it wants to delete.

````text
Build "Mac Vitals", a native macOS app that shows how hot and busy my Mac is,
what is causing it, and what is filling the disk. Build it, run it and check
it on this Mac. Do not stop at code that only compiles.

GROUND RULES
- Swift Package Manager, Swift and SwiftUI, with a small C target. macOS 14 or
  later. No third-party packages. No network access. No admin rights.
- First write small test programs to find out which sensors this Mac exposes.
  Do not guess sensor names. Show "—" when a reading is missing.
- Build the readers and a command-line probe first, and check the numbers look
  right before you write any UI.
- Use plain English in the app.
- Never delete any of my real files while building or testing. Test cleanup
  only on temporary folders you create. Ask me before any real cleanup.

TARGETS
- CVitals: C code for the system calls.
- VitalsCore: all reading and cleanup logic, with no UI.
- MacVitals: the SwiftUI app.
- vitals-probe: prints one reading.
- vitals-disk: disk scan and cleanup from the command line.
- VitalsCoreTests: XCTest tests.
- build-app.sh: builds release, makes "build/Mac Vitals.app" with an
  Info.plist (bundle id app.macvitals.MacVitals), and signs it ad hoc.
  --install copies it to ~/Applications.
- .gitignore: .build/, build/, .DS_Store.

READINGS
- SMC: open the "AppleSMC" IOKit service and call IOConnectCallStructMethod on
  selector 2 with an 80-byte struct (assert the size at compile time). Command
  9 gets a key's type and size, 5 reads its bytes, 8 gets the key at an index.
  "#KEY" holds the key count. Decode "flt " (little-endian), and fpe2, sp78,
  ui8, ui16 and ui32 (big-endian).
- Temperatures: at launch, list every SMC key once. Keep those that start with
  "T" and read between 5 and 130 °C. Read only those after that. Group by
  prefix: Tp, Te, TC = CPU; Tg, TG = GPU; Tm, TM = memory; TH = SSD;
  TB, Tb = battery; Ts, TS, Th, Td, TR, TP, Tr, TV, Tz, TW = other chip parts;
  anything else = board. If there are none, use the IOHIDEventSystemClient
  temperature services (usage page 0xff00, usage 5, event type 15).
- Fans: FNum, then F<n>Ac, F<n>Mn, F<n>Mx, F<n>Tg. Handle Macs with no fan.
- Whole-Mac power: PSTR, in watts.
- CPU: host_processor_info ticks per core, as the change between reads. Handle
  32-bit wraparound. Tell efficiency cores from performance cores with
  hw.nperflevels and hw.perflevel1.logicalcpu.
- GPU: IOAccelerator "PerformanceStatistics" for device, renderer and tiler
  use. For GPU time per process, read "AppUsage" accumulatedGPUTime on its
  child user clients, and take the pid from "IOUserClientCreator".
- Processes: proc_pid_rusage with RUSAGE_INFO_V6 for CPU time, memory
  footprint, disk bytes and energy. Convert CPU time with mach_timebase_info.
  For processes it cannot read, use CPU time and memory from /bin/ps.
- Group helpers under the app that owns them, using
  responsibility_get_pid_responsible_for_pid (exported but not in the headers)
  and then the outermost .app in the path.
- Memory: used = app + wired + compressed. Also swap, and pressure from
  kern.memorystatus_vm_pressure_level (1 normal, 2 warning, 4 critical).
- Also thermal state, load average, and disk total and free from statfs.

APP
- Sample on a background queue every 2 seconds (choice of 1, 2 or 5). Keep
  30 minutes of history. Closing the window leaves the menu bar item running.
- Sidebar screens:
  1. Overview: tiles for CPU and GPU temperature, fans, CPU and GPU load,
     memory, disk space, power and thermal state. History charts for
     temperature, load, fans and power over 2, 5, 15 or 30 minutes. A bar per
     core. The top 8 apps. At the top, plain-English reasons the Mac is
     strained, or a line saying nothing is.
  2. What's using it: a sortable table, by app or by process, of CPU, GPU,
     memory, disk and power. 100% CPU means one full core.
  3. High-load log: see below.
  4. Disk space: see below.
  5. Sensor health: each group on a bar split into Normal, Warm, Hot and Too
     hot, with a row per sensor, its lowest and highest since launch, and a
     sentence on what is normal. Say on screen that the ranges are general
     guides, not limits Apple publishes. Top of Normal, Warm and Hot in °C:
     CPU, GPU, memory and chip 75, 90, 100; SSD 55, 65, 75; battery 35, 40,
     45; board 45, 55, 65.
- Menu bar: CPU % and hottest CPU temperature. Its panel shows the main
  readings, the top 5 apps, free disk space and a "Clean up…" button.
- Settings: sampling interval, open at login, and what counts as high load.

HIGH-LOAD LOG
- An incident starts when any of these lasts 20 seconds: CPU or GPU load at
  85% or more, a CPU or GPU sensor at 95 °C or more, macOS throttling, or
  critical memory pressure. Drop a candidate after more than 5 calm seconds.
  End an incident after 15 calm seconds.
- Record start, end, reasons, peaks, and the 8 apps with the highest average
  CPU plus GPU. Save as JSON in Application Support, up to 500, newest first.
  Close an incident left open by a crash at the time it was last seen.
- Show "Repeat offenders": which apps cause incidents most often.

DISK SPACE
- Warn when less than 10% of the disk is free, and show it as urgent below 4%.
- Scan for these kinds. Only the first three are ticked after a scan:
  1. Project build output: build, dist, target, .next, .turbo, .build,
     DerivedData, and any folder laid out like Xcode build data (info.plist,
     Build, and one of Logs, ModuleCache.noindex or Index.noindex).
  2. Xcode build data: each folder in ~/Library/Developer/Xcode/DerivedData.
  3. Tool caches: Go, npm, pnpm, SwiftPM, Homebrew, CocoaPods and pip. Empty
     the cache folder but keep it.
  4. Dependencies: node_modules and Pods.
  5. Simulators: reset with "simctl erase", never delete them.
  6. Device support files.
- Safety rules. All of them matter:
  - In a git checkout, offer a folder only if "git check-ignore" says it is
    ignored AND "git ls-files" shows nothing tracked in it. If git fails, do
    not offer it. Handle worktrees, where .git is a file.
  - Outside git, offer only folders laid out like Xcode build data.
  - Never follow symbolic links or leave the volume.
  - Skip an ignored folder that has another git checkout inside it. Xcode's
    SourcePackages folder is the exception, because those are downloads.
  - Use lsof to skip anything where a running program has a file open or is
    working in that project. If lsof fails, block everything. Also block the
    Go cache while Go is building, Xcode data while Xcode is building, and
    simulators that are running.
  - Skip anything used in the last 3 days (choice of 1, 3, 7, 14, 30). Count
    recent git activity as use. Tool caches are exempt from the age check.
  - Check every rule again just before each delete.
  - Deletes are permanent, so confirm first, and say in the dialog what is
    lost for each kind.
- Measure sizes with fts, adding up ATTR_CMNEXT_PRIVATESIZE (getattrlist with
  FSOPT_ATTR_CMN_EXTENDED), because cloned files share space. Do not count
  files with more than one hard link. Describe sizes as "at least".
- Finder can write .DS_Store into a folder during a delete, which makes the
  delete fail with a misleading error. Retry a few times.
- After cleaning, report the space freed as measured on the disk, and list
  what was left alone and why.
- vitals-disk: "scan" never deletes. "clean" needs --only with the kinds to
  clean, and deletes nothing without --yes. Both take --days.

TESTS
In temporary git repositories, prove that the cleaner removes ignored build
output, and leaves alone: folders git does not ignore, ignored folders with a
tracked file, folders outside git, an ignored folder holding another checkout,
the target of a symbolic link, recent builds, files that become tracked after
the scan, and projects where a program is running. Also test that a cache
folder is emptied but kept, and that a delete finishes while another thread
keeps writing .DS_Store into the folder.

FINISH
1. Run the tests and show me the result.
2. Run vitals-probe and tell me if any number looks wrong.
3. Open the app and look at every screen.
4. Run a scan, show me what it found, and delete nothing.
5. Write a README with what it does, how to build it, what cleanup deletes,
   and its limits. Say which Mac it was tested on.
````
