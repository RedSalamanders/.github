# Shared CI ecosystem audit remediation

**ACTIVE · planned 1 December 2026 at `7328bef`**

The shared engine owns reusable workflows, admission, managed dependency policy and receipt verification. Product adapters own tests, smoke execution, and package layouts. This plan records the remaining work from CI-01–CI-04. Engine #137 and #138 already repaired the standalone Git policy imports. Start by preventing the five verified backward vcpkg updates and qualifying a pin that contains both import fixes.

Use the current published main, exact campaign identity and receiving product revisions at execution. Keep the existing I61 and I63 ownership of general qualification and shared tool shims. [Unified CI](../../CI.md) · [Candidate admission](../../Integration_Candidates.md) · [Managed files and command contract](../../ProjectCommands.md) · [I61](TestingAndIntegrationAcceleration_2026-11-09.md) · [I63](SharedProjectTooling_2026-11-18.md)

## CI-01 Prevent automatic vcpkg downgrades

- [ ] Recheck the disposition of the five Dependabot PRs that changed only `vcpkg.json` from `aeb162b7` back to its ancestor `9eec002d`. Keep legitimate, reviewed forward moves and explicit independent registry/tool identities supported. Do not blanket-update tool pins to match an unintended baseline change.
- [ ] Fix the managed `dependabot.yml` template for governed registry updates. Choose an effective configuration and a compiler-free comparison of the baseline movement against the accepted lock and product policy. Let an authorized restore update intentionally change the allowed inputs and provenance. Roll the template through the normal managed-file path.
- Verify that the exact backward transition is refused, an approved forward update passes, an unchanged lock passes, and a project with an explicitly independent registry is handled correctly. Check generated project files against the engine pin. [Template](../../../Templates/ManagedProjectFiles/dependabot.yml) · [DxUi](https://github.com/RedSalamanders/DxUi/pull/365) · [RedTilde](https://github.com/RedSalamanders/RedTilde/pull/246) · [RedPrism](https://github.com/RedSalamanders/RedPrism/pull/134) · [RedXe](https://github.com/RedSalamanders/RedXe/pull/209) · [RedMonitor](https://github.com/RedSalamanders/RedMonitor/pull/195)

## CI-02 Qualify the repaired standalone import paths and roll the exact pin

- [ ] Recheck the original candidate #463 failure before the native build steps. Use engine sources including #137 and #138. Prove candidate launch, queue recheck, reporting and results independently in fresh PowerShell processes. Preserve refusal when the exact retained source, readiness, queue ref, or attempt changes.
- [ ] Publish a reviewed engine pin and reconcile `.ci/project.json` and thin callers together in the six native products and RedHome. Verify each receiving Static route and correct near-term owner replays before using native receipts. Keep already admitted source, engine and run identity intact.
- GitHub's omitted check-run filter already means `latest`. The two query spellings carry the same default and do not require a separate defect fix. [Original candidate run](https://github.com/RedSalamanders/RedSalamander/actions/runs/46595253018) · [Engine #137](https://github.com/RedSalamanders/.github/pull/137) · [Engine #138](https://github.com/RedSalamanders/.github/pull/138) · [Checks API](https://docs.github.com/en/rest/checks/runs?apiVersion=2022-11-28#list-check-runs-for-a-git-reference)

## CI-03 Bind smoke success to executed package checks

- [ ] Define a produced smoke result that distinguishes passed, failed and skipped execution and binds the candidate, platform and exact archive digest. At the engine receipt and publication boundary, accept success only for the corresponding executed result. Plan a compatibility transition for existing adapters and retained receipts under the owning evidence policy.
- [ ] Coordinate receiver updates with RedPrism, RedXe and RedMonitor. Each performs and records its own clean-extraction scenarios. Keep optional cross-build and off-architecture verification distinct from execution. RedMonitor's actual hosted Regression receipt retains its scope. The product owns the additional LiveEtw and ContainedInstallation gates.
- Test executed success, failure, missing or skipped execution, stale archive bytes, wrong platform and unrelated source. Verify neither the test gate nor publication can be satisfied by a bare flag when executed smoke is required. Keep past evidence unchanged and decline reuse outside its scope. [Qualification and artifacts](../../CI.md#qualification-and-artifacts)

## CI-04 Reconcile member-naming coverage with the build policy

- [ ] Confirm scope with the six native maintainers and RedHome H-27. Validate required config keys, included first-party headers and intentional exclusions through the supported static route. Use an admitted native lint lane when semantic Clang-Tidy execution needs a build context. Retain the compiler-free PR policy.
- Verify nested RedTilde headers, a deliberate product naming violation, imported headers excluded by the correct scope, and an intentionally skipped semantic lane that reports its actual verdict. Keep the engine's ownership confined to the shared contract and routing, with each product's actual naming behavior under its own specs. [Project commands](../../ProjectCommands.md) · [CI policy](../../CI.md)

## Verification and closeout

- [ ] Run the engine suite in an existing owned marked test root and retain original and repaired fresh-runspace results. Prove the managed file, admission and receipt behaviors without starting a native product build in PR CI. Use the governed hosted or manual routes for any required native validation.
- [ ] Record the implementation commits and receiving pin evidence. Distinguish the shared implementation from each product's release gates. Reconcile durable behavior with the engine contracts, schema and adapter guidance, then move this plan and its index entry under the repository lifecycle rule.
