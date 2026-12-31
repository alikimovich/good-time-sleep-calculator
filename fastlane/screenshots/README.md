# App Store screenshots (LKM-771)

The Exact app on the iOS Simulator (iOS 27.2), light appearance, status bar 9:41 with full battery. Made by
`scripts/appstore-screenshots`, which `scripts/appstore-prepare` uploads (deliver's layout: one folder per locale,
display type by size, order by file name).

| File | Display type | Size |
| --- | --- | --- |
| `<locale>/iphone69-*.png` | iPhone 6.9" (iPhone 17 Pro Max), `APP_IPHONE_67` | 1320×2868 |
| `<locale>/ipad13-*.png` | iPad 13" (iPad Pro 13-inch M5), `APP_IPAD_PRO_3GEN_129` | 2064×2752 |

The capture script produces 1 the intro, 2 Wake Up's times, 3 Settings with the Sunrise tone, 4 Bed Time with an alarm set. Locales:
en-US, ru, es-ES, es-MX; the app and the simulator's language and region are the locale's.

**Freshness.** Retake the set when a release changes what a shot shows, from the commit of the build the
App Store version ships: check out that commit's `exact-app/` (`git checkout <commit> -- exact-app`), run the
script, then restore (`git checkout HEAD -- exact-app`). `--settings-only` retakes only shot 3.

**Verified for 1.1.1 (27), LKM-1040.** On 31 December 2026, Hephaestus ran
`scripts/appstore-screenshots` without arguments at `b88e9e9`. The `exact-app/` tree and Exact pin
(`bf61e9d`) match build 27's commit `774a5aaa269034b26a16f7f9bd99a6287a3a96ef`.
The run produced all 32 PNGs. Compared with build 20, all 16 iPad images and the four iPhone
Settings images changed. The other 12 iPhone images reproduced byte for byte.

All 32 images passed dimension and visual checks. Each set uses the expected locale, and every
iPad status bar shows 31 December. Settings shows Sunrise and Preview in the local language.
“Choose a song…” is inside Sound, with no separate row. No capture probe, overlay or music
library is visible.

Verify the set from the repository root with
`shasum -a 256 fastlane/screenshots/*/*.png | LC_ALL=C sort | shasum -a 256`.
The expected digest is `f0412b1a042148db3c1494bbbe9688ab6b66014aad05d4a1bba3bf50a4f8c430`.

How they are made, so nothing in them claims more than the app does:

- The drive's clock starts on Monday 23 November 2026 at 10:47 PM (UTC), so every set shows the same times.
  The status bar reads 9:41; the iPad's also shows the day of capture in the locale's format. Retake a whole
  set together so every iPad shot shows the same date (`--settings-only` would mix two dates). simctl can pin
  a date with an ISO `--time`, but then writes it in English, so the script does not.
- The alarm is the native module's fixture (`GoodTimeAlarmFixture authorized`): the app's real UI for a set alarm,
  with nothing scheduled in AlarmKit. Alarms need iOS 26 or later, which the description says.
- The iPad is in iPadOS's default windowed-apps mode: its status bar names the app and the window's corner shows
  the resize grabber.
- Development builds draw Exact's frame-health presentation probe, a transparent 1-point layer the simulator
  composites as a black square at the iPhone screen's top-left corner. Release builds do not install it.
  `scripts/appstore-screenshot-probe.swift` paints that 4×4-pixel corner with the background next to it. Nothing
  else is edited.
