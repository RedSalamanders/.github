# Project release

[Unified CI](CI.md) owns native qualification and artifact promotion. This contract owns the release request from the version change through publication.

## Release request

The five applications use the generated `project-release.yml` caller and one shared Windows picker. Open it from the application checkout.

```powershell
pwsh -NoProfile -STA -File ./.ci-engine/Tools/Start-ProjectRelease.ps1
```

The picker lists `main` and protected `maintenance/<line>` branches. Selecting a branch reads the version from its current source commit and fills the next minor version. **Next major** increments the major version and sets minor to zero. A maintainer can type a higher `major.minor` directly. Source branches must have the reviewed qualification caller and the same release engine pin as current main.

**Release** publishes the qualified ZIPs on GitHub. **Release + WinGet** publishes those ZIPs and submits the WinGet package after installation passes on both native architectures. The WinGet catalog updates after the upstream PR is accepted. **Preview** in GitHub Actions or the picker's `-Preview` switch reports versions without requesting a release.

## Version and merge

New application pins move the version base from `.ci/project.json` into the existing product version header. `Update-ProjectPin.ps1` checks that the two values agree before removing the duplicate. Older application commits and the SDK retain manifest-version reads. RedTilde also records the release series in its capability and vcpkg metadata and updates those two values in the version PR. The qualified commit's existing build number formula supplies the third version field.

The picker uses the operator's GitHub CLI identity to open or reuse a version PR in the application repository. The trusted main action verifies the PR target, exact head, single commit and expected version file changes. It requests a normal exact-head merge after all three GitHub Actions compiler-free checks succeed. GitHub enforces the branch's merge policy. If review is required, the action can continue after that PR merges. The run summary links to the PR, and a fresh dispatch with the same PR resumes after a timeout.

## Qualification and publication

The action reads the version PR's merge event and verifies that its commit belongs to the selected branch. A reviewed engine pin update may change the manifest's engine SHA and update that SHA in the generated workflow callers after the version merge. The same PR can then resume using qualification for the new pin. Other native input changes supersede the request.

The action selects a matching original native qualification or dispatches the existing `qualify.yml` workflow on the verified branch. This explicit dispatch also covers merges made by the repository token, for which a push workflow may not start. Maintenance qualification requires a protected branch and uses its own state ref under `ci-state-maintenance/<line>`. Native architecture lanes, both Release regression gates, production smoke and artifact hash checks apply to both source branches.

Publication and the qualification coordinator use trusted pinned workflow definitions. PR jobs never compile. Publication writes qualified ZIPs and the tag for the exact qualifying source. A maintenance release leaves the GitHub latest-release selection with main. WinGet installs the released bytes from their anonymous URLs, checks installed commands and cleanup, then uses the dedicated credential to submit manifests through its fork. The existing `Publish qualified ZIPs` action remains available for preparing or promoting retained main artifacts and retrying WinGet after GitHub publication.

An unmerged version PR, a changed source or pin, failed qualification, missing ZIPs, or conflicting tag or asset blocks promotion. A failed WinGet submission retains the released GitHub ZIPs. The same release request can reuse the existing exact release and its eligible evidence. GitHub reports the failed endpoint when the submission credential or fork operation is refused.
