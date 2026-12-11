# Security Remediation Tracker — SwiftBot, SwiftMiner & Ruru

**Remediation Date:** 2026-12-11  
**Authoritative Backlog:** Independent Security Audit (`AUD-01` through `AUD-22`)  
**Deployment Model Retained:** Native macOS applications running under the existing macOS administrator account on the Mac Studio with automatic login, OrbStack, shared Cloudflare Tunnel via SwiftBot, and existing SwiftBot ↔ SwiftMiner integration.

---

## Executive Summary of Remediated State

| Finding ID | Original Severity | Validation Result | Remediation Status |
|---|---|---|---|
| **AUD-01** | Critical | Confirmed | **Accepted residual risk** *(Partially mitigated at app layer; host-level isolation deferred by operator architectural decision)* |
| **AUD-02** | Critical | Confirmed | **Resolved** |
| **AUD-03** | High | Confirmed | **Partially mitigated** *(Ruru token removed; SwiftBot Keychain `*ThisDeviceOnly`; operator Cloudflare token scope/revocation required)* |
| **AUD-04** | High | Confirmed | **Resolved** |
| **AUD-05** | High | Confirmed | **Resolved** *(Requires coordinated update of both SwiftBot and SwiftMiner so signed companion requests are active on both sides)* |
| **AUD-06** | High | Confirmed | **Resolved** |
| **AUD-07** | High | Confirmed | **Resolved** |
| **AUD-08** | High | Confirmed | **Resolved** |
| **AUD-09** | High | Confirmed | **Resolved** |
| **AUD-10** | Medium | Confirmed | **Partially mitigated** *(Handback Ed25519 enforced when enrollment active + leader-changed hardened; `config/mutate` & `handover-test` retain mesh HMAC for worker compatibility)* |
| **AUD-11** | Medium | Confirmed | **Resolved** |
| **AUD-12** | Medium | Confirmed | **Resolved** |
| **AUD-13** | Medium | Confirmed | **Resolved** |
| **AUD-14** | Medium | Confirmed | **Resolved** |
| **AUD-15** | Medium | Confirmed | **Pending** *(Deferred to avoid colliding with active uncommitted Safari extension work in `SwiftMinerSafariExtension/Resources/content.js`)* |
| **AUD-16** | Medium | Confirmed | **Requires operator action** *(Per-node tokens already enforced when paired; disabling legacy shared token requires coordinated cluster rollout)* |
| **AUD-17** | Medium | Confirmed | **Partially mitigated** *(Unburned pairing code when queue full fixed; global 32-conn partitioning deferred to avoid transport regressions)* |
| **AUD-18** | Medium | Confirmed | **Partially mitigated** *(Homebrew `cloudflared` fallback removed in SwiftBot; Ruru CI `permissions: contents: read` added; ShipHook per-app Ed25519 key rotation & SHA-pinning require operator release-pipeline approval)* |
| **AUD-19** | Medium | Confirmed | **Resolved** |
| **AUD-20** | Medium | Confirmed | **Resolved** |
| **AUD-21** | Medium (Latent) | Confirmed | **Resolved** *(Shelved `RuruWebUI` & `Monitoring` hardened before any future re-enablement)* |
| **AUD-22a** | Low | Confirmed | **Pending** *(HKDF subkey derivation across SwiftBot ↔ SwiftMiner requires coordinated protocol version bump)* |
| **AUD-22b** | Low | Confirmed | **Resolved** |
| **AUD-22c** | Low | Confirmed | **Resolved** |
| **AUD-22d** | Low | Confirmed | **Resolved** |
| **AUD-22e** | Low | Confirmed | **Resolved** |
| **AUD-22f** | Low | Confirmed | **Resolved** |
| **AUD-22g** | Low | Confirmed | **Resolved** |
| **AUD-22h** | Low | Confirmed | **Partially mitigated** *(Tool execution already disabled `toolDefinitions: []`; delimiter framing remains optional follow-up)* |
| **AUD-22i** | Low | Confirmed | **Resolved** |
| **AUD-22j** | Low | Confirmed | **Resolved** |
| **AUD-22k** | Low | Confirmed | **Resolved** |
| **AUD-22l** | Low | Confirmed | **Resolved** |

---

## Detailed Finding-by-Finding Tracking

