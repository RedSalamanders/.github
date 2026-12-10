# RedSalamanders shared CI

One versioned CI engine serves RedSalamander, DxUi, RedXe, RedPrism, RedTilde and RedMonitor. Each project pins its reusable workflows and engine checkout to the same immutable commit and supplies a reviewed `.ci/project.json` adapter manifest.

Local build/runtime/tooling evidence includes the actual generated engine inputs
through `Tools/Modules/Ci.SourceInputs.psm1`'s `Get-CiPinnedEngineInputsIdentity`.
It requires the project's independent clean `.ci-engine` checkout at the exact pin
and hashes raw current source bytes; it grants no test pass or hosted authority.
The SDK bootstrap keeps its existing API through the same shared raw-byte routine.

PRs run formatting and compiler-free tooling. Main changes are classified cumulatively and admitted after five quiet minutes. Native x64 and ARM64 Release test builds must both execute and pass their regressions before either production Release build starts. Qualified application ZIPs remain internal artifacts until an explicit publication action promotes their unchanged bytes. DxUi retains SDK ZIPs as internal qualification artifacts and has no publication workflow or winget application.

The manual `integration-capabilities.yml` probes server-issued read-only cache access
with a unique synthetic save attempt. Retain and review its raw save-step log as well
as the mode/cache-catalog report; a service failure is inconclusive. It runs no compiler
or product code and grants no native, merge or delegated-coverage verdict.

Long benchmarks, repeated stress, Debug and ASan qualification are explicit manual actions. Dependency and security monitoring remain automated without native builds.

The optional `integration-execution.yml` caller runs a frozen candidate as a manual
native shadow campaign under its own trusted-main isolated branch. It supplies no
required merge check, local delegation or main adoption. Operator admission, project
rollout and hosted acceptance remain open; see [the candidate contract](Specs/Integration_Candidates.md).
After rollout, `Tools/Start-CandidateShadow.ps1 -Root <clean current main> -PullRequest <PR>
-ExpectedIdentity <independently frozen identity> -WhatIf` previews operator admission.
Its append-only request journal and dispatch acknowledgment supply no execution verdict.
The optional trusted-main `integration-report.yml` manually verifies original native
artifact bytes and reports them on the exact PR head. It accepts no saved verification
JSON and grants no required-check enforcement, local delegation or main adoption.
Manual diagnostic qualification accepts `platform=x64`, `platform=ARM64` or the compatibility default `platform=All`.
The chosen architecture is recorded by its native evidence; single-architecture diagnostics do not advance Release publication.
Normal and manual native jobs reuse repository-scoped vcpkg package archives, including compatible fallback caches after engine/tooling changes. The pinned package manager still checks package ABI identity; product builds and test evidence remain independently required.

Before implementing cross-repository SDK distribution, the manual `sdk-artifact-access.yml` diagnostic checks
the engine repository's ordinary read-only workflow token against an existing successful DxUi main qualification
artifact. For example: `gh workflow run sdk-artifact-access.yml --ref main -f producer_run=42442938301 -f artifact_name=production-x64`.
It requests download authorization without downloading SDK contents or logging signed URLs. Its retained result
establishes only that caller's access capability; it is not SDK or native qualification and creates no credentials.

