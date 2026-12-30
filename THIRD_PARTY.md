# Other people's work in Pocketknife

Pocketknife is MIT licensed. The app also ships these, each under its own licence. Every licence text is inside the app, in `Contents/Resources/Licenses`.

| Part | Version | Licence | Used for |
| --- | --- | --- | --- |
| [FFmpeg](https://ffmpeg.org) | 9.0.3 | LGPL 2.1 or later | Video, audio, GIF, WebP and PNG |
| [LAME](https://lame.sourceforge.io) | 3.100 | LGPL | MP3 |
| [libwebp](https://chromium.googlesource.com/webm/libwebp) | 1.6.0 | BSD | WebP |
| [Opus](https://opus-codec.org) | 1.5.2 | BSD | Sound in WebM |
| [libvpx](https://github.com/webmproject/libvpx) | 1.16.0 | BSD | Picture in WebM |
| Blood's runtime | 0.0.26 | MIT | The disk scanner |
| [MLX](https://github.com/ml-explore/mlx), [mlx-swift](https://github.com/ml-explore/mlx-swift) and mlx-c | 0.32.5, 0.33.1 | MIT | Running the upscaling models |
| [fmt](https://github.com/fmtlib/fmt) and [JSON for Modern C++](https://github.com/nlohmann/json) | as in mlx-swift 0.33.1 | MIT | Inside MLX |
| metal-cpp | as in mlx-swift 0.33.1 | Apache 2.0 | Inside MLX |
| [swift-numerics](https://github.com/apple/swift-numerics) | 1.1.1 | Apache 2.0 | Inside mlx-swift |
| [mflux](https://github.com/filipstrand/mflux) | adapted code | MIT | The Swift versions of SeedVR2 and Kandinsky ImageSR follow its layout |
| [4xNomosWebPhoto_RealPLKSR](https://huggingface.co/Phips/4xNomosWebPhoto_RealPLKSR) by Philip Hofmann | 49d5da1 | [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/) | The Fast model in Upscale Image, unchanged |

These two are not in the app. Upscale Image downloads them from Hugging Face if you ask it to.

| Model | Made by | Licence |
| --- | --- | --- |
| [SeedVR2 3B](https://huggingface.co/AbstractFramework/seedvr2-3b-4bit), in 4 bits | ByteDance Seed | Apache 2.0 |
| [Kandinsky ImageSR 2.0 Flash](https://huggingface.co/mflux-community/kandinsky-imagesr-2.0-flash-mflux-q4), in 4 bits | Kandinsky Lab | MIT, with an Apache 2.0 part |

FFmpeg runs as a separate program and is built from unchanged source by `Scripts/build-ffmpeg.sh`, with no GPL or non-free parts. To use your own build, replace `ffmpeg` and `ffprobe` in `Contents/Helpers`, then sign the app again.

Claude Code, Codex and Copilot are not included. The app runs the copy you installed yourself.
