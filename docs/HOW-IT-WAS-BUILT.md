# How Mac Vitals was built

Peter Tippett described what he wanted in plain language, and Claude Code wrote the code, ran it and checked it on his Mac. It was built in three steps in December 2026.

## 1. The monitor

The first request was:

> build a app that allows me to see my GPU and CPU temp and also the fan speed and also the workload and how it is broken down as I regularly running into high load problems.

The work went in this order:

1. **Check what the Mac exposes.** Small test programs showed that temperatures, fans and power can all be read without admin rights.
2. **Write the readers**, with no UI.
3. **Write `vitals-probe`**, a command that prints one reading, to check the numbers before any screen existed.
4. **Build the screens** on top.

"I regularly run into high load problems" is why there is a high-load log. A live gauge only helps if you are looking at it when the problem happens.

## 2. Sensor health

The second request was for a screen showing each sensor against where it should be. Apple does not publish limits per sensor, so the ranges are general guides, and the screen says so.

## 3. Disk space

The Mac was down to about 15 GB free, again. Most of the waste was old build output: many git worktrees, each with its own full set of builds.

The cleaner was built into the app first, then the same code cleaned the Mac. After about 230 GB of approved items were cleared, the disk had about 255 GB free.

## Where the readings come from

| Reading | Source |
|---|---|
| Temperatures | SMC keys starting with `T`, found once at launch. Falls back to the HID sensor hub |
| Fans | SMC keys `FNum`, `F0Ac`, `F0Mn`, `F0Mx`, `F0Tg` |
| Whole-Mac power | SMC key `PSTR` |
| CPU load per core | `host_processor_info`, as the change between two reads |
| GPU load | `PerformanceStatistics` on `IOAccelerator` in the IO registry |
| GPU time per app | `AppUsage` on the accelerator's user clients |
| CPU, memory, disk and energy per process | `proc_pid_rusage` |
| Other users' processes | `/bin/ps`, which is allowed to read them |
| Which app owns a helper | `responsibility_get_pid_responsible_for_pid` |
| Memory pressure | `kern.memorystatus_vm_pressure_level` |
| Space a delete gives back | `ATTR_CMNEXT_PRIVATESIZE` from `getattrlist` |

The SMC is the chip that manages power and fans. The SMC call format, the HID functions and the process ownership function are not documented by Apple.

## Things that were not obvious

- **Read the list of sensors once.** The test Mac has 2,251 SMC keys. Finding the 218 temperature sensors at launch and reading only those keeps the app light.
- **Some processes cannot be read directly.** Without the `ps` fallback, WindowServer and Spotlight go missing, and they are often the cause of high load.
- **Process CPU time is not in nanoseconds on Apple Silicon.** It has to be converted with `mach_timebase_info`.
- **File sizes overstate what a delete frees.** pnpm and Xcode make copies that share disk blocks, so the cleaner counts only blocks that nothing else uses.
- **Finder gets in the way of deletes.** On the first real run, 28 of 168 items failed with a misleading permission error. Finder was writing `.DS_Store` files into the folders during the delete. The cleaner now tries again, and a test covers it.
- **Simulators are erased, not deleted.** Scripts that refer to a simulator by its ID keep working.

## How it was checked

- `vitals-probe` was run against the real Mac before the UI was written.
- 13 automated tests cover the cleaner. They build throwaway git projects and check that tracked files, files outside git, linked folders, recent builds and folders in use are all left alone.
- The screens were opened and looked at on the real Mac.

The sensor readers and the UI have no automated tests, and nothing has been tested on a second Mac.
