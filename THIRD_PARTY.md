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

FFmpeg runs as a separate program and is built from unchanged source by `Scripts/build-ffmpeg.sh`, with no GPL or non-free parts. To use your own build, replace `ffmpeg` and `ffprobe` in `Contents/Helpers`, then sign the app again.

Claude Code, Codex and Copilot are not included. The app runs the copy you installed yourself.
