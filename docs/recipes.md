# Recipes for video editors

Every recipe waits its turn behind other heavy jobs (`--wait`) and runs with a hard memory cap (`--max`).
The background zone's own cap (28% of RAM by default, `HRAD_BG_MAX`) also applies. A `--max` above it
gets only the zone's cap, and hrad says so when the job starts. Raise `HRAD_BG_MAX` for big renders. When
your desktop runs short, the job is paused, not killed. For long jobs, add `> job.log 2>&1 &` and keep working.

## Kdenlive

```bash
hrad kdenlive project.kdenlive
```

This starts Kdenlive in the protected foreground zone with `MLT_AVFORMAT_THREADS=2`. Kdenlive's own renders and
proxy jobs share that zone's cap (38% of RAM by default, `HRAD_FG_MAX`). So an export started from the render
dialog cannot take the rest of the machine down with it. It can still take Kdenlive down, because the
editor and that export share the same cap. Big exports are safer through the queue, as shown next.

To render without tying up the editor, click **Generate Script** in the render dialog. It writes an `.mlt` file
that you can render through the queue:

```bash
hrad run --wait --max 4 --need-disk 20:renders -- melt render.mlt
```

Tips, biggest wins first:
- Keep proxy clips on. Edit on proxies, render from originals.
- In the monitor toolbar, set Preview Resolution to 1/4 while cutting.
- In Settings > Configure > Playback, lower the audio/video cache if scrubbing makes memory balloon.
- Render one job at a time. Do not run parallel renders from the render dialog.
- Close apps you do not need while rendering (Electron apps, extra browser tabs).
- Optional, needs sudo, permanent: compressed RAM swap roughly doubles your headroom. Run
  `sudo apt install systemd-zram-generator`, then reboot.

## ffmpeg hardware encodes

`--gpu` takes the GPU lock, so two hardware encodes never fight over the encoder.

Intel or AMD (VAAPI):

```bash
hrad run --wait --gpu --max 2 --need-disk 5:out -- \
  ffmpeg -hide_banner -vaapi_device /dev/dri/renderD128 -i in.mov \
    -vf 'format=nv12,hwupload' -c:v h264_vaapi -qp 22 -c:a copy out/in.mp4
```

NVIDIA (NVENC):

```bash
hrad run --wait --gpu --max 2 --need-disk 5:out -- \
  ffmpeg -hide_banner -hwaccel cuda -i in.mov -c:v h264_nvenc -preset p5 -cq 23 -c:a copy out/in.mp4
```

For a whole folder, see [examples/ffmpeg-vaapi.sh](../examples/ffmpeg-vaapi.sh).

## Blender command-line renders

```bash
hrad run --wait --max 6 --cpu-quota 600 --need-disk 10:renders -- \
  blender -b scene.blend -o //renders/frame_#### -F PNG -a
```

`--cpu-quota 600` caps the render at six cores' worth of CPU time and leaves the rest for you. Add `--gpu` when
Cycles renders on the GPU. Blender reads its options in order, so `-o` and `-F` must come before `-a`. For a
script that leaves two cores free, see [examples/blender-render.sh](../examples/blender-render.sh).

## Subtitles with Whisper or faster-whisper

```bash
hrad run --wait --max 3 -- whisper talk.wav --model small --output_format srt --output_dir subs
hrad run --wait --max 2 -- whisper-ctranslate2 talk.wav --model small --compute_type int8 --output_format srt --output_dir subs
```

`whisper-ctranslate2` is the faster-whisper command line. It takes the same flags as Whisper and uses much
less memory. Rough caps: small 2-3 GB, medium 4-5 GB, large-v3 6 GB or more. `int8` roughly halves what
faster-whisper needs. For a batch, see [examples/whisper-batch.sh](../examples/whisper-batch.sh).
