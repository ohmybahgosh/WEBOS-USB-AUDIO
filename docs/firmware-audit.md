# Which firmware has LG's USB sound output

We read LG's own firmware files to see which TVs have the hidden USB sound output, and which LG turns on.  Everything here comes from the firmware itself, unpacked with [epk2extract](https://github.com/openlgtv/epk2extract), never from a TV.  Only one TV has been tested on hardware so far (a 2022 C2 on webOS 25); everything else is "should work".

## In short

- **webOS 22 to webOS 26 (2022 models and newer): every firmware we read has it.**  OLED and LCD, launch firmware and every webOS upgrade since, including webOS 26.
- **webOS 4 to webOS 6 (2018 to 2021 models): none has it.**  LG's sound daemon there has no USB sound output.  USB Audio says **Not available on this TV** and changes nothing.
- **LG turns it on only for the OLED Flex.**  From webOS 22 to webOS 25, the firmware has a product layer (`gamingTV`) that adds `usbSoundOutput` for toolType `LX3Q`, the 42" OLED Flex.
- **webOS 26 moved the switch to systemprofile.**  Its sound daemon no longer reads `usbSoundOutput` from configd: it subscribes to systemprofile's `audioRenderer` profile and reads `enableUsbSoundOutput`.  In the C2's webOS 26 firmware, LG sets that to true in 4 of the 133 device layers (`/etc/webos-profile/platform/layers/00-device/`): the OLED Flex (`*_LX3Q`, OLED and LCD) and the StanbyME portable screens (N24D, N26D).  The output is unchanged.  USB Audio 1.0.4 and later turn it on there through systemprofile's override folder, on a RAM copy (see the README).  Our first survey only checked that the name was in the daemon, and missed this: [exkc](https://git.exkc.moe/qvh), whose [hackprofiles](https://git.exkc.moe/qvh/moe.exkc.hackprofiles) works through systemprofile, pointed it out.
- **The kernel side is there on every LG kernel we have.**  The USB audio driver (`snd-usb-audio`) is built in on most chips, and a module on a few (the G4 on webOS 26, the UR-series LCDs, the 2021 budget TVs), which USB Audio loads.

## What we looked at

For each firmware, in the root filesystem:

