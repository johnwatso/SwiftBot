# Rendered evidence

[Return to the audit](README.md) · SwiftBot `7d99c0e` · 14 December 2026

## Destination captures and measurements

Each row links to full viewport captures, with heights of the outer page header in CSS pixels. Chrome at 1× with Aurora and reduced motion. Desktop and phone pairs were captured in both OS appearances. The two representative columns below show opposite appearances. For the gallery the page has its own theme picker, so the light example explicitly uses Light. Other measurements use the unmodified fixture UI. The 320 and 1024 columns are light. A dash indicates no ordinary page header. Browser scrollbars reserve space inside the viewport.

| Page | Desktop light | Phone dark | Header height at 1440 / 1024 / 390 / 320 | Horizontal scroll in .content, pixels beyond client width |
|---|---|---|---|---|
| Overview | [1440 × 940](evidence/1440l-overview.webp) | [390 × 844](evidence/390d-overview.webp) | – / – / – / – | [+10 at 320](evidence/320l-overview.webp) |
| Activity | [1440 × 940](evidence/1440l-activity.webp) | [390 × 844](evidence/390d-activity.webp) | 44 / 44 / 86 / 132 | – |
| Analytics | [1440 × 940](evidence/1440l-analytics.webp) | [390 × 844](evidence/390d-analytics.webp) | 44 / 44 / 86 / 115 | [+35 at 320](evidence/320l-analytics.webp) |
| Commands | [1440 × 940](evidence/1440l-commands.webp) | [390 × 844](evidence/390d-commands.webp) | 44 / 44 / 44 / 44 | – |
| Rules | [1440 × 940](evidence/1440l-automations.webp) | [390 × 844](evidence/390d-automations.webp) | 44 / 86 / 86 / 86 | – |
| All | [1440 × 940](evidence/1440l-all.webp) | [390 × 844](evidence/390d-all.webp) | 44 / 86 / 86 / 86 | – |
| Moderation | [1440 × 940](evidence/1440l-moderation.webp) | [390 × 844](evidence/390d-moderation.webp) | 44 / 86 / 86 / 86 | – |
| Welcome Flow | [1440 × 940](evidence/1440l-welcome.webp) | [390 × 844](evidence/390d-welcome.webp) | 44 / 84 / 84 / 84 | – |
| Events | [1440 × 940](evidence/1440l-events.webp) | [390 × 844](evidence/390d-events.webp) | 44 / 86 / 86 / 86 | – |
| Announcer | [1440 × 940](evidence/1440l-announcer.webp) | [390 × 844](evidence/390d-announcer.webp) | 44 / 44 / 44 / 86 | – |
| Expressions | [1440 × 940](evidence/1440l-expressions.webp) | [390 × 844](evidence/390d-expressions.webp) | 44 / 44 / 86 / 132 | [+20 at 1024](evidence/1024l-expressions.webp) |
| Game Tracker | [1440 × 940](evidence/1440l-gametracker.webp) | [390 × 844](evidence/390d-gametracker.webp) | 44 / 44 / 132 / 132 | – |
| Patchy | [1440 × 940](evidence/1440l-patchy.webp) | [390 × 844](evidence/390d-patchy.webp) | 44 / 44 / 86 / 86 | [+31 at 320](evidence/320l-patchy.webp) |
| Sweep | [1440 × 940](evidence/1440l-sweep.webp) | [390 × 844](evidence/390d-sweep.webp) | 44 / 44 / 44 / 86 | – |
| Lookup | [1440 × 940](evidence/1440l-wikibridge.webp) | [390 × 844](evidence/390d-wikibridge.webp) | 44 / 44 / 44 / 44 | [+12 at 320](evidence/320l-wikibridge.webp) |
| Recordings | [1440 × 940](evidence/1440l-recordings.webp) | [390 × 844](evidence/390d-recordings.webp) | 44 / 127 / 167 / 207 | – |
| Rewind | [1440 × 940](evidence/1440l-rewind.webp) | [390 × 844](evidence/390d-rewind.webp) | 44 / 44 / 44 / 86 | [+30 at 320](evidence/320l-rewind.webp) |
| SwiftMesh | [1440 × 940](evidence/1440l-swiftmesh.webp) | [390 × 844](evidence/390d-swiftmesh.webp) | 44 / 44 / 86 / 86 | – |
| Settings | [1440 × 940](evidence/1440l-settings.webp) | [390 × 844](evidence/390d-settings.webp) | 44 / 44 / 44 / 44 | – |
| Preferences | [1440 × 940](evidence/1440l-userprefs.webp) | [390 × 844](evidence/390d-userprefs.webp) | 44 / 44 / 44 / 44 | – |
| Standby | [1440 × 940](evidence/1440l-standby.webp) | [390 × 844](evidence/390d-standby.webp) | – / – / – / – | – |
| Gallery | [1440 × 940](evidence/components-light.webp) | [390 × 844](evidence/390d-components.webp) | – / – / – / – | – |

