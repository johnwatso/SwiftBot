# Announcer audio validation

## Playback policy

Speech remains 48 kHz stereo in 20 ms packets. Announcer measures both channels together in 20 ms windows. It ignores windows below −40 dBFS RMS when estimating speech level and applies one gain per read. The target is −20 dBFS active RMS. Gain stays between 0.5× and 2× except when additional attenuation is necessary to keep the sample peak at or below 0.92. Silence and nonfinite input are rejected. This does not reconstruct already clipped samples.

The default reliable profile requests 96 kbps, constrained VBR and in-band FEC with a 10% loss assumption. At the start of a read, a constrained UDP path lowers the target to 64 kbps. A normal path restores the profile. Low Data Mode is a bandwidth signal. Websocket acknowledgements and successful UDP writes cannot indicate how many media packets arrived.

Only the fake transport currently supplies receiver loss reports. The policy accepts a fresh window of 100–1,000 packets, rejects invalid counts, requests additional protection on lossy speech links and restores the base assumptions when reports are absent. Keep production loss reporting unavailable until a trusted source can bind reports to the current session and SSRC, reject stale or overlapping windows and authenticate the sender.

For future stereo content, choose `.music` at construction of the authorized playback service and feed PCM directly, outside the speech leveler. The music encoder uses the audio application, music signal, full bandwidth, 128 kbps (96 kbps constrained), complexity 10 and constrained VBR. This is an opt-in encoder profile. Announcer keeps its speech profile. No new music playback UI or concurrent Discord output owner is enabled.

Packet scheduling allows at most 2 ms catch-up against the prior dispatch. A packet completed at least 20 ms after its scheduled time resets the deadline to 20 ms after completion. The same policy covers the codec drain and the five Discord silence packets. The encoder reuses private scratch storage. Each asynchronous encryption/send operation owns its payload.

A departure temporarily gates all media, including trailing silence. An in-flight packet can wait up to one second for roster processing. A waiter wakes on cancellation, teardown, timeout or roster completion. Playback rechecks connection ownership and DAVE readiness. If a departure races native encryption, the pending ciphertext is discarded and a newly authorized attempt may encrypt the same Opus packet once. A timeout with a closed gate follows the existing bounded recovery path. This does not promise seamless playback across a failed connection or a lengthy rekey.

## Interpreting exported diagnostics

In **Voice Transport**, `payloadKbps` averages Opus payload bits over the encoded media duration, excluding encryption, UDP/RTP headers and fixed silence packets. `fecRequested` and `expectedLossPercent` are encoder settings. `reportedLossPercent=unavailable` means there was no usable receiver report. `latePackets` counts dispatch delays of at least 5 ms. `pacingResets` counts missed intervals. `rosterPauses` counts waits for participant removal. These are local measurements, not remote playout timing. `clippedInputSamples` counts input samples at or beyond full scale before leveling. `lastGain` is a linear multiplier. Metrics reset on a new connection.

## Local results on 2026-12-16

Xcode 27.0 on Apple silicon resolved the local Opus checkout and the libdave-swift candidate `941970ae`. All 133 selected Debug tests passed with the full endurance flag and native MLS helper. The standalone Opus Release suite passed 28 tests. Both standalone libdave-swift runtime MLS tests and the framework provenance check passed.

The initial run completed every read but observed 5,086 encoded packets and 15,088 RTP packets. The test injected departures during playback. Pausing midway through a read or its silence markers could cause the announcer to restart a batch. A targeted test holds roster processing open after packet three and verifies that no further packets leave until the gate clears and that the full read uses exactly seven packets.

After the fix the accelerated run completed 2,000 reads in 20 connection cycles with 20 simulated resumes, 66 roster waits, 210 pacing resets and a peak queue depth of 19. All 5,000 expected encoded frames and 10,000 fixed silence packets were accounted for. The Debug run took 51.2 seconds with 14.5 seconds of process CPU time. Mean encode time was 1.74 ms. Sampled process footprint grew from 35.6 to 37.7 MiB. These figures include the test host and system activity. The test checks local packet production, not remote delivery.