| Column | Means |
|---|---|
| release | `etc/starfish-release`: webOS's own version.  7.x is webOS 22, 8.x webOS 23, 9.x webOS 24, 10.x webOS 25 |
| output | `usb_speaker` is in audiod's sound output config (`etc/palm/audiod/`) |
| gate | the audiod binary knows `usbSoundOutput` (the name it waits for in `profile.list`), or, on webOS 26, `enableUsbSoundOutput` (read from systemprofile).  Before 1.0.4 this column only checked that `usbSoundOutput` appeared in the binary, which missed that webOS 26 reads the switch from somewhere else |
| driver | `snd-usb-audio`: built in (`modules.builtin` or the kernel's config) or a module (`snd-usb-audio.ko` in the firmware) |
| LG turns it on for | configd product layers whose `profile.list` has `usbSoundOutput`, and the toolTypes `check_product.sh` picks them for |

## Firmware

| OTA id (TVs) | Firmware | Release | Kernel | Output | Gate | Driver | LG turns it on for |
|---|---|---|---|---|---|---|---|
| W18O (2018 OLED) | 05.50.70 | 4.4.3 | 4.4.84 | no | no | built in | nothing |
| W19O (2019 OLED) | 05.50.00 | 4.10.2 | 4.4.84 | no | no | built in | nothing |
| W20O (2020 OLED) | 04.64.00 | 5.6.2 | 4.4.84 | no | no | built in | nothing |
| W21O (2021 OLED) | 03.53.45 | 6.5.3 | 4.4.84 | no | no | built in | nothing |
| W21A (2021 budget LCD) | 03.53.45 | 6.5.3 | 4.4.84 | no | no | module | nothing |
| W22H (2022 LCD) | 04.60.92 | 7.6.0 (webOS 22) | 5.4.96 | **yes** | **yes** | built in | OLED Flex (LX3Q) |
| W22O (2022 OLED, C2) | 03.33.65 | 7.3.1 (webOS 22) | 5.4.96 | **yes** | **yes** | built in | OLED Flex (LX3Q) |
| W22O (2022 OLED, C2) | 13.30.85 | 8.3.0 (webOS 23) | 5.4.96 | **yes** | **yes** | built in | OLED Flex (LX3Q) |
| W22O (2022 OLED, C2) | 23.25.55 | 9.2.2 (webOS 24) | 5.4.268 | **yes** | **yes** | built in | OLED Flex (LX3Q) |
| W22O (2022 OLED, C2) | 33.31.68 | 10.3.1 (webOS 25) | 5.4.268 | **yes** | **yes** | built in | OLED Flex (LX3Q) |
| W22O (2022 OLED, C2) | 43.21.94 | 11.2.0 (webOS 26) | 6.12.44 | **yes** | **yes** (systemprofile) | built in | OLED Flex (LX3Q) and StanbyME, in systemprofile |
| W23H (2023 LCD) | 03.31.82 | 8.3.1 (webOS 23) | 5.4.96 | **yes** | **yes** | built in | OLED Flex (LX3Q) |
| W23O (2023 OLED) | 03.31.82 | 8.3.1 (webOS 23) | 5.4.96 | **yes** | **yes** | built in | OLED Flex (LX3Q) |
| W23O (2023 OLED) | 23.25.55 | 9.2.2 (webOS 24) | 5.4.268 | **yes** | **yes** | built in | OLED Flex (LX3Q) |
| W24H (2024 LCD) | 03.11.10 | 9.1.0 (webOS 24) | 5.4.96 | **yes** | **yes** | built in | OLED Flex (LX3Q) |
| W24O (2024 OLED) | 03.11.20 | 9.1.0 (webOS 24) | 5.4.96 | **yes** | **yes** | built in | OLED Flex (LX3Q) |
| W24O (2024 OLED) | 33.31.68 | 10.3.1 (webOS 25) | 5.4.268 | **yes** | **yes** | built in | OLED Flex (LX3Q) |

And by chip, on webOS 25 and 26:

| Chip (TVs) | Firmware | webOS | Output | Gate | Driver | LG turns it on for |
|---|---|---|---|---|---|---|
| o22n2 | 43.21.96 | 26 | **yes** | **yes** | built in | nothing |
| o22n3 (C5 class) | 43.21.96 | 26 | **yes** | **yes** | built in | nothing |
| o24 (G4) | 43.21.96 | 26 | **yes** | **yes** | module | nothing |
| o26 (2026 OLEDs) | 43.22.38 | 26 | **yes** | **yes** | built in | nothing |
| k24n (B5) | 43.22.72 | 26 | **yes** | **yes** | built in | nothing |
| k26 (B6) | 43.22.31 | 26 | **yes** | **yes** | built in | nothing |
| k8lpn2 (UT81, QNED80T) | 43.22.77 | 26 | **yes** | **yes** | built in | nothing |
| m23 (UR9000 LCD) | 33.31.90 | 25 | **yes** | **yes** | built in | OLED Flex (LX3Q) |
| lm21ann (UR LCDs) | 33.22.59 | 25 | **yes** | **yes** | module | OLED Flex (LX3Q) |

webOS 5 (2020) has something else for USB: its sound daemon knows USB headset events (`usb-headset-inserted`) and loads a USB sink for them, but there's no Sound Out entry and no `usb_speaker` output.  That isn't the feature USB Audio turns on.

## Kernels

LG-USB-2-ETH0's driver work keeps the configs of 99 LG TV kernels (4.4, 5.4 and 6.12, from older chips up to 2026).  Every one has `CONFIG_SND_USB_AUDIO`: built in on 84, a module on 15 (the m2r, m3, m3r, lm18a and lm21 LCD families).  So the kernel never stands in the way where LG ships the module in the firmware.  On a TV where it's a module, USB Audio loads LG's own module for the running kernel, never a downloaded one.

## Assumed compatible

From this, USB Audio should work on any rooted LG TV on **webOS 22 or newer**: 2022 models and newer, OLED and LCD, on their launch firmware or any webOS upgrade.  It checks first on every TV, so where something's different, it says **Not available on this TV** and why, and changes nothing.

| Status | TVs |
|---|---|
| **Tested** | C2 (OLED65C2PUA), webOS 25 (10.3.1), firmware 33.31.68 |
| **Should work** | 2022 and newer LG TVs, webOS 22 to webOS 25 |
| **Should work, new in 1.0.4** | webOS 26, through systemprofile: checked against the C2's webOS 26 firmware, not yet on a TV |
| **Won't work** | 2018 to 2021 LG TVs, webOS 4 to webOS 6: the output isn't in their firmware |
| **Already on** | 42" OLED Flex (LX3Q): LG turns it on itself, so USB Audio has nothing to change |

Being able to root the TV is a separate question: see [CanI.RootMy.TV](https://cani.rootmy.tv/).  On webOS 26, the Homebrew Channel 0.8.0 or later is needed.

## Doing it yourself

`scripts/firmware-audit/survey.sh` surveys one firmware file (a `.zip` from LG or a `.epk`) and prints one line with the columns above, then deletes everything it unpacked:

```sh
EPK2EXTRACT=~/epk2extract/build_linux/epk2extract scripts/firmware-audit/survey.sh "Software_File(Version_03.31.82).zip" W23O
```

Set `KERNEL_INFO` to LG-USB-2-ETH0's `scripts/firmware-audit/kernel-info.py` to read the driver from the kernel's own config when the root filesystem doesn't say.  Found a firmware that's different?  Please open a [TV report](https://github.com/ohmybahgosh/WEBOS-USB-AUDIO/issues/new?template=tv-report.yml) or a pull request with its line.