A dash in the final column means the scan did not detect excess width above 3px for that container. It cannot rule out clipped descendants, negative offsets, offscreen focus or overlapping siblings. The Events, Welcome and Expressions captures illustrate this limitation. Header height includes wrapped actions. The five hub rows use real tab clicks after opening Rules. Direct URL tests were separate.

## Interaction and state captures

The screenshots below are from Chrome unless labelled WebKit. The default for interaction captures is desktop light. The gallery uses its own appearance setting. Phone views use dark unless marked light. Preview assets include local rank badges standing in for emojis. External requests were blocked. Playback errors and missing remote avatars or album covers are fixture conditions.

**Shell**

[Drawer](evidence/drawer.webp) · [Overview palette](evidence/1440l-overview-palette.webp) · [Overview details](evidence/1440l-overview-details.webp) · [Overview voice](evidence/1440l-overview-voice.webp) · [Recent Activity · Errors](evidence/1440l-overview-recent.webp)

**Monitor**

[Clear log confirmation](evidence/1440l-activity-clear.webp) · [Activity empty](evidence/1440l-activity-empty.webp) · [All filters deselected](evidence/1440l-activity-chips.webp) · [Analytics chart](evidence/analytics-chart.webp) · [Analytics month](evidence/1440l-analytics-month.webp) · [Analytics year](evidence/1440l-analytics-year.webp) · [Phone analytics](evidence/small-analytics.webp)

**Commands and hub**

[Music link watcher](evidence/1440l-commands-music.webp) · [No matching commands](evidence/1440l-commands-empty.webp) · [Commands keyboard focus](evidence/focus.webp) · [All after typing party](evidence/typing.webp) · [No matching rules](evidence/1440l-automations-empty.webp) · [Template picker](evidence/1440l-automations-new.webp) · [Blank rule](evidence/automations-blank.webp) · [Edit rule](evidence/1440l-automations-edit.webp) · [Phone automations edit](evidence/390d-automations-edit.webp) · [Check result](evidence/automationEditorValidate.webp) · [Simulation result](evidence/simRun.webp) · [Delete confirmation](evidence/ruledelete.webp) · [Moderation edit](evidence/1440l-moderation-edit.webp) · [Moderation templates](evidence/1440l-moderation-templates.webp) · [Phone welcome edit](evidence/390d-welcome-edit.webp) · [Phone events new](evidence/390d-events-new.webp)

**Announcer**

[Announcer edit](evidence/1440l-announcer-edit.webp) · [Phone announcer new](evidence/390d-announcer-new.webp)

**Emoji library**

[Second server](evidence/secondserver.webp) · [Vault](evidence/1440l-expressions-vault.webp) · [Collections](evidence/1440l-expressions-collections.webp) · [Opened THE FINALS](evidence/expressions-collection.webp) · [SwiftBot emojis shown](evidence/1440l-expressions-show.webp) · [Empty](evidence/1440l-expressions-empty.webp) · [Insights](evidence/1440l-expressions-insights.webp) · [Suggested renames](evidence/1440l-expressions-suggest.webp) · [Rename](evidence/1440l-expressions-rename.webp) · [Collection chooser](evidence/expressions-membership.webp)

**Soundboard**

[On server](evidence/1440l-expressions-sound.webp) · [Sound Vault](evidence/1440l-expressions-soundvault.webp) · [Sound collections](evidence/1440l-expressions-soundcollections.webp) · [Edit clip](evidence/expressions-soundedit.webp) · [Import audio on phone](evidence/390d-expressions-import.webp)

**Actions and selection**

[Desktop menu in light](evidence/menu1440light.webp) · [Desktop menu in dark](evidence/menu1440dark.webp) · [Phone menu in light](evidence/menu390light.webp) · [Phone menu in dark](evidence/menu390dark.webp) · [Phone action row](evidence/small-expressions.webp) · [Swap hover](evidence/expressions-hover.webp) · [Selection after changing libraries](evidence/vault-card.webp) · [Selection after search](evidence/vault-filter.webp) · [Server selection](evidence/1440l-expressions-bulk.webp) · [Vault selection](evidence/1440l-expressions-vaultbulk.webp) · [Delete confirmation](evidence/1440l-expressions-delete.webp) · [Swap out](evidence/1440l-expressions-swap.webp) · [Swap in](evidence/1440l-expressions-swapin.webp) · [Phone expressions swap](evidence/390d-expressions-swap.webp)

**Game Tracker**

