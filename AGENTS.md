# Portablez

For testing, use `Build.ps1 -AuditOnly` or, where available, `tests\RunDraw.ps1 -Replay`. Keep reports only. Remove temporary downloads and generated test builds immediately after verification. Keep a full package only when requested as a deliverable. Never purge existing user packages.

Local Windows desktop tool and packaging pipeline. Start at [setup](README.md#setup). If a local `CONTEXT.md` exists, read it for project status, working folders and historical evidence.

| Task | Read |
| --- | --- |
| Build or test an app | [Quick guide](README.md) |
| Diagnose a failed install, verify or share a lesson | [Agent guide](Lessons/CONTEXT.md) |
| Inspect a guest screenshot or revise dialog steps | [Visual troubleshooting](Lessons/CONTEXT.md#visual-troubleshooting) and [guest actions](src/DialogGuest.ps1) |
| Change extraction, profiles or automatic repairs | [Builder](Build.ps1), [profiles](src/Profiles.ps1), [repair rules](src/Repair.ps1) |
| Interpret a Sandbox comparison | [Checks and limitations](README.md#what-the-check-means) |
| Verify a change | [Regression suite](tests/Verify.ps1) and [lesson tests](tests/Lessons.ps1) |

Keep discussion read-only. Never install on the host. Leave existing platforms (including any D drive platform) and app data intact. Use [host cleanup](src/Sandbox.ps1) for Sandbox. Never shut down a guest or kill a Sandbox process. Ask before sending diagnostics to an AI service and separately before publishing a lesson. Record changes, checks and remaining limitations in the nearest contract.
