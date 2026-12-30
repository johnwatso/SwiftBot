import UpdateEngine
import Foundation
import SwiftUI
import AppKit


struct PatchyMonitoringSnapshot: Equatable {
    let monitoringEnabled: Bool
    let targets: [PatchyMonitoringTargetSnapshot]
    let clusterMode: ClusterMode
    let botStatus: BotStatus
}

struct PatchyMonitoringTargetSnapshot: Equatable {
    let id: UUID
    let isEnabled: Bool
    let source: PatchySourceKind
    let steamAppID: String
    let useSteamIcon: Bool
    let githubRepo: String
    let githubBranch: String
    let githubWatchAllCommits: Bool
    let githubBranchMode: PatchyGitHubBranchMode
    let appleProduct: PatchyAppleProduct
    let appleIncludeBetas: Bool
    let swiftMinerGameName: String
    let pollingIntervalMinutes: Int
    let embedColorHex: String
    let summarizeWithAppleIntelligence: Bool
    let serverId: String
    let channelId: String
    let roleIDs: [String]

    init(_ target: PatchySourceTarget) {
        id = target.id
        isEnabled = target.isEnabled
        source = target.source
        steamAppID = target.steamAppID
        useSteamIcon = target.useSteamIcon
        githubRepo = target.githubRepo
        githubBranch = target.githubBranch
        githubWatchAllCommits = target.githubWatchAllCommits
        githubBranchMode = target.githubBranchMode
        appleProduct = target.appleProduct
        appleIncludeBetas = target.appleIncludeBetas
        swiftMinerGameName = target.swiftMinerGameName
        pollingIntervalMinutes = target.pollingIntervalMinutes
        embedColorHex = target.embedColorHex
        summarizeWithAppleIntelligence = target.summarizeWithAppleIntelligence
        serverId = target.serverId
        channelId = target.channelId
        roleIDs = target.roleIDs
    }
}

/// What a Patchy test send did, for the WebUI to show next to the button.
struct PatchyTestOutcome: Sendable {
    let ok: Bool
    let message: String
}

extension AppModel {

    private struct PatchySummaryInput {
        let source: String
        let text: String
        let fallback: String
    }

    /// Patchy diagnostics go to the main SwiftBot log, so they're there when
    /// something goes wrong without a separate debug switch to remember.
    func appendPatchyLog(_ message: String) {
        Task { @MainActor in
            logs.append("[Patchy] \(message)")
        }
    }

    // MARK: - Patchy Update Monitoring

    // The public mutators below route through the SwiftMesh authority model:
    // on a Failover (Standby) node the edit is pushed up to the Primary, which
    // is the sole writer; on a Primary/standalone node it is applied locally.
    // The Primary's inbound mutation handler calls the `…Locally` variants
    // directly (it runs while mode == .leader).

    func addPatchyTarget(_ target: PatchySourceTarget) {
        if forwardsConfigEditsToPrimary {
            forwardConfigMutationToPrimary(.patchyUpsertTarget(target))
            return
        }
        addPatchyTargetLocally(target)
    }

    func updatePatchyTarget(_ target: PatchySourceTarget) {
        if forwardsConfigEditsToPrimary {
            forwardConfigMutationToPrimary(.patchyUpsertTarget(target))
            return
        }
        updatePatchyTargetLocally(target)
    }

    func deletePatchyTarget(_ targetID: UUID) {
        if forwardsConfigEditsToPrimary {
            forwardConfigMutationToPrimary(.patchyDeleteTarget(targetID))
            return
        }
        deletePatchyTargetLocally(targetID)
    }

    func togglePatchyTargetEnabled(_ targetID: UUID) {
        if forwardsConfigEditsToPrimary {
            let current = settings.patchy.sourceTargets.first(where: { $0.id == targetID })?.isEnabled ?? false
            forwardConfigMutationToPrimary(.patchySetTargetEnabled(targetID, !current))
            return
        }
        guard let idx = settings.patchy.sourceTargets.firstIndex(where: { $0.id == targetID }) else { return }
        setPatchyTargetEnabledLocally(targetID, enabled: !settings.patchy.sourceTargets[idx].isEnabled)
    }

    func setPatchyTargetEnabled(_ targetID: UUID, enabled: Bool) {
        if forwardsConfigEditsToPrimary {
            forwardConfigMutationToPrimary(.patchySetTargetEnabled(targetID, enabled))
            return
        }
        setPatchyTargetEnabledLocally(targetID, enabled: enabled)
    }

    // MARK: Local apply (Primary / standalone authority)

    func addPatchyTargetLocally(_ target: PatchySourceTarget) {
        if let idx = settings.patchy.sourceTargets.firstIndex(where: { $0.id == target.id }) {
            // Upsert semantics: a forwarded "add" for an existing id updates.
            settings.patchy.sourceTargets[idx] = target
        } else {
            settings.patchy.sourceTargets.append(target)
        }
        settings.patchy.syncMonitoringEnabledWithTargets()
        saveSettings()
        resolveSteamNameIfNeeded(for: target)
    }

    func updatePatchyTargetLocally(_ target: PatchySourceTarget) {
        guard let idx = settings.patchy.sourceTargets.firstIndex(where: { $0.id == target.id }) else {
            // Upsert: target may not exist yet on the Primary.
            addPatchyTargetLocally(target)
            return
        }
        settings.patchy.sourceTargets[idx] = target
        settings.patchy.syncMonitoringEnabledWithTargets()
        saveSettings()
        resolveSteamNameIfNeeded(for: target)
    }

    func deletePatchyTargetLocally(_ targetID: UUID) {
        settings.patchy.sourceTargets.removeAll { $0.id == targetID }
        settings.patchy.syncMonitoringEnabledWithTargets()
        saveSettings()
    }