[Automation and history](evidence/gametracker-bottom.webp) · [Add player](evidence/1440l-gametracker-add.webp) · [Edit player](evidence/1440l-gametracker-edit.webp) · [Post settings](evidence/1440l-gametracker-post.webp) · [Post settings on phone](evidence/390d-gametracker-post.webp) · [Session preview](evidence/gametracker-session.webp) · [Single player preview](evidence/gametracker-one.webp)

**Patchy, Sweep and Lookup**

[Patchy add](evidence/1440l-patchy-add.webp) · [Patchy edit](evidence/1440l-patchy-edit.webp) · [Sweep add](evidence/1440l-sweep-add.webp) · [Sweep review](evidence/1440l-sweep-review.webp) · [Sweep preview](evidence/sweep-pv.webp) · [Phone sweep edit](evidence/390d-sweep-edit.webp) · [Lookup add](evidence/1440l-wikibridge-add.webp) · [Lookup edit](evidence/1440l-wikibridge-edit.webp)

**Media**

[Library at 1024px](evidence/1024l-recordings.webp) · [Recordings games](evidence/1440l-recordings-games.webp) · [Game detail](evidence/1440l-recordings-game.webp) · [Who records](evidence/1440l-recordings-who.webp) · [Fix Match](evidence/recordings-fix.webp) · [Recordings player](evidence/recordings-player.webp) · [Phone player](evidence/small-recordings.webp) · [Delivery settings](evidence/rewind-bottom.webp) · [Rewind play](evidence/1440l-rewind-play.webp) · [Rewind post](evidence/1440l-rewind-post.webp) · [Rewind user](evidence/1440l-rewind-user.webp)

**System and Preferences**

[SwiftMesh dark](evidence/1440d-swiftmesh.webp) · [SwiftMesh bottom](evidence/swiftmesh-bottom.webp) · [SwiftMesh icon](evidence/1440l-swiftmesh-icon.webp) · [SwiftMesh operator](evidence/1440l-swiftmesh-operator.webp) · [SwiftMesh forget](evidence/1440l-swiftmesh-forget.webp) · [Settings bottom](evidence/settings-bottom.webp) · [Settings access](evidence/settings-access.webp) · [Settings permissions](evidence/1440l-settings-permissions.webp) · [Time zones](evidence/1440l-settings-zones.webp) · [Personality](evidence/1440l-settings-persona.webp) · [Settings memory](evidence/1440l-settings-memory.webp) · [Clear Cache](evidence/1440l-settings-clear.webp) · [Passkeys](evidence/1440l-userprefs-keys.webp) · [Compact density](evidence/1440l-userprefs-compact.webp)

**Delayed reads and simulated 503 responses**

[Loading](evidence/expressions-loading.webp) · [503](evidence/expressions-503.webp) · [Activity loading](evidence/activity-loading.webp) · [Activity 503](evidence/activity-503.webp) · [Commands loading](evidence/commands-loading.webp) · [Commands 503](evidence/commands-503.webp) · [Automations loading](evidence/automations-loading.webp) · [Automations 503](evidence/automations-503.webp)

**Sign-in and member portal**

[Sign-in](evidence/login1440.webp) · [Phone sign-in](evidence/login390.webp) · [Launcher](evidence/member1440.webp) · [Phone launcher](evidence/member390.webp) · [Games](evidence/memberclips1440.webp) · [Phone Games](evidence/memberclips390.webp) · [Phone Recent](evidence/memberrecent390.webp) · [Phone Replay](evidence/memberreplay390.webp)

**Gallery and WebKit spot checks**

[Dark gallery](evidence/1440d-components.webp) · [Table and dialogs](evidence/components-bottom.webp) · [WebKit phone menu](evidence/kit390expressions.webp) · [WebKit phone Events](evidence/kit390events.webp) · [WebKit phone Welcome](evidence/kit390welcome.webp) · [WebKit All search](evidence/kit1440all.webp)

## Accessibility triage

axe-core 4.14.1 ran the WCAG A and AA tags through 2.2 in Chrome. Counts by rule are **nodes** and can include repeated instances of one defect. Each cell shows the number returned for the rendered screen. “Review” counts unresolved contrast nodes for desktop light. Multiple routes can reuse one control. The gallery defaults to dark on initial load, so the light column uses its explicit light run. The contrast algorithm often defers glass, gradients and imagery. Zero automated hits is not a pass.

