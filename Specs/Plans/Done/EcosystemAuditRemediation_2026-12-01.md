# Shared CI ecosystem audit remediation

**DONE · 2 December 2026 · published engine pin `deca88d3`**

The shared engine owns reusable workflows, admission, managed dependency policy and receipt verification. Product adapters own tests, smoke execution, and package layouts. This plan records the remaining work from CI-01–CI-04. Engine #137 and #138 already repaired the standalone Git policy imports. Start by preventing the five verified backward vcpkg updates and qualifying a pin that contains both import fixes.

The rollout used the published engine and exact receiving revisions. I61 and I63 retain general qualification and shared tool shims. [Unified CI](../../CI.md) · [Candidate admission](../../Integration_Candidates.md) · [Managed files and command contract](../../ProjectCommands.md) · [I61](../WIP/TestingAndIntegrationAcceleration_2026-11-09.md) · [I63](../WIP/SharedProjectTooling_2026-11-18.md)

## CI-01 Prevent automatic vcpkg downgrades

- [x] Recheck the five Dependabot PRs. All five were open on 2 December and changed only `vcpkg.json`. Microsoft's upstream comparison confirmed that `aeb162b7` is 100 commits ahead of `9eec002d` with zero commits behind.
- [x] Disable automatic vcpkg version update PRs in the managed template. Check the baseline movement from immutable PR base and head. Regenerate the template in the five receiving changes while keeping the independent tool pin and registry inputs under their owning restore policies.
- [x] Recheck each captured bot head against its published receiving merge. The deployed guard refused all five exact backward moves. Close the five unmerged proposals and retain their head and disposition records.
- Verify that the exact backward transition is refused, an approved forward update passes, an unchanged lock passes, and a project with an explicitly independent registry is handled correctly. Check generated project files against the engine pin. [Template](../../../Templates/ManagedProjectFiles/dependabot.yml) · [DxUi](https://github.com/RedSalamanders/DxUi/pull/365) · [RedTilde](https://github.com/RedSalamanders/RedTilde/pull/246) · [RedPrism](https://github.com/RedSalamanders/RedPrism/pull/134) · [RedXe](https://github.com/RedSalamanders/RedXe/pull/209) · [RedMonitor](https://github.com/RedSalamanders/RedMonitor/pull/195)

## CI-02 Qualify the repaired standalone import paths and roll the exact pin

- [x] Recheck the original candidate #463 failure before both native builds. The hosted x64 and ARM64 queue rechecks both reported missing `Resolve-CiCommit`. Verify candidate launch, queue recheck, reporting and result imports independently in fresh PowerShell runspaces. The four imports fail at `73bae6d3` and pass at `2ea3ed4`. The engine suite also passes the retained source, readiness, queue ref and attempt refusals.
- [x] Publish the engine changes on `main`. PR #139 merged at `deca88d3d3d23e564ae468fabcc10af5fca98ae7`, with the same tree as the locally verified PR head `2ea3ed4`. [Engine PR #139](https://github.com/RedSalamanders/.github/pull/139)
- [x] Integrate the seven receiving PRs with `.ci/project.json` and thin callers at the same pin. All seven published manifests use `deca88d3d3d23e564ae468fabcc10af5fca98ae7`. Save the exact heads, merge commits and hosted PR checks. Keep already admitted source, engine and run identity intact.
- GitHub's omitted check-run filter already means `latest`. The two query spellings carry the same default and do not require a separate defect fix. [Original candidate run](https://github.com/RedSalamanders/RedSalamander/actions/runs/46595253018) · [Engine #137](https://github.com/RedSalamanders/.github/pull/137) · [Engine #138](https://github.com/RedSalamanders/.github/pull/138) · [Checks API](https://docs.github.com/en/rest/checks/runs?apiVersion=2022-11-28#list-check-runs-for-a-git-reference)
- #463 is merged at `7d9d893`, so its failure is historical. The published engine ran the standalone import, candidate dispatch, queue recheck and independent result controls successfully on both hosted Linux and Windows. The candidate contract keeps additional native shadow campaigns opt-in. I61 retains that acceptance scope. [RedSalamander #463](https://github.com/RedSalamanders/RedSalamander/pull/463) · [Hosted engine proof](https://github.com/RedSalamanders/.github/actions/runs/46850326105) · [Candidate acceptance scope](../../Integration_Candidates.md#frozen-integration-candidate-inputs)

## CI-03 Bind smoke success to executed package checks

- [x] Require a version 1 package producer result for the three migrated applications. The engine binds execution status, source, platform, run attempt and archive bytes at staging, completion and publication. Historical frozen descriptors keep their existing receipt reader.
- [x] Merge the receiver changes in RedPrism, RedXe and RedMonitor. Their hosted x64 and ARM64 production checks executed and retained the exact clean-extraction results. RedMonitor recorded 17 Regression scenarios per architecture and owns LiveEtw and ContainedInstallation separately.
- Test executed success, failure, missing or skipped execution, stale archive bytes, wrong platform and unrelated source. Verify neither the test gate nor publication can be satisfied by a bare flag when executed smoke is required. Keep past evidence unchanged and decline reuse outside its scope. [Qualification and artifacts](../../CI.md#qualification-and-artifacts)

## CI-04 Reconcile member-naming coverage with the build policy

- [x] Align the six project configurations with RedHome H-27. Check required keys and first-party and imported header scopes in the compiler-free PR route. Expose semantic Clang-Tidy through an explicit invocation with exact compile database entries for the selected sources.
- [x] Verify the receiving scopes through the reviewed PR checks on each native project. Retain semantic Clang-Tidy coverage from the explicit nested-header fixture. PR checks report the semantic lane as skipped.
- Verify nested RedTilde headers, a deliberate product naming violation, imported headers excluded by the correct scope, and an intentionally skipped semantic lane that reports its actual verdict. Keep the engine's ownership confined to the shared contract and routing, with each product's actual naming behavior under its own specs. [Project commands](../../ProjectCommands.md) · [CI policy](../../CI.md)

## Verification and closeout

- [x] Run the engine suite in the existing owned marked test root. Retain original and repaired fresh-runspace results and exercise managed files, admissions, receipts and the compiler-free boundary.
- [x] Record implementation, merged inputs, and exact validation. The engine contracts, schemas and receiving adapter specifications carry the lasting rules. Move the plan and its index entry under the repository lifecycle rule.

## Local implementation and evidence

The engine branch `ej/ecosystem-audit-remediation-20261201` ends at `2ea3ed4304912b6ca5775ddcf9476ddacc9686e6`.
It includes implementation `9c1571b`, the single-ZIP receipt correction `6a1d6fa`, and the candidate and merge queue schema correction `2ea3ed4`.
The engine behavior suite passed 133 cases. The workflow linter passed all 14 shared definitions, and the dependency metadata suite passed seven cases.
The engine merge passed the hosted Linux and Windows behavior checks and both hosted WinGet environment checks. [Engine run](https://github.com/RedSalamanders/.github/actions/runs/46850326105)

Local evidence is below `Z:/RedSalamander.Perf/unified-ci/`.

| Check | Retained evidence |
| --- | --- |
| Final engine suite | `engine-20261202T075306801Z-14ab6fae91dd434fa06a6f9107f3c861/results.json` |
| Earlier failures used to verify the corrections | `engine-20261202T074511378Z-4af069e7b5c14b95a8fd5e36e585a9d7/results.json` and `engine-20261202T074937919Z-2f68238200f8497c940b1dca0504ee2f/results.json` |
| Standalone candidate imports at both engine pins | `candidate-imports-8a5cf758529a49339ef174739a825d98/results.json` |
| Executed x64 fixture ZIP and post-extraction mutation refusal | `extracted-package-a20ff2d2d4d2475c80f170b052fec0f5/results.json` |
| Actual Clang-Tidy nested-header positive and negative controls and PR refusal | `member-naming-d788d75f1efd407e979e371459485c07/` |
| Exact receiving Static and workflow checks and RedHome sibling validation on the merged pin | `ecosystem-receivers-deca88d3/` |
| Receiving validation on the earlier PR-head pin | `ecosystem-receivers-2ea3ed4/` |

The six native receiving checks passed with semantic Clang-Tidy reported as skipped. The explicit local Clang-Tidy fixture
diagnosed deliberate public, protected and private naming violations and filtered the imported header. RedTilde's existing
source naming check also passed 131 controls over 110 C++ files. The executed x64 ZIP was a synthetic fixture.

The independent receiving worktrees are below the engine checkout's `.build/audit-receivers/` on
`ej/ecosystem-ci-receiving-20261202`. Their manifests and native thin callers pin the engine merge.
RedSalamander and RedHome were rebased onto published main `13245dfb` and `63986f4` for submission.
Local compilation and rollout evidence is under `Z:/RedSalamander.Perf/unified-ci/ecosystem-rollout-deca88d3/`.

| Receiver | Submitted revision | Receiving PR |
| --- | --- | --- |
| RedSalamander | `cd2da2fe7d806039873add732e58b2be322eb006` | [#481](https://github.com/RedSalamanders/RedSalamander/pull/481) merged as `bfa67f0f` after the local Release x64 build and PR checks |
| DxUi | `97ed9db141a71a961039fe926fbb1e37ac716fce` | [#370](https://github.com/RedSalamanders/DxUi/pull/370) merged as `94d760c7` after the local Release x64 build and PR checks |
| RedTilde | `92046ddb208eb5d3ca0e412718dfa7714ecba477` | [#247](https://github.com/RedSalamanders/RedTilde/pull/247) merged as `f39c3d52` after the local Release x64 build and PR checks |
| RedXe | `f68011fa006b72220507ec8c154befcd612716fc` | [#210](https://github.com/RedSalamanders/RedXe/pull/210) merged as `e5143f17` after the local Release x64 build, package smoke and PR checks |
| RedPrism | `21fbabb65ddd2eadf614e567eb70ccc1051f48c5` | [#135](https://github.com/RedSalamanders/RedPrism/pull/135) merged as `ca8d094b` after the local Release x64 build, package smoke and PR checks |
| RedMonitor | `b8a1e33edd9efd4393a0293ce439b0a431fc6299` | [#196](https://github.com/RedSalamanders/RedMonitor/pull/196) merged as `f45de624` after the local Release x64 build, package smoke and PR checks |
| RedHome | `65d46249381a8eb8ca0d88169dd1b028d9a2198a` | [#243](https://github.com/RedSalamanders/RedHome/pull/243) merged as `5d76da34` with local and hosted documentation checks passed |

## Closeout evidence

All six local Release x64 builds passed. Each published native merge tree matched the tree compiled locally. RedHome
passed its local and hosted documentation checks. `rollout-summary.json` indexes the six build results, RedHome validation,
the seven published merges and the separately verified hosted smoke bundles under the local evidence root.

Each hosted qualification below ran attempt 1 from its published merge and engine pin. The downloaded admission descriptor,
regression receipts, production receipts and archives passed Complete verification with the pinned engine.

- RedMonitor x64 and ARM64 production smoke passed at `f45de624`, with 17 Regression scenarios per architecture. The original bundle passed the pinned engine's local Complete verification and is retained under `hosted/RedMonitor-46857145406-attempt-1/`. [RedMonitor main qualification](https://github.com/RedSalamanders/RedMonitor/actions/runs/46857145406)
- RedXe x64 and ARM64 production smoke passed at `e5143f17`. The original Complete bundle bound both portable ZIPs and both symbol companions to the run and matching architectures. It is retained under `hosted/RedXe-46857615323-attempt-1/`. [RedXe main qualification](https://github.com/RedSalamanders/RedXe/actions/runs/46857615323)
- RedPrism x64 and ARM64 production smoke passed at `ca8d094b`. Both ZIPs and their matching receipts are retained under `hosted/RedPrism-46858201195-attempt-1/`. [RedPrism main qualification](https://github.com/RedSalamanders/RedPrism/actions/runs/46858201195)