    func setPatchyTargetEnabledLocally(_ targetID: UUID, enabled: Bool) {
        guard let idx = settings.patchy.sourceTargets.firstIndex(where: { $0.id == targetID }) else { return }
        settings.patchy.sourceTargets[idx].isEnabled = enabled
        settings.patchy.syncMonitoringEnabledWithTargets()
        saveSettings()
    }

    func runPatchyManualCheck() {
        Task {
            await runPatchyMonitoringCycle(trigger: "Manual")
        }
    }

    func validatePatchyTarget(_ target: PatchySourceTarget, forceRefresh: Bool = false) async -> (isValid: Bool, detail: String) {
        let channelId = target.channelId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !channelId.isEmpty else {
            return (false, "Target channel ID is empty.")
        }

        let now = Date()
        if !forceRefresh, let cached = patchyTargetValidationCache[channelId], now.timeIntervalSince(cached.validatedAt) < 3600 {
            return (cached.isValid, cached.detail)
        }

        do {
            _ = try await service.fetchChannel(channelId: channelId, token: settings.token)
            let result = (true, "Ready")
            patchyTargetValidationCache[channelId] = (result.0, result.1, now)
            return result
        } catch {
            let detail = patchyErrorDiagnostic(from: error)
            let result = (false, detail)
            patchyTargetValidationCache[channelId] = (result.0, result.1, now)
            return result
        }
    }

    /// Fire-and-forget for the native view, which reads the result from the
    /// target's status line.
    func sendPatchyTest(targetID: UUID) {
        Task { await runPatchyTest(targetID: targetID) }
    }

    private func fetchPatchyItem(for target: PatchySourceTarget) async throws -> any UpdateItem {
        if target.source == .github { return try await patchyGitHub.fetchLatest(for: target) }
        return try await PatchyRuntime.makeSource(from: target).fetchLatest()
    }

    /// Posts the latest item for a target and reports what happened, so the
    /// caller can show "sent" or the actual error instead of pointing at a log.
    @discardableResult
    func runPatchyTest(targetID: UUID) async -> PatchyTestOutcome {
        guard let target = settings.patchy.sourceTargets.first(where: { $0.id == targetID }) else {
            return PatchyTestOutcome(ok: false, message: "That source no longer exists.")
        }
        guard !target.channelId.isEmpty else {
            appendPatchyLog("Test send skipped: target channel is empty.")
            return PatchyTestOutcome(ok: false, message: "Choose a channel for this source first.")
        }

        func finish(_ ok: Bool, status: String, message: String, ran: Bool) -> PatchyTestOutcome {
            updatePatchyTargetRuntimeState(id: target.id) { entry in
                entry.lastCheckedAt = Date()
                if ran { entry.lastRunAt = Date() }
                entry.lastStatus = status
            }
            persistSettingsQuietly()
            return PatchyTestOutcome(ok: ok, message: message)
        }

        let validation = await validatePatchyTarget(target, forceRefresh: true)
        guard validation.isValid else {
            appendPatchyLog("Patchy test skipped: \(validation.detail)")
            return finish(false, status: validation.detail, message: validation.detail, ran: false)
        }

        do {
            resolveSteamNameIfNeeded(for: target)
            let delivery: (ok: Bool, detail: String)
            if target.source == .swiftMiner {
                // Preview the game's real latest campaign when SwiftMiner has
                // announced one; otherwise a placeholder campaign.
                let announcement = PatchySwiftMinerCampaignRouter.latestCampaign(
                    for: target,
                    in: settings.patchy.swiftMinerCampaigns ?? []
                ) ?? PatchySwiftMinerCampaignRouter.sampleAnnouncement(gameName: target.swiftMinerGameName)
                delivery = await sendPatchyNotificationDetailed(
                    channelId: target.channelId,
                    message: PatchySwiftMinerCampaignRouter.fallbackMessage(for: announcement),
                    embedJSON: PatchySwiftMinerCampaignRouter.embedJSON(for: announcement, target: target),
                    roleIDs: target.roleIDs
                )
            } else {
                let item = try await fetchPatchyItem(for: target)
                logPatchyItemDiagnostics(item, context: "Test send [\(target.source.rawValue)]")
                let mapped = PatchyRuntime.map(item: item, change: .unchanged(identifier: item.identifier))
                delivery = await sendPatchyNotificationDetailed(
                    channelId: target.channelId,
                    message: PatchyRuntime.fallbackMessage(for: mapped),
                    embedJSON: await patchyEmbedJSON(mapped.embedJSON, for: target, item: item),
                    roleIDs: target.roleIDs,
                    iconAttachment: await patchySteamIconAttachment(for: target)
                )
            }
            appendPatchyLog("Test send [\(target.source.rawValue)] -> \(delivery.detail)")
            return finish(
                delivery.ok,
                status: delivery.detail,
                message: delivery.ok ? "Test post sent." : delivery.detail,
                ran: true
            )
        } catch {
            let diagnostic = patchyErrorDiagnostic(from: error)
            appendPatchyLog("Patchy test failed: \(diagnostic)")
            appendPatchyErrorTraceIfPresent(error, context: "Test send [\(target.source.rawValue)]")
            return finish(false, status: "Patchy test failed: \(diagnostic)", message: diagnostic, ran: false)
        }
    }

