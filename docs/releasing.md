# Making a release

## Once

1. Join the [Apple Developer Program](https://developer.apple.com/programs/). It's paid, by the year.
2. In Xcode, open Settings, then Accounts, sign in, choose Manage Certificates and add a **Developer ID Application** certificate.
3. Find its full name with `security find-identity -v -p codesigning`.
4. Make an app-specific password at [account.apple.com](https://account.apple.com), then save it in the keychain. It asks for the password, so nothing ends up in a file:

   ```bash
   xcrun notarytool store-credentials pocketknife --apple-id YOUR_APPLE_ID --team-id YOUR_TEAM_ID
   ```

## Each time

1. Change `version` in `Sources/Registry/AppInfo.swift`.
2. Run `Scripts/test.sh`, then the checks inside the app listed in [CONTRIBUTING.md](../CONTRIBUTING.md).
3. Build, sign, notarize and pack it:

   ```bash
   SIGN_IDENTITY="Developer ID Application: YOUR NAME (TEAMID)" NOTARY_PROFILE=pocketknife Scripts/package.sh
   ```

4. Copy the disk image to another Mac or another user account. Open it, turn on the Finder extension, and convert one file.
5. Tag the commit, make a GitHub release, and attach the disk image and its `.sha256` file.
6. Attach the source archives from `.build/ffmpeg/src` too. The app ships FFmpeg and LAME under the LGPL, which asks that their source is offered alongside.
