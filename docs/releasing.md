# Making a release

Releases aren't notarized. That needs a paid Apple Developer membership, and this is a free open-source project. The README tells people how to get past the warning, and how to build it themselves instead.

1. Change `version` in `Sources/Registry/AppInfo.swift`.
2. Run `Scripts/test.sh`, then the checks inside the app listed in [CONTRIBUTING.md](../CONTRIBUTING.md).
3. Build it and pack it:

   ```bash
   Scripts/package.sh
   ```

4. Download the disk image in a browser on another Mac or another user account, so macOS treats it like anyone's download. Follow both ways past the warning in the README, turn on the Finder extension, and convert one video and one picture.
5. Tag the commit, make a GitHub release, and attach the disk image and its `.sha256` file.
6. Attach the source archives from `.build/ffmpeg/src` too. The app ships FFmpeg and LAME under the LGPL, which asks that their source is offered alongside.
