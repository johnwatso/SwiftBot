# SwiftBot CI

[SwiftBot checks](../../.github/workflows/swiftbot.yml) runs on pull requests and pushes to `main` affecting the app, dependencies, tools, test or build inputs. Newer runs cancel older ones for the same ref and suite. Branch pushes outside `main` use the pull request run. A merge tests the resulting commit. These checks do not control ShipHook, publish a release or require production secrets.

## Routine checks

- The Linux job runs `python3 Tools/SwiftMeshWitness/test_server.py`.
- The Apple Silicon job uses [macos-26 with Xcode 26.6 and SDK 26.5](https://github.com/actions/runner-images/blob/main/images/macos/macos-26-arm64-Readme.md#xcode). It regenerates the project with XcodeGen 2.46.0 and resolves the committed package pins. Only SwiftPM repositories are cached, keyed by both lockfiles. Debug uses the scheme's normal local signing behaviour.
- `SwiftBotTests` includes admin bundle checks and third-party notices. XCTest runs serially because integration fixtures use process state and local ports. Separate steps check generated notices, lint and the nested package even after an XCTest failure.
- [WebUI checks](../../.github/workflows/webui.yml) runs separately for admin assets, API and test files, project configuration or preview tooling. It uses fixture responses and compares PR screenshots with the base under the same browser. See [the design guide](../WEBUI_DESIGN.md).
- Download `swiftbot-routine-<attempt>` from the run for logs, the Xcode result bundle and package xUnit output (seven days). Open the extracted `.xcresult` in Xcode. Review `webui-visual-review` for PR screenshot comparisons (14 days). Treat logs as sensitive when sharing.

Reproduce the main checks on a clean Mac with the selected Xcode active, XcodeGen and SwiftLint on PATH.

```sh
xcodegen
xcodebuild -project SwiftBot.xcodeproj -scheme SwiftBot -resolvePackageDependencies -onlyUsePackageVersionsFromResolvedFile
xcodebuild -project SwiftBot.xcodeproj -scheme SwiftBot -configuration Debug -onlyUsePackageVersionsFromResolvedFile build
xcodebuild -project SwiftBot.xcodeproj -scheme SwiftBot -configuration Debug -onlyUsePackageVersionsFromResolvedFile -parallel-testing-enabled NO test
(cd Sources/UpdateEngine && swift test --force-resolved-versions)
python3 Tools/SwiftMeshWitness/test_server.py
python3 scripts/generate_third_party_notices.py --check
swiftlint lint --config .swiftlint-ci.yml
node --test Tools/AdminPreview/webui_unit_tests.mjs
(cd Tools/AdminPreview/regression && npm ci && npx playwright-core install chromium webkit && npm test)
```

SwiftLint 0.63.2 reported 127 warnings at the original revision with all production targets included. SwiftLint fails **at** the configured threshold, so a value of 128 permits 127 warnings. Errors always fail. This aggregate budget can hide a new warning if another disappears. Review the changed files and lower the threshold as debt falls. Check [the pinned downloads](../../scripts/ci-install-tools.sh) and remeasure with the same config before updating either tool. Resolve action tags to full commit IDs and verify the action manifests when refreshing workflow pins.

## Manual checks and cost

Use **Actions → SwiftBot checks → Run workflow** after the workflow lands on the default branch. Choose a trusted ref. Each dispatch selects one suite. No automatic schedule, branch protection, runner registration or billing changes are included.

| Suite | Scope | Estimated hosted macOS minutes per run |
| --- | --- | ---: |
| routine | Debug build, tests, package, notices, lint | 15–35 |
| address or thread | One full instrumented XCTest pass per dispatch | 25–60 each |
| recovery | 20 iterations of leadership, handback and recovery tests with process relaunch | 25–60 |
| integration | Extended synthetic voice endurance plus SwiftMiner and worker fixtures | 15–40 |
| release-check | Read-only `scripts/validate_sparkle.sh`, including public reachability checks | 1–5 |

These are planning estimates, pending hosted measurements. Allow another 5–25 minutes per matching WebUI run. Twenty routine runs with five WebUI runs would use roughly 325–825 macOS runner minutes. One weekly set of four extended suites would add roughly 360–880 minutes per four weeks. The native job timeout is 75 minutes per invocation. Check [hosted runner usage](https://docs.github.com/en/actions/reference/runners/github-hosted-runners) and the account's included allowance and spending controls before considering a schedule. Keep paid overages disabled. Validate fork and main runs before considering required checks.

The release check intentionally fails when the checkout reuses the published build number. It belongs after release version preparation. Review its warnings before publishing. ShipHook remains independent.

Local sanitizer runs use the real SwiftBot scheme and synthetic XCTest peers. Pass `0` minutes for one pass or a positive window to repeat complete passes after building. The script keeps per-checkout build trees for each sanitizer in Xcode’s DerivedData directory locally and in the runner’s temporary directory on CI. This keeps signed bundles out of synced Documents folders. Local logs and result bundles go to `soak-logs/`. It never launches a configured standby for a live drill.

```sh
scripts/soak-test-sanitizers.sh address 0
scripts/soak-test-sanitizers.sh thread 20
```

The ThreadSanitizer workflow checks the pinned libdave-swift coordinator on both executors. It first runs the dependency’s `ExecutorSerializationTests` with the shipping dispatch queue, checking that 200 concurrent callers stay on that queue with no overlap or lost increments. For the instrumented app it follows the dependency’s [TSan configuration](https://github.com/johnwatso/libdave-swift/blob/941970ae084ff8116e75057a6f00a7eb484a2550/.github/workflows/ci.yml#L104-L121). Swift’s custom executor handoff is invisible to the sanitizer, so this build uses `DAVE_DEFAULT_ACTOR_EXECUTOR`. Race detection and halt-on-error remain enabled. AddressSanitizer, ordinary tests and shipping builds keep the production executor.

AddressSanitizer instruments the app and its dependencies. SwiftSoup uses its shipping Swift optimization level because the unoptimized, instrumented HTML tree builder exhausts the cooperative thread stack on short wiki fragments. The speech regression measures live allocation growth under ASan, which quarantines freed audio buffers. It reports both that value and physical footprint growth. Other configurations check the physical footprint. Both use the same 400,000-byte limit per render.

## Optional development Mac runner

Keep public pull requests on GitHub-hosted runners. For approved, reviewed work only, use a disposable macOS 26 Apple Silicon VM on the development Mac with Xcode 26.6, Python 3, Git, command-line tools, accepted Xcode licence and a graphical login for hosted app tests. Keep it isolated from the development user's Keychain, files, tunnel, production network and signing identities. Avoid iCloud-synced build paths.

After explicit approval, follow [GitHub's runner setup](https://docs.github.com/en/actions/how-tos/manage-runners/self-hosted-runners/add-runners) for macOS ARM64 in a private, access-restricted runner context. Use [ephemeral registration](https://docs.github.com/en/actions/reference/runners/self-hosted-runners#ephemeral-runners-for-autoscaling) and a dedicated label such as `swiftbot-trusted`. Target `[self-hosted, macOS, ARM64, swiftbot-trusted]` only in a separate restricted dispatch workflow. Labels alone do not restrict access. If access cannot be restricted to trusted workflows, keep using the hosted configuration. Forward runner diagnostics and discard the VM after each run.