Authenticated SDK transfer uses `Tools/Import-HostedSdk.ps1 -Root <consumer> -IdentityFile <independently evaluated .build identity JSON> -RunId <producer> -Attempt <attempt>`.
The [SDK transport contract](Specs/SDK_Cache.md#authenticated-hosted-sdk-transport) binds the reviewed producer
workflow/engine, native architecture job and server archive digest, then atomically imports verified dependency
bytes. It retains original manifests and diagnostics. Consumer adoption and product qualification remain separate.
`Ci.SdkPreparation.psm1` supplies admitted main Release adapters with a lock-bound descriptor after canonical
bootstrap and independent actual-key acquisition. Only explicit entries in `Policy/sdk-distribution.json` are
eligible. Missing distribution or a verified compiler/environment mismatch retains source; corrupted data fails.
The three existing pins now select `QualifiedAbiV2` from successful native x64/ARM64
producer attempts. All six archives have passed authenticated import checks. Legacy
transport remains explicit and unchanged. Each client still needs a matching pin,
actual compiler/ABI admission and native application acceptance; dependency bytes
alone supply no product verdict.

SDK-linking project wrappers share `Tools/MSBuild/Ci.SdkConsumer.targets` for live-reader and per-file ABI
checks. Explicit `Tools/Test-SdkConsumerPolicy.ps1` runs actual MSBuild admission controls with a held verified
SDK, without product compilation or a native runtime verdict. See the [SDK contract](Specs/SDK_Cache.md).
Local/manual qualification keeps the existing source recipe. Create-only expected-key and outcome records under .build/evidence/sdk-input-preparation accompany native artifacts. Hosted consumer acceptance is tracked separately.

The separate `Ci.LocalSdkSnapshot.psm1` data foundation captures immutable, explicitly
local-unpinned payloads with dirty-source invalidation and entry leases. Pinned SDK
and pinned application readers reject that role. Explicit local dependency and
compiler leases feed the shared local application build broker; products own
their literal build adapters, including explicit absence of a configurable test switch.
Local outputs retain actual linker input evidence
and cannot satisfy pinned qualification or publication. See the [snapshot
contract](Specs/SDK_Cache.md#local-unpinned-snapshot-data-foundation).

Organization-owned implementation plans are indexed in [Specs/Plans/WIP](Specs/Plans/WIP/README.md). Completed plans move to [Specs/Plans/Done](Specs/Plans/Done/README.md) under the [plan lifecycle rule](AGENTS.md#plan-lifecycle), after implementation, validation and normative documentation closeout.

DxUi's coordinated adapter can hand off the exact Release library/PDB inputs from successful regression to
production within one run and attempt. Complete native identities and bytes are verified again; missing or
incompatible inputs rebuild from source. Both architecture gates and extracted-SDK qualification remain required.
The handoff grants no test verdict and does not yet distribute pinned SDKs to the five applications.

The normative contract is [Specs/CI.md](Specs/CI.md). Engine behavior tests use actual temporary Git histories and deterministic coordinator events:

`Tools/Get-IntegrationCandidate.ps1` freezes exact PR/main/synthetic-merge inputs through read-only API and
Git acquisition. Its [strict input-only contract](Specs/Integration_Candidates.md) grants no native result,
merge gate, local delegation or main adoption. Replacement/delegation/adoption are
deferred by the 2026-11-11 decision to retain current local/main gates; optional
manual tools do not introduce another required pre-merge native campaign.

```powershell
./Tests/Test-Engine.ps1 -TestRoot Z:/RedSalamander.Perf
./Tests/Test-SdkCache.ps1 -TestRoot Z:/RedSalamander.Perf
./Tools/Test-ChangelogWorkflow.ps1 -ScratchRoot <existing descendant of Z:/RedSalamander.Perf>
./Tests/Test-ProjectModules.ps1 -TestRoot Z:/RedSalamander.Perf
./Tests/Test-AgentGuidance.ps1 -TestRoot Z:/RedSalamander.Perf
./Tests/Test-ScopedTesting.ps1 -TestRoot Z:/RedSalamander.Perf
```

Scoped testing (`Test-Changes.ps1`, with the `Build/ScopedTesting.psm1` and `Build/TestRunEvidence.psm1` module
shims) is one engine planner and runner driven by each product's `Tests/test-scopes.json` version 2
([schema](Schemas/test-scopes.schema.json)); its behaviors and data are the
[scoped testing contract](Specs/ProjectCommands.md#scoped-testing). Its fixtures use stub product scripts and never
compile.

Shared product commands, starting with the changelog suite (`Test-Changelog.ps1`, `Fold-Changelog.ps1`,
`Submit-ChangelogFold.ps1`), are implemented once under `Tools/` and run in each product through a thin shim of the
same name and parameters copied from `Templates/Project/`. The shim refuses with one message unless the product's
`.ci-engine` is its own clean checkout at the exact pin; see the [project commands contract](Specs/ProjectCommands.md).

The [SDK storage contract](Specs/SDK_Cache.md) defines immutable dependency byte storage, full manifest and
payload verification, atomic publication and process reader leases. Its synthetic controls run on Windows
and Ubuntu. Native identity acquisition, SDK producer/consumer integration and cache-hit acceleration remain
under implementation; the storage module grants no test or qualification result.

The shared explicit local pinned-SDK consumer seam verifies full input identity and holds a reader through
application compilation. Its live-owner MSBuild guard refuses stale settings. Application adoption and hosted
artifact authentication remain separate; see the [local input contract](Specs/SDK_Cache.md#explicit-local-pinned-application-input).

Implementation is recorded by [RedSalamander I55](https://github.com/RedSalamanders/RedSalamander/blob/main/Specs/Plans/Done/CI_OrganizationStandardization_2026-10-29.md); remaining live acceptance is owned by [I56](https://github.com/RedSalamanders/RedSalamander/blob/main/Specs/Plans/WIP/CI_HostedAcceptance_2026-10-31.md). A local test pass is not native project qualification.

All six projects have canonical callers for compiler-free PR/main coordination, serialized main qualification, manual formatting, manual diagnostic qualification and compiler-free security. The five applications additionally have a manual publication caller; SDK projects have a manual pinned dependency-input producer. Tools/Update-ProjectPin.ps1 updates the manifest and callers together from a clean, exact engine checkout; it removes an SDK's unchanged legacy publication caller and refuses to discard custom workflow changes. Conformance refuses SDK product-publication routes, moving pins and workflow-only pin updates.

Pin maintenance also replaces the original global Markdown exclusion with owned prose patterns and adds every
agent harness instruction, skill and settings path a manifest lacks. Current
conformance refuses extension-wide exclusions that could hide new runtime/test inputs; explicit runtime
includes retain precedence. Historical source/artifact manifests remain readable under their original identity.

Operator actions start from the product's main branch. Formatting names an open same-repository PR and explicitly requests new checks after its narrow fast-forward commit. Manual native retry requires retry=true for already admitted inputs. Extended qualification selects Debug, ASan Debug or Release and Normal or Full scope; it cannot qualify a public release. Publication selects an original successful main qualification run and defaults to Prepare. Release promotes its ZIPs, and Winget requires the published anonymous URLs and native install evidence before submitting manifests with the dedicated credential.

From an application checkout, open the [project release picker](Specs/ProjectRelease.md) with
`pwsh -NoProfile -STA -File ./.ci-engine/Tools/Start-ProjectRelease.ps1`. Select the branch and version, then choose
**Release** or **Release + WinGet**. The action merges the version PR through normal GitHub checks and obtains the
qualified ZIPs before publishing. The GitHub **Project release** action also offers **Preview**.

No release or winget submission is part of engine validation. Ninety-day qualification artifacts may expire: operators then run an explicit fresh native qualification rather than reconstructing old ZIPs. Public reusable workflows let public and private products share the engine without changing product visibility.

The winget idempotency implementation derives from the MIT-licensed RedSalamander module; its original notice is retained in [ThirdParty/RedSalamander/LICENSE.txt](ThirdParty/RedSalamander/LICENSE.txt). This does not assign a license to an application.

The compiler-free organization dependency report is produced by .github/workflows/dependency-status.yml (weekly/manual) and Tools/Get-DependencyStatus.ps1. It inventories the six exact main trees, custom source locks, vcpkg pins and the latest engine tag without adoption or compilation. Unreadable/private repositories fail complete-coverage status while retaining readable results; the JSON report states remaining native/vendored vulnerability coverage limits. Run Tests/Test-DependencyStatus.ps1 for the seven independent API fixtures.

Optional winget.smokeTests declare bounded product-specific installed-alias commands in the reviewed adapter; the shared engine always exercises every alias with --help. Native installed registration, alias target/version and exact cleanup are required before submission. The installer does not rely on upstream source correlation for an unpublished package.

Frozen merge-queue inputs can be inspected with `Tools/Get-MergeGroupInputs.ps1 -Root <project> -EventPath <event.json>`.
Independent current-main/queue-ref APIs and fetched Git objects must agree before and after acquisition.
This input-only command grants no native test verdict, PR membership, merge authority or result adoption;
see [the candidate contract](Specs/Integration_Candidates.md).

The manual integration-branch-capability workflow tests a synthetic cache-scope fallback:
create one unique ci-integration-probe/<32 lowercase hex> branch at the reviewed main commit,
dispatch mode=write there, then mode=read on the same frozen main commit. Use the exact
isolation_ref, expected_commit and matching integration-branch-<suffix> cache_key in both.
Authenticate both original reports and actual run/ref/attempt/controller identities before
claiming the pair. No candidate code executes and no validation obligation is delegated.

Tools/Get-CandidateExecutionInputs.ps1 freezes only future manual shadow-run inputs
under an exact hosted isolated-controller context. Its canonical batch and original
candidate snapshot supply no native verdict, merge check or adoption permission.
The required native execution and trusted result/reporting path remain under development.

`Tools/Get-CandidateRunEnvelope.ps1 -Root <project> -PullRequest <number>
-ExpectedIdentity <canonical identity> -RunId <run> -Attempt <attempt>
-IsolationNonce <original nonce>` independently authenticates the successful isolated
producer metadata and original artifact digests. It reacquires current candidate and
attempt state, runs no product code and supplies no native/merge/adoption verdict.
Use `Tools/Get-CandidateNativeResult.ps1` with the same inputs and `-OutputRoot <existing
owned evidence directory>` to download and independently verify original archive,
receipt, tested profile and canonical evidence bytes. It retains failures and refuses
post-transfer candidate/attempt/catalog movement. It executes no downloaded code and
does not grant merge, local delegation, adoption or production permission. Actual
hosted verifier acceptance and required merge enforcement remain open.

Shadow admission requires the three successful GitHub Actions CI and security checks
on the exact candidate head. Missing, pending, failed, stale or wrong-app checks
stop admission before the next remote write. Original successful
check identities are retained in the frozen journal. These prerequisites supply no
native or merge verdict and do not replace the still-open capacity/enforcement gates.

Owned Windows engine children get private compiler metadata endpoints. Product
contained launchers can reuse Set-CiNativeProcessEnvironment at their own launch
boundary. The manual native component control is Tests/Test-NativePdbIsolation.ps1;
pass explicit reviewed HarnessRoot, EngineRoot, existing marked TestRoot and discovered
x64 CompilerPath. It compiles only owned fixtures, refuses compiler-free calls and
retains provenance. Passing it grants no product/platform/native merge verdict.
