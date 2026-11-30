# Dots & Boxes for iPhone and iPad

Native SwiftUI version of the web game in the folder above. The game logic
(engine, bot, online protocol, name filter, rating prompt rule) is the
`DotsCore` package, testable on Linux:

    cd DotsCore && swift test --skip LiveRelay

**On Linux (development):** `xtool dev build` builds the app from
`Package.swift` + `xtool.yml`; `xtool dev` installs it on a connected
iPhone/iPad.

**App Store:** `.github/workflows/ios-testflight.yml` (in the repo root)
generates an Xcode project from `project.yml` with XcodeGen on GitHub's Mac,
signs it with the App Store Connect API key from the repo secrets, and
uploads it: `gh workflow run ios-testflight.yml`. The build number is the
workflow's run number; the version is `CFBundleShortVersionString` in
`Info.plist`.

nginx.conf keeps `/ios/` and `/.github/` out of the website.
