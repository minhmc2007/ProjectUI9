# ProjectUI 9

A KernelSU systemless module that adds selected One UI port features to a stock Samsung firmware. It patches files at flash time and does not replace the system partition.

Author: `Minhmc2077`

## Requirements

- Samsung SM-A556E
- One UI 9, arm64
- KernelSU with an active system-mounting metamodule
- About 2 GB free space during install

## Install

1. Download `projectui-9.0.zip`.
2. Flash it in KernelSU.
3. Reboot.

The installer checks the stock firmware first. If a target file does not match, it stops without changing anything. On failure, a log is written to `Download/`.

## Uninstall

Remove the module in KernelSU, then reboot.

## Credits

- Framework signature bypass: UN1CA
- Live blur binaries and settings: `s_series_anim_blur_a55` by HazyxLeaf
- arm64 JDK 8 runtime: `Project-crafting/openjdk-android-hostcraft`
- iOS 27 status bar icons: Alireza
- Pixel status bar icons: flexy

## License

GNU Affero General Public License v3.0 (AGPL-3.0-only). See [LICENSE](LICENSE).