    func pullPatchyUpdate(targetID: UUID) {
        Task {
            guard let target = settings.patchy.sourceTargets.first(where: { $0.id == targetID }) else { return }

            do {
                resolveSteamNameIfNeeded(for: target)
                if target.source == .swiftMiner {
                    let latest = PatchySwiftMinerCampaignRouter.latestCampaign(
                        for: target,
                        in: settings.patchy.swiftMinerCampaigns ?? []
                    )
                    let status = latest.map { "Latest campaign: \($0.campaignName)" }
                        ?? "No \(target.swiftMinerGameName) campaigns from SwiftMiner yet."
                    updatePatchyTargetRuntimeState(id: target.id) { entry in
                        entry.lastCheckedAt = Date()
                        entry.lastStatus = status
                    }
                    persistSettingsQuietly()
                    appendPatchyLog("Pull [SwiftMiner] -> \(status)")
                    return
                }
                let item = try await fetchPatchyItem(for: target)
                logPatchyItemDiagnostics(item, context: "Pull [\(target.source.rawValue)]")
                let mapped = PatchyRuntime.map(item: item, change: .unchanged(identifier: item.identifier))

                updatePatchyTargetRuntimeState(id: target.id) { entry in
                    entry.lastCheckedAt = Date()
                    entry.lastStatus = mapped.statusSummary
                }
                persistSettingsQuietly()
                appendPatchyLog("Pull [\(target.source.rawValue)] -> \(mapped.statusSummary)")
            } catch {
                let diagnostic = patchyErrorDiagnostic(from: error)
                updatePatchyTargetRuntimeState(id: target.id) { entry in
                    entry.lastCheckedAt = Date()
                    entry.lastStatus = "Pull failed: \(diagnostic)"
                }
                persistSettingsQuietly()
                appendPatchyLog("Pull [\(target.source.rawValue)] failed: \(diagnostic)")
                appendPatchyErrorTraceIfPresent(error, context: "Pull [\(target.source.rawValue)]")
            }
        }
    }

