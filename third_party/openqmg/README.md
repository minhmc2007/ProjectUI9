# openQMG

Pure C99 decoder and encoder for Samsung QMG/Qmage animations.

## Build

```
make
```

## Use

```
./openqmg --info input.qmg
./openqmg input.qmg out.mp4
./openqmg --codec h265 --crf 18 input.qmg out.mp4
./openqmg input.qmg out.rgba
./openqmg input.mp4 out.qmg
./openqmg --qmg-version 11 input.mp4 out.qmg
./openqmg --width 1080 --height 1920 --fps 15 input.rgba out.qmg
```

`.mp4` conversion uses ffmpeg. `--codec` and `--crf` apply to `.mp4` decode only. Encoded QMG files default to version 15; `--qmg-version 11` selects version 11.

## Android boot animation

When replacing `bootsamsung.qmg` / `bootsamsungloop.qmg` through a KernelSU module, label the files so `bootanimation` can read them:

```sh
chcon u:object_r:system_file:s0 /data/adb/modules/<module>/system/media/bootsamsung.qmg /data/adb/modules/<module>/system/media/bootsamsungloop.qmg
```

Use `chcon`; `restorecon` does not fix files under `/data/adb/modules`. The label applies live through MagicMount and does not need a full reboot.

Format notes: [docs/qmg-format.md](docs/qmg-format.md). Decoding model: [docs/decoding.md](docs/decoding.md). Encoding model: [docs/encoding.md](docs/encoding.md).

## License

MIT