The listening samples compare the previous peak-only treatment with the new leveler on identical synthetic speech. The first voice was intentionally scaled to 40% before both paths to represent a quiet engine. Both paths use the same high-quality sample-rate conversion, Opus round trip and end padding. In this fixture the difference between the two voices fell from 4.8 to 0.5 dB RMS. A second pair matches overall RMS while preserving relative levels. No real user audio was used.

## Repeating the local checks

Use a temporary Xcode workspace with SwiftBot.xcodeproj and the sibling swiftbot-opus package as top-level references. Verify Xcode lists the local package path in the resolved package graph. Keep the normal project pin intact. The libdave-swift candidate and native external-sender helper must match [the local candidate](DAVE_REMEDIATION.md).

```sh
export TEST_RUNNER_DAVE_EXTERNAL_SENDER_HELPER="/absolute/path/to/dave_external_sender_helper"
export TEST_RUNNER_SWIFTBOT_AUDIO_ENDURANCE=1
xcodebuild -workspace "$AUDIO_WORKSPACE" -scheme SwiftBot -configuration Debug \
  -destination 'platform=macOS,arch=arm64' -disableAutomaticPackageResolution \
  -skipPackageUpdates -scmProvider system test \
  -only-testing:SwiftBotTests/VoicePlaybackServiceTests \
  -only-testing:SwiftBotTests/VoiceTTSSourceTests \
  -only-testing:SwiftBotTests/TextChannelAnnouncerTests \
  -only-testing:SwiftBotTests/VoiceAnnouncementServiceDrainTests \
  -only-testing:SwiftBotTests/VoiceTransportSecurityTests \
  -only-testing:SwiftBotTests/MeshFailoverTests \
  -only-testing:SwiftBotTests/MeshFailoverIntegrationTests
```

Confirm both native voice tests ran without skips. Search the log for `Audio endurance`. With the flag set, 20 fresh connections each process five bursts of 20 synthetic announcements. The short default uses two connections and one burst each. The test runs real Announcer queue management, PCM leveling, Opus and transport encryption with a fake gateway, in-memory UDP and virtual pacing. It varies synthetic pitch and duration, exercises participant churn, injects 85 ms stalls, interrupts and resumes each gateway, revokes and regrants output ownership, and checks teardown. The footprint samples are process-wide at start, highest sampled burst and end. CPU seconds are process-wide. A short accelerated test cannot establish a leak-free multi-day lifetime.

The separate MLS tests require the native helper and exercise real encrypted packets with simulated Discord signaling. SwiftMesh tests run locally. The stress transport uses fixture-only negotiation without DAVE, so the two kinds of results should be reported separately.

Before production, verify the hosted independent rebuild, listen on a second Discord client, switch voices and test real Wi-Fi handoff, listener churn during a read, a quiet passage, clipped input, and an actual ownership transfer. Confirm the old node stops sending, the new node becomes the sole speaker, and no audio leaves before DAVE is ready.

## Optional Kokoro speech on macOS

In **SwiftBot → Settings → Speech**, choose **Download & Enable** on each Mac where you want to use Kokoro. The download is 103,394,124 bytes and the extracted pack takes about 111 MB. Allow space for both during installation. The pack is off by default. Downloading is a local operator action, never a result of a Discord message, browser request or SwiftMesh promotion.

In the WebUI, open **Announcer → Announcer voice** as an administrator. Choose a **Reading voice**, try **Preview**, then choose **Use voice**. SwiftBot uses this one selection for announcements, messages from all authors, channel chat and read-aloud threads. Channel settings still control which messages are read. Older channel and member voice choices are ignored. When you switch voices, a message already playing finishes normally. The next message uses the new voice, even if SwiftBot had already rendered it.