### AUD-01 — Unsandboxed Public-Facing Apps Under Auto-Logged-In macOS Admin Account
- **Original Severity:** Critical
- **Validation Result:** Confirmed (`SwiftBot/project.yml`, `SwiftMiner/Sources/SwiftMiner/SwiftMinerRelease.entitlements`, `ruru/project.yml` all run unsandboxed).
- **Remediation Status:** **Accepted residual risk** (partially mitigated at the application layer; intentionally NOT marked `Resolved`).
- **Files Changed:** Application-layer blast-radius reductions across `SwiftBot`, `SwiftMiner`, and `ruru` (see `AUD-02` through `AUD-22`).
- **Technical Explanation:** Per architectural decision, SwiftBot and SwiftMiner remain native unsandboxed macOS apps under the existing administrator account. Application-level controls were hardened (`AUD-02` blocks exposing arbitrary localhost ports, `AUD-04` blocks SSRF into localhost/LAN services, `AUD-07` restores Hardened Runtime library validation on Ruru Release builds, `AUD-13` binds SwiftMiner to loopback by default, `AUD-14`/`AUD-20` restrict DB/private-key file permissions to `0600`, `AUD-18` removes unverified Homebrew `cloudflared` execution).
- **Remaining Risks:** Any future RCE or compromised software update executing under this macOS administrator account can still reach `127.0.0.1` services (local Akahu banking app, SABnzbd, `*arr`), OrbStack's Docker socket (`~/.orbstack/run/docker.sock`), and non-TCC-protected user files.
- **Required Operator Actions:** Confirm SwiftBot/SwiftMiner do not have macOS Full Disk Access; ensure the local Akahu banking app binds strictly to `127.0.0.1` and requires authentication if supported; consider Cloudflare Access in front of SwiftBot's admin hostname.

---

### AUD-02 — Companion Tunnel Registration Exposes Arbitrary `localhost` Ports & Poisons SSO Allowlist
- **Original Severity:** Critical
- **Validation Result:** Confirmed (`AdminWebServer.swift:2966-2974`, `AppModel+AdminWeb.swift:3044-3129`).
- **Remediation Status:** **Resolved**
- **Files Changed:**
  - `SwiftBot/Sources/SwiftBot/AdminWebServer.swift`
  - `SwiftBot/Sources/SwiftBot/AppModel+AdminWeb.swift`
  - `SwiftBot/Tests/SwiftBotTests/SecurityAuditRegressionTests.swift`
- **Technical Explanation:**
  1. `POST /v1/tunnel/hostnames` now rejects any non-loopback or public-tunnel request (`!isLoopbackPeer || isPublicTunnelRequest`) with `403 Forbidden` and logs a `Tunnel registration rejected` audit event.
  2. `validateCompanionTunnelRegistration` enforces: (a) bare non-IP hostname strictly within SwiftBot's configured Cloudflare domain (`selectedZoneName` or parent of `effectiveAdminWebHostname()`), (b) explicit unprivileged port (`1024...65535`), (c) blocks SwiftBot's own port, `clusterListenPort`, and Ruru's `38990`, (d) requires the destination port to match either the paired SwiftMiner loopback `baseURL` port or an already operator-approved tunnel entry, and (e) caps companion rules at `4`.
  3. `registerCompanionTunnelHostname` builds `candidateEntries` in memory and only persists `settings.adminWebUI.additionalTunnelHostnames` (and thus the Companion SSO `return_to` allowlist) **after** both `tunnelClient.configureTunnel` and `dnsProvider.findZone`/`configureTunnelDNSRoute` succeed.
- **Regression Tests Added:** `testCompanionTunnelValidationRejectsArbitraryPortsAndExternalDomains`, `testTunnelHostnamesEndpointRejectsPublicTunnelIngress`.
- **Test Results:** Passed.
- **Compatibility Considerations:** Preserves automatic SwiftMiner tunnel registration on launch because SwiftMiner connects over `127.0.0.1` and registers its paired `baseURL` port on SwiftBot's domain.

---

### AUD-03 — Permanently Persisted Account-Wide Cloudflare API Tokens
- **Original Severity:** High
- **Validation Result:** Confirmed (`ruru/Sources/Ruru/WitnessAppModel.swift:916`, `SwiftBot/Sources/SwiftBot/Models/KeychainHelper.swift:53`).
- **Remediation Status:** **Partially mitigated**
- **Files Changed:**
  - `ruru/Sources/Ruru/WitnessAppModel.swift`
  - `SwiftBot/Sources/SwiftBot/Models/KeychainHelper.swift`