| View | 1440 light | 1440 dark | 390 dark | Review |
|---|---|---|---|---:|
| Overview | label-content-name-mismatch × 4, scrollable-region-focusable × 1 | label-content-name-mismatch × 4, scrollable-region-focusable × 1 | label-content-name-mismatch × 3 | 108 |
| Activity | – | – | – | 89 |
| Analytics | aria-allowed-attr × 3, aria-required-children × 1 | aria-allowed-attr × 3, aria-required-children × 1 | aria-allowed-attr × 3, aria-required-children × 1 | 260 |
| Commands | label × 1 | label × 1 | label × 1 | 113 |
| Rules | label-content-name-mismatch × 2 | label-content-name-mismatch × 2 | label-content-name-mismatch × 2 | 47 |
| All | – | – | – | 79 |
| Moderation | label-content-name-mismatch × 3 | label-content-name-mismatch × 3 | label-content-name-mismatch × 3 | 61 |
| Welcome Flow | label-content-name-mismatch × 5 | label-content-name-mismatch × 5 | label-content-name-mismatch × 5 | 54 |
| Events | – | – | – | 45 |
| Announcer | label-content-name-mismatch × 2 | label-content-name-mismatch × 2 | label-content-name-mismatch × 2 | 42 |
| Expressions | – | – | – | 88 |
| Game Tracker | label-content-name-mismatch × 4, label × 5 | label-content-name-mismatch × 4, label × 5 | label-content-name-mismatch × 4, label × 5 | 100 |
| Patchy | label-content-name-mismatch × 4, label × 1 | label-content-name-mismatch × 4, label × 1 | label-content-name-mismatch × 4, label × 1 | 49 |
| Sweep | label-content-name-mismatch × 2 | label-content-name-mismatch × 2 | label-content-name-mismatch × 2 | 83 |
| Lookup | label-content-name-mismatch × 2, label × 2 | label-content-name-mismatch × 2, label × 2 | label-content-name-mismatch × 2, label × 2 | 41 |
| Recordings | aria-allowed-attr × 2, aria-required-children × 1 | aria-allowed-attr × 2, aria-required-children × 1 | aria-allowed-attr × 2, aria-required-children × 1 | 105 |
| Rewind | label × 4 | label × 4 | label × 4 | 183 |
| SwiftMesh | color-contrast × 6 | color-contrast × 3 | color-contrast × 3 | 86 |
| Settings | label × 15 | label × 15 | label × 15 | 132 |
| Preferences | select-name × 1 | select-name × 1 | select-name × 1 | 62 |
| Standby | – | – | – | 12 |
| Gallery | aria-allowed-attr × 12, aria-required-children × 4 | aria-allowed-attr × 12, aria-required-children × 4 | aria-allowed-attr × 12, aria-required-children × 4 | 115 |

### Name and label repair list

Desktop light, scoped to the open overlay for editor rows. Each selector identifies one returned node. Use the rendered row text for a name and associate longer explanations separately. Verify repeated controls by item name.

- **Commands** (1) `#cmdMaster`
- **Game Tracker** (5) `#gtDaily`, `#gtSessions`, `#gtClubSync`, `#gtClubLeaderboard`, `#gtRecap`
- **Patchy** (1) `#patchyMonitoring`
- **Lookup** (2) `#wikiEnabled`, `#wikiAnswers`
- **Rewind** (4) `#rwDropMonthly`, `#rwDropYearly`, `#rwDropDMs`, `#rwDropActiveOnly`
- **Settings** (15) `#setAutoStart`, `#setCmdEnabled`, `#setAllowDMs`, `#setAIMentions`, `#setAIDMs`, `#setAIActivity`, `#setSwiftMinerEnabled`, `#setMemberAccess`, `#opAlert-discordDisconnected`, `#opAlert-nodeOffline`, `#opAlert-recordingsUnreachable`, `#opAlert-errorBurst`, `#opAlert-roleChanges`, `#updAuto`, `#updUnattended`
- **Preferences** (1) `#prefsStartPage`
- **Announcer editor** (3) `#acPreferredVoice`, `#acConnectionMode`, `#acConnectionMinutes`
- **Automations editor** (11) `#autoName`, `#autoEnabled`, `input[data-embed-toggle=""]`, `#autoCooldown`, `#autoTrigger`, `select[data-condition-logic=""]`, `select[data-condition-add=""]`, `.auto-step-kind`, `select[data-field="sendTarget"]`, `#autoFailure`, `#autoCooldownScope`
- **Events editor** (19) `#autoName`, `input[data-embed-toggle=""]`, `textarea[data-embed-field="title"]`, `textarea[data-embed-field="description"]`, `textarea[data-embed-field="imageURL"]`, `textarea[data-embed-field="thumbnailURL"]`, `textarea[data-embed-field="footer"]`, `input[max="16777215"]`, `#autoCooldown`, `#autoTrigger`, `#autoEventGuild`, `#autoEventID`, `#autoEventTiming`, `select[data-condition-logic=""]`, `select[data-condition-add=""]`, `.auto-step-kind`, `select[data-field="sendTarget"]`, `#autoFailure`, `#autoCooldownScope`
- **Patchy editor** (3) `#peInterval`, `#peSource`, `#peServer`
- **Sweep editor** (5) `#seInterval`, `#seMax`, `#seMinAge`, `#seGuild`, `.se-task-kind`
- **Welcome editor** (1) `#wfMinAge`