The existing Kokoro pack includes 28 English voices grouped by US and UK accent and gender. Choose one and expand **Advanced voice settings**. Pick a second voice under **Blend with** and adjust the **Blend** slider. The percentages update as you drag. Arrow keys change the mix by 10 percentage points, from 10% to 90%. **Speaking speed** ranges from 75% to 150% in steps of 5. A blend combines the two voices’ style vectors before synthesis.

Enter a **Custom voice** name and choose **Save voice** to keep the mix and speed in the shared admin library. Each combination has one name of up to 48 characters. Names are unique regardless of case. Saving a blend leaves the active selection alone. To switch, choose a name under **Reading voice → Custom voices** and select **Use voice**.

To edit a saved blend, select it and expand **Advanced voice settings**. Change either voice, ratio or speed, then choose **Update voice** and confirm. Updating the active blend changes playback immediately for subsequent messages. An inactive blend stays inactive. Type a different name to **Save copy** instead. Rename or remove a saved voice before changing the mix. Removing a name preserves the current sound. Cancelling the editor discards the draft selection and keeps completed library edits.

**Auto** uses the active Mac’s enabled Kokoro default or the usual English system voice. SwiftMesh shares the library. Each Mac keeps its own Announcer voice selection and voice pack. When the active voice is unavailable, SwiftBot uses a system voice and preserves the selection.

Switch off **Use Kokoro on this Mac** to keep the files, or confirm **Remove Voice Pack** to delete only `~/Library/Application Support/SwiftBot/Speech/Kokoro`. Other voices and channel configuration are preserved. Reopen Announcer in the WebUI to refresh the active Mac's available voices.

### Packaging and verification