- **Technical Explanation:**
  1. Ruru's `saveProvisionedTunnel` no longer persists `cloudflare-api-token` in Keychain and explicitly deletes any previously saved copy (`try? WitnessKeychain.delete("cloudflare-api-token")`), retaining only the single-tunnel `cloudflare-connector-token`.
  2. SwiftBot's `KeychainHelper` switched from `kSecAttrAccessibleWhenUnlocked` to `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`, preventing iCloud Keychain synchronization of host-local secrets (`admin-web-cloudflare-token`, `publicAccessTunnelToken`, `clusterSharedSecret`, etc.).
- **Compatibility Considerations:** SwiftBot continues to keep `admin-web-cloudflare-token` locally in Keychain when configured so existing tunnel ingress updates and DNS-01 ACME renewals do not break silently.
- **Required Operator Actions:** In Cloudflare Dashboard, restrict the API token's Zone Resources strictly to `roon.nz` (never "All Zones"), and revoke/clear the API token in SwiftBot once initial tunnel hostnames are stable if dynamic updates are not needed.

---

### AUD-04 — SSRF in SwiftBot WikiBridge & Automation Webhooks (Compounded by Global ATS Bypass)
- **Original Severity:** High
- **Validation Result:** Confirmed (`Validation.swift:28-42`, `WikiLookupService.swift:713-724`, `AdminWebServer.swift:1490`, `DiscordInteractionRESTClient.swift:163-174`, `Info.plist:5-9`).
- **Remediation Status:** **Resolved**
- **Files Changed:**
  - `SwiftBot/Sources/SwiftBot/Security/OutboundURLValidator.swift` *(new)*
  - `SwiftBot/Sources/SwiftBot/Models/Validation.swift`
  - `SwiftBot/Sources/SwiftBot/Services/DiscordInteractionRESTClient.swift`
  - `SwiftBot/Sources/SwiftBot/Services/WikiLookupService.swift`
  - `SwiftBot/Sources/SwiftBot/AdminWebServer.swift`
  - `SwiftBot/Sources/SwiftBot/Info.plist`
  - `SwiftBot/Tests/SwiftBotTests/SecurityAuditRegressionTests.swift`
- **Technical Explanation:**
  1. Added reusable `OutboundURLValidator` enforcing `https://`, blocking embedded credentials, non-443 ports, `.local`/`.internal`/`.localhost`, alternate IPv4 notations (`inet_aton`), IPv4/IPv6 loopback, RFC 1918, CGNAT, link-local, ULA, IPv4-mapped IPv6 (`::ffff:0:0/96`), NAT64, 6to4, Teredo, and performing `getaddrinfo` DNS validation at execution time.
  2. Added `NoRedirectURLSessionDelegate` blocking HTTP 3xx redirects for both `DiscordInteractionRESTClient.sendWebhook` and `WikiLookupService.fetchData`.
  3. Implemented `AdminWebWikiSourcePatch.validate()`, validated `/api/wikibridge/source/{detect,preview,upsert}` with audit logging on rejected URLs, and enforced `validatedRelativeURL` so `apiPath` cannot override scheme/host.
  4. Replaced `NSAllowsArbitraryLoads = true` in `SwiftBot/Sources/SwiftBot/Info.plist` with `NSAllowsLocalNetworking = true`.
- **Regression Tests Added:** `testOutboundURLValidatorBlocksInternalAndAlternateLoopbackTargets`, `testValidatedRelativeURLRejectsHostOverride`, `testWikiSourcePatchValidationBlocksSSRF`.
- **Test Results:** Passed.

---

### AUD-05 — Unconfirmed `swiftbot://swiftminer-pair` Deep Link, Plaintext Clipboard Fallback & Unauthenticated Localhost Companion Endpoints
- **Original Severity:** High
- **Validation Result:** Confirmed (`SwiftBotApp.swift:274-287`, `IntegrationsSettingsPanes.swift:1056-1060`, `SwiftBotConnectionService.swift`, `AdminWebServer.swift:5630-5640`).
- **Remediation Status:** **Resolved**
- **Files Changed:**
  - `SwiftBot/Sources/SwiftBot/SwiftBotApp.swift`
  - `SwiftBot/Sources/SwiftBot/AdminWebServer.swift`
  - `SwiftBot/Tests/SwiftBotTests/AdminWebServerAuthTests.swift`
  - `SwiftMiner/Sources/SwiftMiner/IntegrationsSettingsPanes.swift`
  - `SwiftMiner/Sources/SwiftMinerService/EventOutboxService.swift`
  - `SwiftMiner/Sources/SwiftMinerService/SwiftBotConnectionService.swift`
