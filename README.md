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

PRBar counts pull requests you authored by merge time, whoever merged them. The line starts at zero and ends at the current time. Hover over elapsed intervals for their count and running total. Blank space after the dot is future time.

- **Day** and the badge reset at 06:00 local time, independently of refresh. The hourly chart runs to midnight, then extends to 06:00 during the overnight hours.
- **Week** runs Sunday midnight to Sunday midnight, with daily counts.
- **Month** runs from the first to the next first, with daily counts.

The percentage compares the same local time last period, capped at the end of a shorter month. “New” means the prior count was zero; two zero counts show 0%. Updated shows the last successful refresh this session.

## Refreshing

PRBar shows cached merge dates when available, then refreshes on launch and every **30 seconds** by default. Use the interval menu beside **Refresh** to choose **5s, 10s, 15s, 30s, 1m, 5m, or 10m**. The countdown restarts immediately and PRBar remembers your choice across launches. Short intervals use more of your GitHub API quota.

Click **Refresh** (⌘R) for a manual update. PRBar ignores clicks while an update is running or within five seconds of its start. Updates never overlap. A manual update restarts the automatic countdown.

Incremental refreshes reuse saved history and fetch recent changes from GitHub. If a request fails, the last known counts stay visible and may be out of date. Check `gh auth status` and confirm your account has access to the repositories you expect.

## Diagnostics

Quit PRBar first. Run the release executable directly to see debug events on standard error, even when macOS filters debug logs:

```sh
/Applications/PRBar.app/Contents/MacOS/PRBar --debug
```

Alternatively, run `open /Applications/PRBar.app --args --debug`. To watch unified logs, start this in another terminal before launching:

```sh
/usr/bin/log stream --level debug --predicate 'subsystem == "local.prbar.PRBar"'
```

Events include refresh timing, cache decisions, page counts and failure stages, not account IDs or GitHub responses. Quit and reopen normally to disable debug logging. The flag is not saved. Errors still go to unified logging.

## License

[MIT](LICENSE) © 2026 Evan O'Keefe