The app embeds a SwiftBotSpeech XPC service linked to the [KokoroCoreML library](https://github.com/Jud/kokoro-coreml/tree/v0.11.2) and Swift BART G2P. This provides native English pronunciation and Core ML inference without an external daemon. The separate [model archive](https://github.com/Jud/kokoro-coreml/releases/tag/models-2026-03-23) is pinned by SHA-256 in KokoroPack. A staged installation checks the archive and required files before moving it into place. The service receives text over local XPC, produces 24 kHz mono samples, then SwiftBot converts them to its normal 48 kHz stereo format and applies the existing audio checks. A failed request can use the existing fallback voice. After a helper error or deadline, subsequent reads use system speech for one minute. The host keeps Kokoro loaded throughout a voice session, including quiet periods and recovery. After leaving voice, or when using previews alone, it releases the helper after two idle minutes.

The optional tests use temporary folders and isolated preferences. Supply the archive for real XPC synthesis or separately opt in to test the download over HTTPS. Neither test uses Discord.

```sh
export TEST_RUNNER_SWIFTBOT_KOKORO_ARCHIVE="/absolute/path/to/kokoro-models.tar.gz"
export TEST_RUNNER_SWIFTBOT_KOKORO_DOWNLOAD=1
# Optional, save local preview WAVs and Speech settings screenshots to an existing folder.
export TEST_RUNNER_SWIFTBOT_SPEECH_CAPTURE="/absolute/path/to/output"
# Optional, verify the same helper survives a quiet voice session.
export TEST_RUNNER_SWIFTBOT_KOKORO_IDLE_CHECK=1
xcodebuild -project SwiftBot.xcodeproj -scheme SwiftBot -configuration Debug \
  -destination 'platform=macOS,arch=arm64' test -only-testing:SwiftBotTests/KokoroSpeechTests
```

Before distributing, test a signed, notarized archive on a clean Mac. Check first load, browser preview, a voice switch across real Discord channels and failover to a Mac without the pack. Check that disabling the pack leaves configured voices intact and removing it never causes an automatic download.

### Custom voice checks on 2026-12-17

The AdminPreview workflows cover old channel and member settings, switching the single voice, updating the active blend, editing an inactive blend, saving a copy, refused saves, private previews and missing assets. Native tests exercise different authors, bot announcements, changing the voice during prefetch, persistence, permissions and synthesis. Live Discord playback and physical failover still need release checks.

### Kokoro idle check on 2026-12-17

The 2.2 logs showed four reads taking 6–7 seconds from render start to send after long gaps. In a separate local XPC test, keeping only the host connection open still allowed macOS to exit the helper. Rendering “Hello.” with `bm_george` after 125 seconds of silence took 11.30 seconds and started another process. With a transaction scoped to the exported service, the same process handled the next render in 0.27 seconds. These are single measurements on the development Mac and exclude Discord delivery. The test also checks release after leaving and cancellation of that release on rejoin.

### Kokoro results on 2026-12-16

Xcode 27 on M1, Debug, with KokoroCoreML 0.11.2, swiftbot-opus 0.2.1 and libdave-swift 941970ae. All 156 selected tests passed, including six Kokoro cases. An injected disable during synthesis initially triggered a main-actor assertion on the XPC error queue. Marking the callbacks explicitly Sendable and handling replies on the main actor fixed the crash on the same test. The real archive download, cancellation, temporary installation, settings persistence, removal and seven voices were exercised using isolated local preferences. The existing Apple accessibility runtime warning about unsafeForcedSync was also present in the earlier baseline. No test failure was attributed to it.

The separate simulated Announcer run delivered 5,000 encoded and 10,000 silence packets across 2,000 reads and 20 resumptions. That stress test uses synthetic renders. It does not benchmark Kokoro throughput. The local admin fixture passed 192 browser tests and 18 contract tests, including retention of unavailable voice IDs and refused-save recovery. The local Debug signature and third-party notices verified. No live Discord, physical listening, notarized release or second-Mac testing was performed.

## Voice previews in the WebUI

In **Announcer**, open **Announcer voice** and select a **Reading voice**. Type a short phrase in **Preview text** and press Enter or **Preview**. Leave the field blank to hear the standard sample sentence. Playback stops when you edit the phrase or change the voice. The phrase stays in the open editor so you can compare voices. Closing the editor discards it.

The browser sends the phrase to the active Mac for synthesis. SwiftBot plays the result in that browser only. It does not save the phrase in settings, log its contents, or send it into Discord. No Discord connection is needed. **Test** remains the separate action that speaks into a connected Discord channel.

The admin-only POST at `/api/announcer/voice-preview` requires a valid CSRF token. The body accepts `voiceID` and optional single-line `text` (120 UTF-16 code units, matching HTML maxlength). An empty selection from an older client resolves the active voice. When previewing Auto, the browser sends an empty `voiceID` and `scope` set to `automatic` to hear the automatic selection before saving. Unavailable voices cannot silently substitute another voice. The response is an uncached, in-memory 48 kHz stereo PCM16 WAV with a 15-second limit. A single preview can render at a time. Stopping cancels browser playback and ignores late responses. A Mac already synthesizing a sample may finish that bounded request before accepting another.

Use the AdminPreview fixture for browser controls and draft retention. It returns a synthetic tone. Native tests exercise the real system speech HTTP response and the Kokoro renderer with the optional model archive. No real Discord audio or user-provided text is needed.

On 17 December 2026, all 80 selected native tests passed on Apple Silicon. Both Apple and Kokoro produced shorter WAVs for “Hello.” than for the default sample. The system audio service logged connection invalidations during the run. Both renderers returned audio successfully. All 18 WebUI unit tests and 202 browser checks passed. A focused 28-capture visual comparison covered Announcer, Welcome, Lookup and the gallery after the full capture run timed out on unrelated routes. No live Discord or Piper playback was tested.

On 16 December 2026, all 105 selected native tests passed on Apple Silicon with Xcode 27 in an isolated checkout that excluded concurrent AI edits. Four focused tests also passed against the shared checkout in a separate Xcode build directory. They checked bundled WebUI resources, access control, real Apple speech over HTTP and Kokoro speech through the embedded service. All 18 WebUI unit checks passed. The full browser run passed 191 of 194 tests. Three page loads timed out, then passed in a focused run of 15 checks covering Chromium and WebKit. The browser fixture exercised playback, cancellation, late responses and draft retention with synthetic audio. Live Discord and Piper playback were not tested in this pass.