- **Technical Explanation:**
  1. `handleSwiftMinerPairingDeepLink` now decodes the bundle and presents an explicit native `NSAlert` confirmation dialog showing the target endpoint and warning if it will overwrite an existing pairing; both approved and declined attempts are logged.
  2. SwiftMiner's clipboard fallback now attaches `org.nspasteboard.ConcealedType` and `org.nspasteboard.TransientType` and auto-clears the pasteboard after 60 seconds.
  3. SwiftMiner now signs `GET /v1/tunnel/info`, `GET /v1/users`, and `POST /v1/users/:id/dm/test` with `X-SwiftMiner-Timestamp` + `X-SwiftMiner-Signature` (`HMAC-SHA256`), and SwiftBot's `companionRequestAllowed` now fails closed and requires a valid HMAC signature even on loopback (with audit logging on rejections).
- **Regression Tests Added/Updated:** Updated `AdminWebServerAuthTests.testCompanionRoutesAcceptSignedTunnelRequestsAndDirectSwiftMiner` to assert unsigned loopback calls return `403` while signed loopback and tunnel calls return `200`.
- **Test Results:** Passed.
- **Compatibility Considerations:** **Deploy updated SwiftMiner and SwiftBot together** so SwiftMiner sends HMAC signatures on `/v1/users` and `/v1/users/:id/dm/test` when SwiftBot enforces them.

---

### AUD-06 — Permanent Cluster DoS in Ruru via Client-Supplied Fencing Term Exhaustion
- **Original Severity:** High
- **Validation Result:** Confirmed (`ruru/Sources/WitnessKit/LeaseStore.swift:74, 96-100`).
- **Remediation Status:** **Resolved**
- **Files Changed:**
  - `ruru/Sources/WitnessKit/LeaseStore.swift`
  - `ruru/Tests/WitnessKitTests/SecurityAuditRegressionTests.swift`
- **Technical Explanation:** `LeaseStore.apply(.acquire, ...)` now rejects any client `request.term > previousTerm + 100` with `400 invalid_request`, preventing a single compromised node from jumping near `(1 << 62)` and permanently exhausting the cluster's fencing term space.
- **Regression Tests Added:** `testLeaseAcquireRejectsExcessiveClientTermJump`.
- **Test Results:** Passed.

---

### AUD-07 — Ruru Release Builds Ship with `com.apple.security.cs.disable-library-validation = true`
- **Original Severity:** High
- **Validation Result:** Confirmed (`ruru/project.yml:97-99`, `Development.entitlements:8-9`, `Distribution.entitlements` unreferenced).
- **Remediation Status:** **Resolved**
- **Files Changed:**
  - `ruru/project.yml`
  - `ruru/Ruru.xcodeproj/project.pbxproj` *(regenerated via `xcodegen`)*
- **Technical Explanation:** Added `configs.Release.CODE_SIGN_ENTITLEMENTS: Configuration/Distribution.entitlements` in `ruru/project.yml` so Release builds no longer disable Hardened Runtime library validation.
- **Test Results:** Project regenerated and Ruru Debug/test target built cleanly.

---

### AUD-08 — SwiftBot Local-Only Password Login Bypassable via `Host` Header Spoofing on Direct-TLS
- **Original Severity:** High
- **Validation Result:** Confirmed (`AdminWebServer.swift:4974-4983, 5664-5669`).
- **Remediation Status:** **Resolved**
- **Files Changed:**
  - `SwiftBot/Sources/SwiftBot/AdminWebServer.swift`
  - `SwiftBot/Tests/SwiftBotTests/SecurityAuditRegressionTests.swift`
- **Technical Explanation:** Added `AdminWebServer.isLocalNetworkOrLoopbackPeer(_ peerIP:)` checking loopback, RFC 1918, IPv6 ULA, and link-local peer IPs, and enforced it inside `handleLocalLogin` alongside `!isPublicTunnelRequest(request)`.
- **Regression Tests Added:** `testLocalLoginRejectsRemotePeerWithSpoofedLocalHostHeader`.
- **Test Results:** Passed.

