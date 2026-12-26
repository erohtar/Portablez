# Portablez

Build a portable folder from a trusted Windows installer, archive or application directory. Portablez redirects application data into the package and can check what still lands in the Windows profile and registry. Run a second copy from a different location in Windows Sandbox to test whether the package travels.

**[Download for Windows x64](https://github.com/erohtar/Portablez/releases/latest)** · [Setup](#setup) · [Command line](#commands) · [What the check means](#what-the-check-means)

**New in 1.2.0** · [Ask Codex or Claude](#ask-codex-or-claude) to inspect a Sandbox screenshot, handle dialogs and design reusable fixes. Replay verified lessons without AI and optionally share them on GitHub. See the [agent guide](Lessons/CONTEXT.md#visual-troubleshooting).

![Portablez showing the input, profile, destination picker and automatic Sandbox check](Portablez.png)

## Setup

1. Download the Windows x64 release ZIP and compare its SHA-256 with `SHA256SUMS.txt`. The release is unsigned. If Windows marks it as downloaded, review the source and only if you trust it and your policy permits, use **Properties → Unblock** on the ZIP before extraction. Extract the entire folder to a writable location. Keep `Portablez.exe` beside its scripts and `src` directory.
2. Put [PortableApps.com Launcher](https://portableapps.com/development) and [7-Zip Portable](https://portableapps.com/apps/utilities/7-zip_portable) together in a trusted apps folder. Portablez uses the Launcher developer package's bundled NSIS compiler. The [PortableApps.com Platform](https://portableapps.com/download) is optional for menu integration.
3. Open `Portablez.exe`. Choose **PortableApps tools** and select the folder containing `PortableApps.comLauncher` and `7-ZipPortable`. The app remembers it in `PortableApps.txt` next to the EXE. No third-party tools or target installers are included in the ZIP.
4. For capture, automatic setup, testing and repairs, have Windows Sandbox available. These checks use the classic Windows Sandbox client and English desktop prompts. Without it, clear the test checkbox and use an extracted folder or a directly supported archive.

For direct MSI extraction, put the complete [lessmsi distribution](https://github.com/activescott/lessmsi/releases) in `lessmsi` next to `Portablez.exe`, or save the full path to `lessmsi.exe` in `lessmsi.txt`. Alternatively, use **Capture in Sandbox**.

Portablez uses Windows PowerShell 5.1, WPF and the .NET Framework. The EXE requests [RemoteSigned for its own PowerShell process](https://learn.microsoft.com/en-us/powershell/module/microsoft.powershell.core/about/about_execution_policies?view=powershell-5.1). It makes no permanent execution policy change. Group Policy takes precedence.

## First run

1. Drop one trusted offline EXE, MSI, ZIP, 7z or a folder containing just the application. You can also drop it onto the EXE in Explorer.
2. Choose the parent under **Destination folder**. The default is the configured apps folder. Use **Browse** to choose or create another folder, or **Use PortableApps** to reset it. Portablez creates a new app folder inside it.
3. Leave **Auto** and **Test, repair and retest automatically** selected. Click **Build package**. For detected Inno Setup and install4j installers, **Build via Sandbox** runs setup with defaults in a disposable guest. For custom options choose **Capture in Sandbox**. Automatic builds with no specified name get a numbered folder if the default already exists. Existing folders and Data are preserved.
4. Leave Sandbox alone while the app opens, closes, moves and opens again. A separate raw copy runs last. **Compare paths** shows what changed after exit, while the app was open, and in Data. Filter by the app or publisher. **Audit reports** reopens previous results.
5. On success choose **Yes** to start or refresh the official PortableApps.com Platform. **No** skips that step. Apps in the default folder can still appear on the next scan. For an external destination, **Yes** adds a small launcher pointing at the package. Moving that package or changing its drive letter breaks the link. No menu update is offered for a failed build or an audit that needs review.
6. Choose **Open destination**. Run the top-level launcher only after reviewing the result. For example, use `ObsidianPortable.exe`. Launching the EXE under App bypasses the settings rules. Close any installed instance first. Wait for the launcher to exit before disconnecting a drive.

Keep the entire package together. Put Obsidian vaults under `Data\Vaults` inside the package if you want the packaged path repair to follow them. Back up Data before upgrades. The builder never merges or replaces it.

## Tested apps

Stremio 5.0.29 uses WebView2. Closing the window hides it. Choose **Quit** from the system tray before moving the package or unplugging the drive. The offline test checks startup, settings, relocation and exit. Catalog access and playback need a separate online check.

Compatibility varies. During development all ten previously tuned installers passed an unattended replay. In a separate trial of ten unseen installers, five passed, including three that needed automatic repairs. Those small samples cannot predict the outcome for another installer. Audit your own version before relying on it.

The tested Zettlr build skipped the automatic tutorial. Opening documents later may still create Windows Recent links. SiYuan 3.9.0 uses a hash-checked edit to an unpacked script to keep its configuration in Data. Altair's update manifest stays in Other, so rebuild it from a new installer to update. Tribler uses the machine's existing Edge browser and a separate profile under Data. Close the browser and quit Tribler before moving it. Network functionality was outside the offline test.

### Automatic repair

Portablez builds in a temporary folder. The default check compares the app, a moved copy and the underlying executable. If the guest shows a recognized problem, Portablez applies a limited repair and tests again in a new guest. The limit is four attempts. Each repair runs at most once. Look in the last report's `attempts.json` for the sequence. A healthy result means the observed launches, exit and file checks passed. The [repair rules](src/Repair.ps1) do not execute instructions from guest error messages.

An unrecognized startup failure stops the build with diagnostic evidence under Reports. A completed comparison with unresolved changes is labeled **Needs review**. Use the individual report to inspect the paths. An unknown installer format or multiple plausible applications may still need manual capture or selection. **Test a package** is a separate inspection of an existing package and leaves its files unchanged. For command-line automation pass `-Audit` to [Build.ps1](Build.ps1).

Leave the launcher running until the app fully exits. Tray apps such as Ente Photos need their Quit command. Some Electron apps temporarily register a URL handler. PortableApps restores the previous handler on a normal exit. Avoid running an installed copy at the same time.

## Ask Codex or Claude

1. Optionally install and sign in to [Codex CLI](https://developers.openai.com/codex/noninteractive/) or [Claude Code](https://code.claude.com/docs/en/cli-reference). Check that `codex --version` or `claude --version` works in a new terminal, then reopen Portablez. A chat window alone is insufficient. No AI account is needed for ordinary builds or for replaying a lesson.
2. After **Action stopped**, an ambiguous main EXE or **Needs review**, choose **Ask Codex** or **Ask Claude**. Review the summary, which can include executable basenames, diagnostic categories, previous actions and app registration names. The CLI may send this to an online service and bill your account. If a Sandbox screenshot is available, check the preview for private information. **Include this Sandbox screenshot** starts unchecked. Select it only if you want to send the entire pictured guest desktop. **Cancel** sends nothing.
3. The assistant can choose a profile, design a new sequence of clicks, keystrokes, waits and exit requests, or specify which observed registrations the launcher should protect. Portablez validates the instructions and tests one proposal in a fresh offline Sandbox. Only the guest interacts with the app. If another dialog or problem appears, use **Ask** again to review the new evidence and refine the lesson. Each request needs consent. A passing retry saves the combined recipe locally. Earlier packages stay in place.
4. To learn from other successful builds, set **Learn on pass** to a CLI and consent for this session. It starts **Off**. Only new builds that pass the full audit qualify. Replays and **Test a package** do not call a model automatically. If the CLI fails, the successful build remains available.
5. Keep **Auto** and the main EXE blank to reuse matching lessons without AI. Portablez checks the exact input fingerprint locally, including community lessons in this copy. A different version may need a new lesson. Keep Sandbox testing on. Use an explicit profile or `-IgnoreLessons` to bypass replay. Dialog actions run only during the audit. Users may still see first-run prompts when using the finished app. Launcher rules apply when running the package and can temporarily back up and restore individual Windows registrations. A crash can interrupt restoration.

**Share only if you choose.** On a new verified lesson, inspect the JSON before accepting the GitHub prompt. The input fingerprint and relative program name may identify private software. **No** keeps it local. **Yes** uses the signed-in [GitHub CLI](https://cli.github.com/) account to open a public PR to [erohtar/Portablez](https://github.com/erohtar/Portablez). It can create a fork. No Git checkout is needed. See [manual submission and troubleshooting](Lessons/CONTEXT.md) if GitHub CLI is unavailable. Merged lessons reach others when they update their copy.

## When direct extraction fails

Select a trusted offline EXE or MSI and choose **Capture in Sandbox**. Complete the setup inside the guest with app auto-launch disabled. Choose its main EXE in the guest picker. Portablez saves the containing folder under `Captures` and selects it as the next build source. Check that the folder includes all required libraries, then build. A nested bin directory may omit sibling resources. Capture needs a full offline installer, a free Sandbox and no reboot. Online stubs, Store packages, drivers, services, machine-bound activation and system extensions are poor candidates. No license restrictions are removed.

## What the check means

- Standard redirects profile, home, AppData and temp environment variables for the launched process. Electron adds user-data and cache switches. VS Code adds an extensions path. SumatraPDF uses its own settings switch. PAL also handles the 7-Zip registry tree and Obsidian URL handler for the matching apps. The latter two temporarily change those keys while running. A crash can interrupt restoration.
- Windows known-folder calls, hard-coded paths and child processes can bypass redirects. Default profile rules never move a whole existing AppData directory. Windows itself may still create shell, font, GPU, spelling and recent-use records. Sandbox snapshots show observed differences, including unrelated activity, without proving attribution. This is not a zero-write guarantee.
- The audit starts fresh without copying existing Data into the guest workspace. The package and source are mapped read-only and a unique report folder is writable. The guest can read the mapped package, including existing Data. Use trusted inputs. Sandbox testing does not make an unknown installer safe. It cannot prove every feature or save path works. Tray apps, first-run dialogs and command-line tools can need manual testing.
- Use **Test a package** to rerun an audit. If a specific app still writes outside Data, prefer its documented settings switch. Check [launcher rules](src/Profiles.ps1) before adding precise overrides. Avoid sweeping deletes or generic registry cleanup.
- Keep captures, app data and reports private. Diagnostics can include file paths, window titles and screenshots from the disposable guest.

## Commands

Run from this directory in Windows PowerShell 5.1. Use **PortableApps tools** once or pass `-Platform` to specify the tools folder. The command line defaults to that folder and never prompts to refresh the menu. Set `-Destination` to an existing parent or use `-AuditOnly` to keep just the report.

```powershell
.\Build.ps1 -Source 'D:\Downloads\ExampleSetup.exe' -Platform 'E:\PortableApps' -Audit
.\Build.ps1 -Source 'D:\Downloads\InnoSetupExample.exe' -InnoSandbox -Audit
.\Build.ps1 -Source 'D:\Extracted\Example' -Entry 'bin\Example.exe' -Name Example2 -Mode Standard -Destination 'E:\Apps'
.\Audit.ps1 -Package 'E:\Apps\Example2Portable'
.\Capture.ps1 -Source 'D:\Downloads\ExampleSetup.exe'
```

## Build from source

Run `powershell.exe -NoProfile -STA -File .\src\Compile.ps1` from a clean checkout. It creates the icon and compiles `Portablez.exe` using the .NET Framework compiler. Select the tools folder in the desktop app, then run `powershell.exe -NoProfile -STA -File .\tests\Verify.ps1`. The suite builds disposable fixtures. It does not launch a real installer.

## Credits

- [PortableApps development](https://portableapps.com/development), [format 3.9](https://portableapps.com/development/portableapps.com_format) and the [Launcher manual](https://portableapps.com/manuals/PortableApps.comLauncher/) informed the package layout and launcher lifecycle. Portablez is an independent project. Check each application's license before sharing generated packages.
- [Yadullah Abidi's Obsidian walkthrough](https://www.makeuseof.com/made-portable-windows-apps/) suggested the nested installer, vault relocation and raw comparison.
- Examples included SumatraPDF's app-data switch, FileZilla's environment settings, the 7-Zip and PuTTY registry rules and their path repairs.