    func configurePatchyMonitoring() {
        let snapshot = PatchyMonitoringSnapshot(
            monitoringEnabled: settings.patchy.monitoringEnabled,
            targets: settings.patchy.sourceTargets.map(PatchyMonitoringTargetSnapshot.init),
            clusterMode: runtimeClusterMode,
            botStatus: status
        )

        let shouldMonitor = settings.patchy.monitoringEnabled
            && status == .running && shouldProcessPrimaryGatewayActions
        let hasActiveMonitor = patchyMonitorTask.map { !$0.isCancelled } ?? false
        // SwiftMesh can cancel the timer without changing this snapshot. A
        // resumed owner must recreate it even when its settings are identical.
        guard snapshot != lastPatchyMonitoringSnapshot || hasActiveMonitor != shouldMonitor else { return }
        lastPatchyMonitoringSnapshot = snapshot

        patchyMonitorTask?.cancel()
        patchyMonitorTask = nil

        guard shouldMonitor else {
            let reason = !settings.patchy.monitoringEnabled ? "disabled in settings" :
                (status == .running ? "output unavailable" : "Discord \(status.rawValue)")
            appendPatchyLog("Patchy monitoring paused. Reason · \(reason).")
            return
        }

        patchyMonitorTask = Task { [weak self] in
            guard let self else { return }
            // SwiftMiner targets aren't polled; they post when SwiftMiner
            // announces a campaign. This catches a target that missed its
            // game's active campaign (added, enabled or retargeted later).
            await self.backfillSwiftMinerCampaignTargets()
            await self.runPatchyMonitoringCycle(trigger: "Startup")
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 300_000_000_000)
                if Task.isCancelled { break }
                await self.backfillSwiftMinerCampaignTargets()
                await self.runPatchyMonitoringCycle(trigger: "Scheduled")
            }
        }
        appendPatchyLog("Patchy monitoring active.")
    }

    struct PatchySourceGroupKey: Hashable {
        let source: PatchySourceKind
        let steamAppID: String
        let githubRepo: String
        let githubMode: GitHubWatchMode?
    }

    func runPatchyMonitoringCycle(trigger: String) async {
        guard !Task.isCancelled, shouldProcessPrimaryGatewayActions else { return }
        guard status == .running || trigger == "Manual" || trigger == "Startup" else {
            return
        }
        guard !patchyIsCycleRunning else { return }
        guard let patchyChecker else {
            appendPatchyLog("Patchy checker unavailable. Cycle skipped.")
            return
        }
        let enabledTargets = settings.patchy.sourceTargets.filter { $0.isEnabled && !$0.channelId.isEmpty && $0.source != .swiftMiner }
        guard !enabledTargets.isEmpty else {
            appendPatchyLog("Patchy cycle (\(trigger)) skipped: no polling targets.")
            setPatchyLastCycleAt(Date())
            return
        }

        let now = Date()
        let dueTargets = enabledTargets.filter { isPatchyTargetDue($0, now: now, trigger: trigger) }
        guard !dueTargets.isEmpty else {
            setPatchyLastCycleAt(now)
            return
        }

        patchyIsCycleRunning = true
        defer {
            patchyIsCycleRunning = false
            setPatchyLastCycleAt(Date())
        }

        let grouped = Dictionary(grouping: dueTargets) { target in
            PatchySourceGroupKey(
                source: target.source,
                steamAppID: target.source == .github ? "" : target.steamAppID.trimmingCharacters(in: .whitespacesAndNewlines),
                githubRepo: target.githubRepo.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
                githubMode: target.source == .github ? PatchyRuntime.gitHubMode(for: target) : nil
            )
        }

        for (_, targets) in grouped {
            guard let referenceTarget = targets.first else { continue }

            do {
                resolveSteamNameIfNeeded(for: referenceTarget)
                let item = try await fetchPatchyItem(for: referenceTarget)
                logPatchyItemDiagnostics(item, context: "Patchy cycle [\(referenceTarget.source.rawValue)]")
                let mapped: PatchyFetchResult
                if let driverItem = item as? DriverUpdateItem {
                    let newestVersion = driverItem.version.trimmingCharacters(in: .whitespacesAndNewlines)
                    let versionKey = PatchyRuntime.lastPostedDriverVersionKey(for: item.sourceKey)
                    let versionCheck = try await patchyChecker.check(identifier: newestVersion, for: versionKey)
                    // A vendor page that falls back to an older release is
                    // ignored below; show it as unchanged rather than
                    // "changed (26.10.02 -> 26.9.2)".
                    var statusCheck = versionCheck
                    if case .changed(let oldVersion, _) = versionCheck,
                       let comparison = PatchyRuntime.compareDriverVersions(newestVersion, oldVersion),
                       comparison <= 0 {
                        statusCheck = .unchanged(identifier: oldVersion)
                    }
                    mapped = PatchyRuntime.map(item: item, change: statusCheck)
                    for target in targets {
                        updatePatchyTargetRuntimeState(id: target.id) { entry in
                            entry.lastCheckedAt = Date()
                            entry.lastStatus = mapped.statusSummary
                        }
                    }

                    switch versionCheck {
                    case .firstSeen:
                        try await patchyChecker.save(identifier: newestVersion, for: versionKey)
                        appendPatchyLog("Patchy driver baseline initialized [\(referenceTarget.source.rawValue)] version=\(newestVersion)")
                    case .unchanged:
                        break
                    case .changed(let oldVersion, _):
                        guard let comparison = PatchyRuntime.compareDriverVersions(newestVersion, oldVersion) else {
                            try await patchyChecker.save(identifier: newestVersion, for: versionKey)
                            appendPatchyLog("Patchy migrated legacy driver baseline [\(referenceTarget.source.rawValue)] old=\(oldVersion) new=\(newestVersion)")
                            break
                        }

                        guard comparison > 0 else {
                            appendPatchyLog("Patchy ignored non-newer driver [\(referenceTarget.source.rawValue)] latest=\(newestVersion) lastPosted=\(oldVersion)")
                            break
                        }

                        let fallback = PatchyRuntime.fallbackMessage(for: mapped)
                        for target in targets {
                            let validation = await validatePatchyTarget(target)
                            guard validation.isValid else {
                                updatePatchyTargetRuntimeState(id: target.id) { entry in
                                    entry.lastCheckedAt = Date()
                                    entry.lastStatus = validation.detail
                                }
                                appendPatchyLog("Patchy cycle [\(target.source.rawValue)] skipped target \(target.channelId): \(validation.detail)")
                                continue
                            }

                            let delivery = await sendPatchyNotificationDetailed(
                                channelId: target.channelId,
                                message: fallback,
                                embedJSON: await patchyEmbedJSON(mapped.embedJSON, for: target, item: driverItem),
                                roleIDs: target.roleIDs,
                                iconAttachment: await patchySteamIconAttachment(for: target)
                            )
                            updatePatchyTargetRuntimeState(id: target.id) { entry in
                                entry.lastRunAt = Date()
                                entry.lastStatus = delivery.detail
                            }
                            if delivery.ok {
                                try await patchyChecker.save(identifier: newestVersion, for: versionKey)
                            }
                        }
                    }
                } else if let githubItem = item as? GitHubUpdateItem {
                    let identifier = githubItem.identifier
                    let key = PatchyRuntime.lastPostedGitHubIdentifierKey(for: githubItem.sourceKey)
                    let check = try await patchyChecker.check(identifier: identifier, for: key)
                    mapped = PatchyRuntime.map(item: githubItem, change: check)

                    for target in targets {
                        updatePatchyTargetRuntimeState(id: target.id) { entry in
                            entry.lastCheckedAt = Date()
                            entry.lastStatus = mapped.statusSummary
                        }
                    }

                    switch check {
                    case .firstSeen:
                        try await patchyChecker.save(identifier: identifier, for: key)
                        appendPatchyLog("Patchy GitHub baseline initialized [\(referenceTarget.githubRepo)] id=\(identifier)")
                    case .unchanged:
                        break
                    case .changed:
                        let fallback = PatchyRuntime.fallbackMessage(for: mapped)
                        for target in targets {
                            let validation = await validatePatchyTarget(target)
                            guard validation.isValid else {
                                updatePatchyTargetRuntimeState(id: target.id) { entry in
                                    entry.lastCheckedAt = Date()
                                    entry.lastStatus = validation.detail
                                }
                                appendPatchyLog("Patchy cycle [GitHub] skipped target \(target.channelId): \(validation.detail)")
                                continue
                            }

                            let delivery = await sendPatchyNotificationDetailed(
                                channelId: target.channelId,
                                message: fallback,
                                embedJSON: await patchyEmbedJSON(mapped.embedJSON, for: target, item: githubItem),
                                roleIDs: target.roleIDs,
                                iconAttachment: await patchySteamIconAttachment(for: target)
                            )
                            updatePatchyTargetRuntimeState(id: target.id) { entry in
                                entry.lastRunAt = Date()
                                entry.lastStatus = delivery.detail
                            }
                            if delivery.ok {
                                try await patchyChecker.save(identifier: identifier, for: key)
                            }
                        }
                    }
                } else if let steamItem = item as? SteamUpdateItem {
                    let newestStamp = PatchyRuntime.makeSteamOrderingStamp(item: steamItem)
                    let steamKey = PatchyRuntime.lastPostedSteamIdentifierKey(for: item.sourceKey)
                    let steamCheck = try await patchyChecker.check(identifier: newestStamp, for: steamKey)
                    mapped = PatchyRuntime.map(item: item, change: steamCheck)

                    for target in targets {
                        updatePatchyTargetRuntimeState(id: target.id) { entry in
                            entry.lastCheckedAt = Date()
                            entry.lastStatus = mapped.statusSummary
                        }
                    }

                    switch steamCheck {
                    case .firstSeen:
                        try await patchyChecker.save(identifier: newestStamp, for: steamKey)
                        appendPatchyLog("Patchy Steam baseline initialized [\(referenceTarget.steamAppID)] stamp=\(newestStamp)")
                    case .unchanged:
                        break
                    case .changed(let oldStamp, _):
                        guard let comparison = PatchyRuntime.compareSteamOrderingStamp(newestStamp, oldStamp) else {
                            try await patchyChecker.save(identifier: newestStamp, for: steamKey)
                            appendPatchyLog("Patchy migrated legacy Steam baseline [\(referenceTarget.steamAppID)] old=\(oldStamp) new=\(newestStamp)")
                            break
                        }

                        guard comparison > 0 else {
                            appendPatchyLog("Patchy ignored non-newer Steam item [\(referenceTarget.steamAppID)] latest=\(newestStamp) lastPosted=\(oldStamp)")
                            break
                        }

                        let fallback = PatchyRuntime.fallbackMessage(for: mapped)
                        for target in targets {
                            let validation = await validatePatchyTarget(target)
                            guard validation.isValid else {
                                updatePatchyTargetRuntimeState(id: target.id) { entry in
                                    entry.lastCheckedAt = Date()
                                    entry.lastStatus = validation.detail
                                }
                                appendPatchyLog("Patchy cycle [\(target.source.rawValue)] skipped target \(target.channelId): \(validation.detail)")
                                continue
                            }

                            let delivery = await sendPatchyNotificationDetailed(
                                channelId: target.channelId,
                                message: fallback,
                                embedJSON: await patchyEmbedJSON(mapped.embedJSON, for: target, item: steamItem),
                                roleIDs: target.roleIDs,
                                iconAttachment: await patchySteamIconAttachment(for: target)
                            )
                            updatePatchyTargetRuntimeState(id: target.id) { entry in
                                entry.lastRunAt = Date()
                                entry.lastStatus = delivery.detail
                            }
                            if delivery.ok {
                                try await patchyChecker.save(identifier: newestStamp, for: steamKey)
                            }
                        }
                    }
                } else {
                    let change = try await patchyChecker.check(item: item)
                    try await patchyChecker.save(item: item)
                    mapped = PatchyRuntime.map(item: item, change: change)

                    for target in targets {
                        updatePatchyTargetRuntimeState(id: target.id) { entry in
                            entry.lastCheckedAt = Date()
                            entry.lastStatus = mapped.statusSummary
                        }
                    }

                    if change.isNewItem {
                        let fallback = PatchyRuntime.fallbackMessage(for: mapped)
                        for target in targets {
                            let validation = await validatePatchyTarget(target)
                            guard validation.isValid else {
                                updatePatchyTargetRuntimeState(id: target.id) { entry in
                                    entry.lastCheckedAt = Date()
                                    entry.lastStatus = validation.detail
                                }
                                appendPatchyLog("Patchy cycle [\(target.source.rawValue)] skipped target \(target.channelId): \(validation.detail)")
                                continue
                            }

                            let delivery = await sendPatchyNotificationDetailed(
                                channelId: target.channelId,
                                message: fallback,
                                embedJSON: await patchyEmbedJSON(mapped.embedJSON, for: target, item: item),
                                roleIDs: target.roleIDs,
                                iconAttachment: await patchySteamIconAttachment(for: target)
                            )
                            updatePatchyTargetRuntimeState(id: target.id) { entry in
                                entry.lastRunAt = Date()
                                entry.lastStatus = delivery.detail
                            }
                        }
                    }
                }
            } catch {
                if Task.isCancelled || error is CancellationError || (error as? URLError)?.code == .cancelled {
                    appendPatchyLog("Patchy check cancelled. No provider result.")
                    return
                }
                for target in targets {
                    updatePatchyTargetRuntimeState(id: target.id) { entry in
                        entry.lastCheckedAt = Date()
                        entry.lastStatus = "Patchy check failed: \(error.localizedDescription)"
                    }
                }
                appendPatchyLog("Patchy cycle \(referenceTarget.source.rawValue) failed: \(error.localizedDescription)")
            }
        }

        persistSettingsQuietly()
    }

    private func isPatchyTargetDue(_ target: PatchySourceTarget, now: Date, trigger: String) -> Bool {
        guard trigger == "Scheduled" else { return true }
        guard let lastCheckedAt = target.lastCheckedAt else { return true }

        let defaultInterval = PatchyEmbedAccent.defaultPollingIntervalMinutes(for: target.source)
        let configuredInterval = target.pollingIntervalMinutes > 0 ? target.pollingIntervalMinutes : defaultInterval
        let minimumInterval = target.source == .github ? 5 : 15
        let clampedInterval = max(configuredInterval, minimumInterval)
        return now.timeIntervalSince(lastCheckedAt) >= Double(clampedInterval * 60)
    }

    private func patchyEmbedJSON(_ embedJSON: String, for target: PatchySourceTarget, item: (any UpdateItem)? = nil) async -> String {
        let trimmed = embedJSON.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let data = trimmed.data(using: .utf8),
              var payload = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              var embeds = payload["embeds"] as? [[String: Any]],
              !embeds.isEmpty
        else {
            return embedJSON
        }

        embeds[0]["color"] = PatchyEmbedAccent.discordColorInt(hex: target.embedColorHex, source: target.source)
        if target.summarizeWithAppleIntelligence, let summaryInput = patchySummaryInput(for: item) {
            if let summary = await aiService.summarizePatchyUpdateWithAppleIntelligence(
                updateText: summaryInput.text,
                source: summaryInput.source
            ) {
                embeds[0] = patchyEmbedWithSummary(embeds[0], summary: summary, title: "AI Summary")
                appendPatchyLog("Summarised with AI [\(target.source.rawValue)].")
            } else if !summaryInput.fallback.isEmpty {
                embeds[0] = patchyEmbedWithSummary(embeds[0], summary: summaryInput.fallback, title: "Summary")
                appendPatchyLog("Used deterministic summary [\(target.source.rawValue)].")
            } else {
                appendPatchyLog("AI summary skipped [\(target.source.rawValue)]: Apple Intelligence unavailable or returned no summary.")
            }
        }
        payload["embeds"] = embeds

        guard let encoded = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys, .withoutEscapingSlashes]),
              let output = String(data: encoded, encoding: .utf8)
        else {
            return embedJSON
        }
        return output
    }

    private func patchySummaryInput(for item: (any UpdateItem)?) -> PatchySummaryInput? {
        guard let item else { return nil }

        if let driver = item as? DriverUpdateItem {
            let digest = patchyReleaseNotesDigest(driver.releaseNotes)
            let fallback = patchyDeterministicSummary(
                lead: "\(driver.releaseNotes.author) \(driver.releaseNotes.version)",
                date: driver.releaseNotes.date,
                highlights: digest
            )
            let text = """
            Summary brief:
            Product/vendor: \(driver.releaseNotes.author)
            Title: \(driver.releaseNotes.title)
            Version: \(driver.releaseNotes.version)
            Release date: \(driver.releaseNotes.date)
            Key extracted changes:
            \(patchyNumberedList(digest))

            Full notes:
            \(patchyReleaseNotesText(driver.releaseNotes))
            """
            return PatchySummaryInput(source: "\(driver.releaseNotes.author) driver release", text: text, fallback: fallback)
        }

        if let github = item as? GitHubUpdateItem {
            let modeLabel: String
            switch github.info.mode {
            case .releases:
                modeLabel = "release"
            case .commits:
                modeLabel = "commit"
            case .allCommits:
                modeLabel = "commit across branches"
            }
            let cleanedBody = patchyCleanPlainText(github.info.summary)
            let digest = patchyDigestLines(from: cleanedBody, limit: 6)
            let fallback = patchyDeterministicSummary(
                lead: "\(github.info.author) \(github.info.displayVersion)",
                date: github.info.date,
                highlights: digest.isEmpty ? [github.info.title] : digest
            )
            let text = """
            Summary brief:
            Repository/source: \(github.info.author)
            Type: GitHub \(modeLabel)
            Title: \(github.info.title)
            Version/identifier: \(github.info.displayVersion)
            Date: \(github.info.date)
            URL: \(github.info.url)
            Key extracted changes:
            \(patchyNumberedList(digest.isEmpty ? [github.info.title] : digest))

            Full notes:
            \(cleanedBody)
            """
            return PatchySummaryInput(source: "GitHub \(modeLabel)", text: text, fallback: fallback)
        }

        if let steam = item as? SteamUpdateItem {
            let cleaned = patchyCleanPlainText(steam.newsItem.contents)
            let digest = patchyDigestLines(from: cleaned, limit: 6)
            let fallback = patchyDeterministicSummary(
                lead: "\(steam.newsItem.feedLabel) - \(steam.newsItem.title)",
                date: steam.newsItem.dateFormatted,
                highlights: digest
            )
            let text = """
            Summary brief:
            Game/source: \(steam.newsItem.feedLabel)
            Title: \(steam.newsItem.title)
            Date: \(steam.newsItem.dateFormatted)
            URL: \(steam.newsItem.url)
            Key extracted changes:
            \(patchyNumberedList(digest))

            Full notes:
            \(cleaned)
            """
            return PatchySummaryInput(source: "\(steam.newsItem.feedLabel) Steam patch notes", text: text, fallback: fallback)
        }

        return nil
    }

    private func patchyReleaseNotesDigest(_ releaseNotes: ReleaseNotes) -> [String] {
        var lines: [String] = []
        let priorityTitles = ["highlight", "fixed", "fix", "known", "issue", "compat", "support", "change", "new", "improvement", "resolved"]

        for section in releaseNotes.sections {
            let title = section.title.trimmingCharacters(in: .whitespacesAndNewlines)
            for bullet in section.bullets {
                let text = bullet.text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { continue }
                let line = title.isEmpty ? text : "\(title): \(text)"
                if priorityTitles.contains(where: { title.localizedCaseInsensitiveContains($0) || text.localizedCaseInsensitiveContains($0) }) {
                    lines.insert(line, at: min(lines.count, 3))
                } else {
                    lines.append(line)
                }
                for sub in bullet.subBullets {
                    let subText = sub.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !subText.isEmpty {
                        lines.append(title.isEmpty ? subText : "\(title): \(subText)")
                    }
                }
            }
        }

        return Array(patchyUniqueLines(lines).prefix(8))
    }

    private func patchyDigestLines(from text: String, limit: Int) -> [String] {
        let candidates = text
            .components(separatedBy: CharacterSet(charactersIn: "\n\r"))
            .flatMap { line in
                line
                    .components(separatedBy: ". ")
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            }
            .map { line -> String in
                var cleaned = line
                while let first = cleaned.first, "-*•0123456789. ".contains(first) {
                    cleaned.removeFirst()
                    cleaned = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
                }
                return cleaned
            }
            .filter { $0.count >= 18 }

        return Array(patchyUniqueLines(candidates).prefix(limit))
    }

    private func patchyUniqueLines(_ lines: [String]) -> [String] {
        var seen = Set<String>()
        var output: [String] = []
        for line in lines {
            let cleaned = patchyTruncateText(line, limit: 220)
            let key = cleaned.lowercased()
            guard !cleaned.isEmpty, !seen.contains(key) else { continue }
            seen.insert(key)
            output.append(cleaned)
        }
        return output
    }

    private func patchyNumberedList(_ lines: [String]) -> String {
        let useful = lines.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        guard !useful.isEmpty else { return "- No detailed changes were extracted." }
        return useful.prefix(8).enumerated().map { index, line in
            "\(index + 1). \(line)"
        }.joined(separator: "\n")
    }

    private func patchyDeterministicSummary(lead: String, date: String, highlights: [String]) -> String {
        let cleanLead = lead.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanDate = date.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanLead.isEmpty else { return "" }

        let useful = highlights
            .map { patchyTruncateText($0, limit: 180) }
            .filter { !$0.isEmpty }
        let dateText = cleanDate.isEmpty || cleanDate == "-" ? "" : " dated \(cleanDate)"

        guard !useful.isEmpty else {
            return "\(cleanLead)\(dateText) is available, but the upstream notes did not expose enough detail for a deeper summary."
        }

        let first = useful.prefix(3).joined(separator: "; ")
        if useful.count > 3 {
            let remaining = useful.dropFirst(3).prefix(2).joined(separator: "; ")
            return "\(cleanLead)\(dateText) focuses on \(first). Also worth noting: \(remaining)."
        }
        return "\(cleanLead)\(dateText) focuses on \(first)."
    }

    private func patchyCleanPlainText(_ text: String) -> String {
        text
            .replacingOccurrences(of: #"<[^>]+>"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\[[^\]]+\]"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"https?://\S+"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"[_`#>\t]+"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func patchyTruncateText(_ text: String, limit: Int) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > limit else { return trimmed }
        return String(trimmed.prefix(limit - 3)).trimmingCharacters(in: .whitespacesAndNewlines) + "..."
    }

    private func patchyReleaseNotesText(_ releaseNotes: ReleaseNotes) -> String {
        releaseNotes.sections.map { section in
            var lines = [section.title]
            for bullet in section.bullets {
                lines.append("- \(bullet.text)")
                lines += bullet.subBullets.map { "  - \($0)" }
            }
            return lines.joined(separator: "\n")
        }
        .joined(separator: "\n\n")
    }

    private func patchyEmbedWithSummary(_ embed: [String: Any], summary: String, title: String) -> [String: Any] {
        let cleanedSummary = patchyNormalizedAISummary(summary)
        guard !cleanedSummary.isEmpty else { return embed }

        var updated = embed
        let existingDescription = (embed["description"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let summaryBlock = "**\(title)**\n\(cleanedSummary)"
        let combined = existingDescription.isEmpty ? summaryBlock : "\(summaryBlock)\n\n\(existingDescription)"
        updated["description"] = patchyTruncateDiscordDescription(combined)
        return updated
    }

    private func patchyNormalizedAISummary(_ summary: String) -> String {
        let paragraphs = summary
            .components(separatedBy: "\n\n")
            .map { paragraph in
                paragraph
                    .components(separatedBy: .newlines)
                    .map { line -> String in
                        var text = line.trimmingCharacters(in: .whitespacesAndNewlines)
                        while text.hasPrefix("-") || text.hasPrefix("•") || text.hasPrefix("*") {
                            text.removeFirst()
                            text = text.trimmingCharacters(in: .whitespacesAndNewlines)
                        }
                        return text
                    }
                    .filter { !$0.isEmpty }
                    .joined(separator: " ")
            }
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        return paragraphs.prefix(2).joined(separator: "\n\n")
    }

    private func patchyTruncateDiscordDescription(_ description: String) -> String {
        let limit = 4096
        guard description.count > limit else { return description }
        return String(description.prefix(limit - 3)) + "..."
    }

    func updatePatchyTargetRuntimeState(id: UUID, apply: (inout PatchySourceTarget) -> Void) {
        guard let idx = settings.patchy.sourceTargets.firstIndex(where: { $0.id == id }) else { return }
        var target = settings.patchy.sourceTargets[idx]
        apply(&target)
        settings.patchy.sourceTargets[idx] = target
    }

    func persistSettingsQuietly() {
        let snapshot = settings
        Task {
            guard canPersistSettingsSnapshot(snapshot) else { return }
            do {
                try await store.save(snapshot)
                try await swiftMeshConfigStore.save(snapshot.swiftMeshSettings)
            } catch {
                await MainActor.run {
                    self.logs.append("❌ Failed saving settings: \(error.localizedDescription)")
                }
            }
        }
    }

    func migrateLegacyPatchySettingsIfNeeded(_ loaded: inout BotSettings) -> Bool {
        guard loaded.patchy.sourceTargets.isEmpty, !loaded.patchy.targets.isEmpty else {
            return false
        }

        let migratedTargets = loaded.patchy.targets.map { legacy in
            PatchySourceTarget(
                isEnabled: legacy.isEnabled,
                source: loaded.patchy.source,
                steamAppID: loaded.patchy.steamAppID,
                serverId: legacy.serverId,
                channelId: legacy.channelId,
                roleIDs: legacy.roleIDs
            )
        }

        loaded.patchy.sourceTargets = migratedTargets
        return true
    }

    func migrateLegacyWikiBridgeSettingsIfNeeded(_ loaded: inout BotSettings) -> Bool {
        let previousTargets = loaded.wikiBot.sources.count
        let previousPrimary = loaded.wikiBot.sources.first(where: { $0.isPrimary })?.id
        loaded.wikiBot.normalizeSources()
        let currentPrimary = loaded.wikiBot.sources.first(where: { $0.isPrimary })?.id
        return previousTargets != loaded.wikiBot.sources.count || previousPrimary != currentPrimary
    }

    func patchyErrorDiagnostic(from error: Error) -> String {
        let ns = error as NSError
        let explicitStatusCode = ns.userInfo["statusCode"] as? Int
        let statusCode = explicitStatusCode ?? ns.code
        let body = (ns.userInfo["responseBody"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        if ns.domain == NSURLErrorDomain {
            switch ns.code {
            case NSURLErrorNotConnectedToInternet:
                return "Network appears offline. Check the internet connection and try again."
            case NSURLErrorTimedOut:
                return "Network request timed out while contacting the update source."
            case NSURLErrorCannotFindHost, NSURLErrorCannotConnectToHost, NSURLErrorDNSLookupFailed:
                return "Could not reach the update source host. Please try again shortly."
            default:
                let localized = error.localizedDescription.trimmingCharacters(in: .whitespacesAndNewlines)
                if !localized.isEmpty {
                    return "Network request failed: \(localized)"
                }
                return "Network request failed."
            }
        }

        if explicitStatusCode == nil && body.isEmpty {
            let localized = error.localizedDescription.trimmingCharacters(in: .whitespacesAndNewlines)
            if !localized.isEmpty,
               localized != "The operation couldn’t be completed." {
                return localized
            }
        }

        // Try to parse Discord's specific error code from the JSON body
        var discordCode: Int?
        if let data = body.data(using: .utf8),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let code = json["code"] as? Int {
            discordCode = code
        }

        // Map to HIG-aligned, actionable messages
        switch (statusCode, discordCode) {
        case (403, 50001?):
            return "SwiftBot cannot view this channel. Check permissions in the Discord server."
        case (403, 50013?):
            return "SwiftBot lacks 'Embed Links' or 'Mention' permissions in this channel."
        case (404, 10003?):
            return "Channel not found. It may have been deleted — please remove or update this target."
        case (401, _):
            return "Invalid Bot Token. Please check your token in General Settings."
        case (429, _):
            return "Sending too fast. Discord is temporarily limiting requests."
        default:
            if !body.isEmpty && body != "-" {
                let trimmedBody = body.count > 120 ? String(body.prefix(117)) + "..." : body
                return "Failed to send (HTTP \(statusCode)). Details: \(trimmedBody)"
            }
            return "Failed to send (HTTP \(statusCode)). Check Patchy logs for details."
        }
    }

    /// Scrapers degrade quietly: an upstream index goes stale or a page stops
    /// parsing, and the fetch still "succeeds" — just pinned to an old release.
    /// Any warning a source raises about that is written to the Patchy log.
    func logPatchyItemDiagnostics(_ item: any UpdateItem, context: String) {
        guard let driverItem = item as? DriverUpdateItem else { return }
        for note in driverItem.diagnostics where !note.isEmpty {
            appendPatchyLog("\(context) warning: \(note)")
        }
    }

    func appendPatchyErrorTraceIfPresent(_ error: Error, context: String) {
        let ns = error as NSError
        guard let trace = ns.userInfo["amdDebugTrace"] as? String,
              !trace.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return
        }

        for line in trace.components(separatedBy: .newlines) where !line.isEmpty {
            appendPatchyLog("\(context) debug: \(line)")
        }
    }

    func resolveSteamNameIfNeeded(for target: PatchySourceTarget) {
        guard target.source == .steam else { return }
        let appID = target.steamAppID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !appID.isEmpty else { return }
        let needsName = (settings.patchy.steamAppNames[appID] ?? "").isEmpty
        let needsIcon = target.useSteamIcon && (settings.patchy.steamAppIcons[appID] ?? "").isEmpty
        guard needsName || needsIcon else { return }

        Task {
            async let nameResult = needsName ? fetchSteamAppName(appID: appID) : nil
            async let iconResult = needsIcon ? fetchSteamClientIconURL(appID: appID) : nil
            let (name, icon) = await (nameResult, iconResult)
            guard name != nil || icon != nil else { return }
            await MainActor.run {
                if let name { self.settings.patchy.steamAppNames[appID] = name }
                if let icon { self.settings.patchy.steamAppIcons[appID] = icon }
                self.persistSettingsQuietly()
            }
        }
    }

    /// Resolves the Steam `clienticon` for an app and returns the full `.ico`
    /// CDN URL (multi-resolution, up to 256x256). The icon hash isn't exposed by
    /// the keyless store endpoints, so we read it from the public steamcmd
    /// metadata mirror (`common.clienticon`).
    func fetchSteamClientIconURL(appID: String) async -> String? {
        guard let url = URL(string: "https://api.steamcmd.net/v1/info/\(appID)") else {
            return nil
        }

        do {
            let (data, response) = try await URLSession.shared.data(from: url)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                return nil
            }
            guard
                let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                let dataNode = root["data"] as? [String: Any],
                let appNode = dataNode[appID] as? [String: Any],
                let common = appNode["common"] as? [String: Any],
                let hash = (common["clienticon"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                !hash.isEmpty
            else {
                return nil
            }

            return "https://cdn.cloudflare.steamstatic.com/steamcommunity/public/images/apps/\(appID)/\(hash).ico"
        } catch {
            return nil
        }
    }

    /// Downloads a Steam target's cached `.ico` icon and converts the largest
    /// frame to PNG so it can be attached to a Discord embed (Discord doesn't
    /// render `.ico`). Returns `nil` for non-Steam targets or on any failure,
    /// in which case the caller falls back to the URL-based embed thumbnail.
    func patchySteamIconAttachment(for target: PatchySourceTarget) async -> (data: Data, filename: String)? {
        guard target.source == .steam, target.useSteamIcon else { return nil }
        let appID = target.steamAppID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !appID.isEmpty,
              let urlString = settings.patchy.steamAppIcons[appID]?.trimmingCharacters(in: .whitespacesAndNewlines),
              !urlString.isEmpty,
              let url = URL(string: urlString)
        else {
            return nil
        }

        do {
            let (data, response) = try await URLSession.shared.data(from: url)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                  let png = patchyConvertICOToPNG(data)
            else {
                return nil
            }
            return (png, "steam_\(appID)_icon.png")
        } catch {
            return nil
        }
    }

    /// Picks the highest-resolution frame from a multi-resolution `.ico` and
    /// re-encodes it as PNG.
    private func patchyConvertICOToPNG(_ data: Data) -> Data? {
        guard let image = NSImage(data: data) else { return nil }
        let bitmapReps = image.representations.compactMap { $0 as? NSBitmapImageRep }
        if let best = bitmapReps.max(by: { $0.pixelsWide * $0.pixelsHigh < $1.pixelsWide * $1.pixelsHigh }) {
            return best.representation(using: .png, properties: [:])
        }
        guard let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff) else { return nil }
        return rep.representation(using: .png, properties: [:])
    }

    func fetchSteamAppName(appID: String) async -> String? {
        guard let url = URL(string: "https://store.steampowered.com/api/appdetails?appids=\(appID)&l=english") else {
            return nil
        }

        do {
            let (data, response) = try await URLSession.shared.data(from: url)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                return nil
            }
            guard
                let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                let appNode = root[appID] as? [String: Any],
                let success = appNode["success"] as? Bool, success,
                let dataNode = appNode["data"] as? [String: Any],
                let name = dataNode["name"] as? String
            else {
                return nil
            }

            let cleaned = name.trimmingCharacters(in: .whitespacesAndNewlines)
            return cleaned.isEmpty ? nil : cleaned
        } catch {
            return nil
        }
    }

}