---

### AUD-09 — SwiftMesh Unauthenticated Query Parameters & Plaintext Sync Responses
- **Original Severity:** High
- **Validation Result:** Confirmed (`ClusterCoordinator.swift:2016-2025, 2405, 4261-4275`).
- **Remediation Status:** **Resolved**
- **Files Changed:**
  - `SwiftBot/Sources/SwiftBot/ClusterCoordinator.swift`
- **Technical Explanation:**
  1. Added `rawTarget` to `HTTPRequest` and updated `applyMeshAuth` / `processHTTPRequest` so HMAC-SHA256 authenticates the full request target (`path?query`), protecting `/v1/media/*` query parameters from tampering.
  2. Sealed responses with `sealedResponse(...)` (AES-256-GCM) on `/v1/mesh/sync/conversations/resync`, `/v1/mesh/sync/wiki-cache`, and `/v1/mesh/sync/sweep-policies`, and updated the Standby client methods to open them with `openSealedResponse(...)`.
  3. Enforced fail-closed auth on `/v1/media/*` even in `standalone` mode if `sharedSecret` is empty.
- **Test Results:** All 15 `ClusterSecurityTests` passed.
- **Compatibility Considerations:** Standby and Primary nodes in a SwiftMesh cluster must both run this build so both sides seal/unseal conversation resync, wiki cache, and sweep policy responses.

---

### AUD-10 — SwiftMesh Shared-Secret-Only Privilege Escalation on Control-Plane Routes
- **Original Severity:** Medium
- **Validation Result:** Confirmed (`ClusterCoordinator.swift:652-684, 4063-4095`).
- **Remediation Status:** **Partially mitigated**
- **Files Changed:**
  - `SwiftBot/Sources/SwiftBot/ClusterCoordinator.swift`
- **Technical Explanation:**
  1. `handleHandback` now requires verified Ed25519 node identity (`authenticatedCredentialNodeID`) for all non-abort handbacks (manual and automatic) whenever `credentialPublicKeyProvider != nil`.
  2. `handleMeshLeaderChanged` now rejects redirection while `mode == .leader`, validates `leaderAddress` via `normalizedBaseURL`, and rejects term jumps `> 1_000` (blocking `Int.max` term poisoning).
- **Remaining Risks:** `POST /v1/mesh/config/mutate` and `/v1/mesh/handover-test/*` still authenticate via `clusterSharedSecret` HMAC to preserve compatibility with worker nodes that do not hold failover Ed25519 grants.

---

### AUD-11 — Unauthenticated Arbitrary App-Bundle Resource Read via `/assets/games/*`
- **Original Severity:** Medium
- **Validation Result:** Confirmed (`AdminWebServer.swift:2832-2838, 4793-4822`).
- **Remediation Status:** **Resolved**
- **Files Changed:**
  - `SwiftBot/Sources/SwiftBot/AdminWebServer.swift`
  - `SwiftBot/Tests/SwiftBotTests/SecurityAuditRegressionTests.swift`
- **Technical Explanation:** Restricted `/assets/games/*` to `^[a-z0-9-]+\.png$` (no `/`, no `..`) and removed the unrestricted `Bundle.main.url(forResource:withExtension:)` fallback in `serveAsset` when `subdirectories` is non-empty.
- **Regression Tests Added:** `testAssetsGamesBlocksNonPNGAndArbitraryBundleFiles`.
- **Test Results:** Passed.

---

### AUD-12 — SwiftBot NIO TLS Server Lacks Connection Cap, Total Request Deadline & Strict Framing
- **Original Severity:** Medium
- **Validation Result:** Confirmed (`AdminWebServer.swift:2391-2422, 6678-6867`).
- **Remediation Status:** **Resolved**
- **Files Changed:**
  - `SwiftBot/Sources/SwiftBot/AdminWebServer.swift`
- **Technical Explanation:** Added a thread-safe `activeConnectionCounter` enforcing `maxConcurrentConnections` (128) on NIO TLS channels, enforced a non-resetting `requestReadTimeout` deadline in `channelRead`, and replaced `parseContentLength` with `parseValidatedContentLength` rejecting `Transfer-Encoding` and duplicate/malformed `Content-Length` headers with `400 Bad Request`.
- **Test Results:** Built cleanly and all 76 SwiftBot auth/security/cluster tests passed.

