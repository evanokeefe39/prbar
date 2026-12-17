# PRBar

PRBar shows how many of your GitHub pull requests merged today, right in the macOS menu bar. Click the count to see a sparkline across all repositories your GitHub account can access.

> **Disclaimer:** PRBar was built in 10 minutes with GPT Astra 6.3 as a coding challenge. Treat the counts as a personal activity snapshot, not a measure of productivity.

## Build and run

Use macOS 26 or later with Xcode Command Line Tools and [GitHub CLI](https://cli.github.com/). PRBar expects `gh` at `/opt/homebrew/bin/gh`, the default Homebrew location on Apple silicon.

If you haven't already, run `brew install gh` and sign in with `gh auth login`.

```sh
git clone https://github.com/evanokeefe39/prbar.git
cd prbar
mkdir -p PRBar.app/Contents/MacOS
cp Info.plist PRBar.app/Contents/
swiftc -O -parse-as-library *.swift -o PRBar.app/Contents/MacOS/PRBar
codesign --force --sign - PRBar.app
open PRBar.app
```

PRBar runs without a Dock icon. To keep it handy, move `PRBar.app` to Applications.

## Start at login (optional)

After moving the signed app to Applications, run:

```sh
/Applications/PRBar.app/Contents/MacOS/PRBar --register-login
```

The command reports the login item status and exits without opening PRBar. If approval is needed, enable PRBar in **System Settings → General → Login Items & Extensions**. You can also turn it off there. Launching PRBar normally never registers it.

## Reading the chart

| View | History | Latest point |
| --- | --- | --- |
| Day | 14 days | Since local midnight |
| Week | 8 weeks | Since Monday |
| Month | 6 months | Since the first of the month |

PRBar counts pull requests you authored by their merge date, regardless of who merged them. The last point covers the current period so far. The menu bar always shows today’s count.

PRBar shows cached merge dates immediately when available, then refreshes on launch and every 10 minutes. Incremental refreshes reuse saved history and fetch recent changes from GitHub. Click **Refresh** to update immediately. If a request fails, the last known counts stay visible and may be out of date. Check `gh auth status` and confirm your account has access to the repositories you expect.

## License

[MIT](LICENSE) © 2026 Evan O'Keefe
