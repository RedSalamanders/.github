# Shared project release action

The owning contracts are [Project release](../../ProjectRelease.md) and [Unified CI](../../CI.md).

1. Implement and qualify the common version picker, normal version PR merge, maintenance qualification and optional WinGet submission.
2. Pilot the generated caller on RedXe before pinning it in the other applications. Keep the product's current version and releases during read-only validation. Verify both release routes, a maintenance branch selection and refusals for stale or failed evidence.
3. Adopt through reviewed engine pin updates in RedSalamander, RedPrism, RedTilde and RedMonitor after the pilot. Update RedTilde's Static version contract alongside its migration. DxUi keeps internal SDK qualification.

## RedXe evidence

On December 10, 2026, RedXe main reported a default bump from `1.0` to `1.1` and a major option of `2.0`. It had no protected maintenance branch.
The [current WinGet version](https://github.com/microsoft/winget-pkgs/pull/438578) was `1.0.102`. The current GitHub release was [`1.0.774`](https://github.com/RedSalamanders/RedXe/releases/tag/v1.0.774).
The original [qualification](https://github.com/RedSalamanders/RedXe/actions/runs/48378366417) supplied all four ZIPs with matching two-architecture receipts. The locally generated manifest passed `winget validate`.
The original [WinGet run](https://github.com/RedSalamanders/RedXe/actions/runs/48394393872) passed both installs and received HTTP 404 in submission. Hosted execution of the new caller and a live submission using the publication credential remain acceptance steps.