---

### AUD-13 — SwiftMiner HTTP Server Binds to All Interfaces (`0.0.0.0` / `::`) Over Plaintext HTTP
- **Original Severity:** Medium
- **Validation Result:** Confirmed (`SwiftMiner/Sources/SwiftMinerService/HTTPAPIServer.swift:395-404`).
- **Remediation Status:** **Resolved**
- **Files Changed:**
  - `SwiftMiner/Sources/SwiftMinerService/HTTPAPIServer.swift`
- **Technical Explanation:** Added `allowLANAccess: Bool = false` to `HTTPAPIServer.init`; when `false` (default), sets `parameters.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: nwPort)`, restricting SwiftMiner's plaintext HTTP server to `127.0.0.1` while preserving Cloudflare Tunnel and SwiftBot localhost connectivity.
- **Test Results:** SwiftMiner built cleanly and passed all security regression tests.

---

### AUD-14 — SwiftMiner SQLite Database (`swiftminer.db`) Created With `0644` Permissions Storing Unhashed Session Tokens
- **Original Severity:** Medium
- **Validation Result:** Confirmed (`SQLiteManager.swift:14-21`, `WebDashboardRoutes.swift:885-896`).
- **Remediation Status:** **Resolved**
- **Files Changed:**
  - `SwiftMiner/Sources/SwiftMinerCore/Persistence/SQLiteManager.swift`
  - `SwiftMiner/Sources/SwiftMinerService/WebDashboardRoutes.swift`
  - `SwiftMiner/Tests/SecurityAuditRegressionTests.swift`
- **Technical Explanation:** `SQLiteManager.open()` now sets `0o700` on the database directory and `0o600` on `swiftminer.db`, `-wal`, and `-shm`. `WebDashboardRoutes` now hashes session IDs with `SHA-256` (`sha256:<hex>`) before writing/querying/deleting `web_sessions`.
- **Regression Tests Added:** `testSQLiteManagerCreatesDatabaseWithOwnerOnlyPermissions`.
- **Test Results:** Passed.
- **Compatibility Considerations:** Existing logged-in SwiftMiner web dashboard users will be prompted to sign in once after upgrading because legacy unhashed session rows will no longer match hashed lookups.

---

### AUD-15 — Unauthenticated URL-Fragment Trigger (`#swiftminer-update=`) in Safari Web Extension
- **Original Severity:** Medium
- **Validation Result:** Confirmed (`SwiftMinerSafariExtension/Resources/content.js:103-134`, `SafariWebExtensionHandler.swift:33-134`).
- **Remediation Status:** **Pending**
- **Technical Explanation:** Deliberately deferred in this batch because `Sources/SwiftMinerSafariExtension/Resources/content.js` and `scripts/tests/test_safari_query_hash_extension.py` have active uncommitted operator changes that must not be overwritten.
- **Recommended Next Step:** Once current Safari extension changes are committed, add a one-time session nonce stored in the App Group `UserDefaults` and verified by `SafariWebExtensionHandler`.

---

### AUD-16 — Ruru Shared Service Token Permits Cross-Node Impersonation & Lease Eviction
- **Original Severity:** Medium
- **Validation Result:** Confirmed (`ruru/Sources/WitnessKit/WitnessHTTP.swift:146-149`).
- **Remediation Status:** **Requires operator action** (deferred for coordinated cluster rollout).
- **Technical Explanation:** Per-node tokens already enforce `claimed == nodeID`. Disabling the fallback shared service token requires operator UI/policy confirmation once all SwiftBot nodes are paired with per-node tokens.

---

### AUD-17 — Ruru Unauthenticated Global DoS on Pairing & 32-Connection Cap
- **Original Severity:** Medium
- **Validation Result:** Confirmed (`Pairing.swift:125-130`, `WitnessHTTPServer.swift:164-170`).
- **Remediation Status:** **Partially mitigated**
- **Files Changed:**
  - `ruru/Sources/WitnessKit/Pairing.swift`
  - `ruru/Tests/WitnessKitTests/SecurityAuditRegressionTests.swift`
- **Technical Explanation:** Moved `requests.count < Self.maxRequests` before `codes.removeValue(forKey:)` so a full pending queue no longer burns a valid one-time pairing code.
- **Regression Tests Added:** `testPairingDeskDoesNotBurnCodeWhenQueueIsFull`.
- **Test Results:** Passed.

---

### AUD-18 — Supply-Chain Hardening Gaps
- **Original Severity:** Medium
- **Validation Result:** Confirmed.
- **Remediation Status:** **Partially mitigated**
- **Files Changed:**
  - `SwiftBot/Sources/SwiftBot/Security/TunnelManager.swift` (removed unverified `/usr/local/bin/cloudflared` and `/opt/homebrew/bin/cloudflared` fallback)
  - `ruru/.github/workflows/ci.yml` (added `permissions: contents: read`)
- **Required Operator Actions:** Rotate ShipHook to separate per-app Sparkle Ed25519 keys when ready for a coordinated update migration; re-sign Ruru's bundled `cloudflared` with Developer ID + Hardened Runtime in ShipHook; pin GitHub Actions to commit SHAs; bump SwiftBot Sparkle from `2.9.2` to `2.9.5`.

---

### AUD-19 — Unbounded Backtracking Regex (ReDoS) in SwiftBot Automation Engine
- **Original Severity:** Medium
- **Validation Result:** Confirmed (`AutomationService.swift:246-251`).
- **Remediation Status:** **Resolved**
- **Files Changed:**
  - `SwiftBot/Sources/SwiftBot/Services/AutomationService.swift`
  - `SwiftBot/Tests/SwiftBotTests/SecurityAuditRegressionTests.swift`
- **Technical Explanation:** Added `isSafeRegexPattern` (max 256 bytes, rejects backreferences, lookarounds, and nested quantifiers/quantified alternations) and a bounded 128-entry compiled regex cache (`compiledRegex(for:)`).
- **Regression Tests Added:** `testAutomationRegexGuardRejectsNestedQuantifiers`.
- **Test Results:** Passed.

---

### AUD-20 — TLS & ACME Private Keys Written Without `0o600` Permissions in SwiftBot
- **Original Severity:** Medium
- **Validation Result:** Confirmed (`ACMEClient.swift:705-720`, `CertificateManager.swift:651-660, 785-793, 830-836`).
- **Remediation Status:** **Resolved**
- **Files Changed:**
  - `SwiftBot/Sources/SwiftBot/Security/ACMEClient.swift`
  - `SwiftBot/Sources/SwiftBot/Security/CertificateManager.swift`
- **Technical Explanation:** Set `.posixPermissions: 0o700` on ACME/certificate directories and `0o600` on all private key PEM files on creation/load.

---

### AUD-21 — Latent Vulnerabilities in Shelved `RuruWebUI` & IPv6 SSRF Prefix Gaps
- **Original Severity:** Medium (Latent)
- **Validation Result:** Confirmed (`RuruWebUI.swift:350-420`, `Monitoring.swift:168-171`).
- **Remediation Status:** **Resolved**
- **Files Changed:**
  - `ruru/Sources/Ruru/RuruWebUI.swift` (throttled `beginAuthentication` per client; bounded `sessions` map to 64)
  - `ruru/Sources/WitnessKit/Monitoring.swift` (replaced string prefix matching with byte-level `IPv6Address.rawValue` inspection blocking `0000::/8`, `fe80::/10`, `ff00::/8`)
  - `ruru/Tests/WitnessKitTests/SecurityAuditRegressionTests.swift`
- **Regression Tests Added:** `testMonitoringRestrictsExpandedAndNonCanonicalIPv6`.
- **Test Results:** Passed.

---

### AUD-22 — Low-Severity & Defense-in-Depth Findings (`22a`–`22l`)
- **AUD-22a (`Pending`):** `swiftBotHmacSecret` HKDF domain separation deferred to avoid a breaking protocol change without coordinated rollout.
- **AUD-22b (`Resolved`):** `SwiftBot/Sources/SwiftBot/Models/KeychainHelper.swift` now uses in-place `SecItemUpdate` instead of delete-then-add; `Persistence.swift` immediately scrubs `settings.json` whenever *any* legacy secret migrates to Keychain.
- **AUD-22c (`Resolved`):** `SwiftBot/Sources/SwiftBot/AdminWebServer.swift` now enforces a bounded per-IP rate-limit bucket alongside per-`(IP, username)` in `handleLocalLogin` (`testLocalLoginPerIPBucketBlocksUsernameRotation` passed).
- **AUD-22d (`Resolved`):** `POST /auth/logout` (SwiftBot) and `POST /logout` (SwiftMiner) now require valid CSRF tokens when a session is active; SwiftBot's `Resources/admin/index.html` sends `X-Admin-CSRF` (`testLogoutRequiresCSRFWhenSessionActive` passed).
- **AUD-22e (`Resolved`):** `gamePillHTML` in `SwiftBot/Sources/SwiftBot/Resources/admin/index.html` now escapes `gameName` and initials with `escapeHTML`.
- **AUD-22f (`Resolved`):** `testConfigurePasskeys`, `testExpirePasskeyChallenges`, `testSetPasskeyAllowList`, and `testConfigureSignIn` in `AdminWebServer.swift` are now wrapped in `#if DEBUG`.
- **AUD-22g (`Resolved`):** `MeshWitnessClient.swift` now attaches `NoRedirectURLSessionDelegate.shared`.
- **AUD-22h (`Partially mitigated`):** `DiscordAIService` already disables LLM tool execution (`toolDefinitions: []`).
- **AUD-22i (`Resolved`):** `SwiftMiner/Sources/SwiftMinerCore/Services/TwitchAuthService.swift` now sends `client_id` and `token` in an `application/x-www-form-urlencoded` POST body instead of query string during `revokeAccess`.
- **AUD-22j (`Resolved`):** `SwiftMiner/Sources/SwiftMiner/LogRedactor.swift` now redacts `OAuth `, `Bot `, `client_secret=`, `access_token=`, `refresh_token=`, and `__Host-sm_session=` / `sm_session=` (`testLogRedactorScrubsTwitchOAuthBotKeysAndSessionCookies` passed).
- **AUD-22k (`Resolved`):** `HTTPAPIServer.swift` uses `WebSecurity.constantTimeEquals` for `Bot <apiKey>`, `WebDashboardConfig.swift` enforces `minimumPasswordIterations = 100_000` and adds `/favicon.ico` to `publicExactPaths` (`testLocalPasswordVerifierEnforcesMinimumIterationFloor` passed).
- **AUD-22l (`Resolved`):** `ruru/Sources/WitnessKit/WitnessHTTP.swift` now checks `node.previousExpires > now` at authentication time (`testExpiredPreviousNodeTokenRejectedImmediately` passed).

---

## Production Deployment & Credential Migration Checklist

1. **Coordinated Upgrade:** Deploy updated **SwiftBot** and **SwiftMiner** together so SwiftMiner sends HMAC-signed requests on `/v1/users` and `/v1/users/:id/dm/test` as soon as SwiftBot enforces them (`AUD-05`).
2. **Expect One-Time SwiftMiner Web Sign-In:** Existing SwiftMiner dashboard users will sign in once after upgrade due to SHA-256 session ID hashing (`AUD-14`).
3. **Cloudflare Token Scope Check:** In Cloudflare Dashboard, verify the API token used by SwiftBot is restricted strictly to the `roon.nz` zone (not "All Zones"). On any future Ruru setup, `cloudflare-api-token` is automatically purged from Keychain after provisioning (`AUD-03`).
4. **Verify SwiftBot `localAuthEnabled == false`** and `restrictAccessToSpecificUsers == true` in production settings.
5. **Verify Mac Studio Exposure:** Confirm SwiftMiner binds `127.0.0.1:8080` (`lsof -iTCP:8080 -sTCP:LISTEN -nP`), confirm the local Akahu banking app binds strictly to `127.0.0.1`, and confirm SwiftBot/SwiftMiner do not have macOS Full Disk Access.
6. **Optional Defense-in-Depth:** Enable **Cloudflare Access** in front of SwiftBot's admin hostname on `roon.nz`.

## Remaining Residual Risks (Existing Mac Studio Admin Account)

Because SwiftBot and SwiftMiner continue running unsandboxed under your auto-logged-in macOS administrator account (`AUD-01`):
- **RCE or a compromised update/dependency** in either app still runs with your user UID and can reach `127.0.0.1` ports (including the Akahu banking app and `*arr` stack) and OrbStack's Docker socket (`~/.orbstack/run/docker.sock`).
- **Auto-login** keeps the Login Keychain unlocked at boot.
- **Shared ShipHook Ed25519 key (`AUD-18`)** remains a single-key blast radius across all three apps until per-app signing keys are migrated in ShipHook.
