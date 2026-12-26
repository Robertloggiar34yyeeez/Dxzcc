# AGENTS.md — QuickTick / STEAMNX2

**Build 90 — Studio Lightning imports, Anima Turbo 1.2 and Generated downloads.**

**Living engineering handoff.** Read this file before touching the repository. The actual remote source, checked-out commit, and GitHub Actions records override any stale status below. This file must change alongside every feature/fix and whenever new build or regression evidence is discovered.

## 1. Product and priorities

QuickTick is a native, privacy-conscious iPhone/iPad media discovery, playback and offline library app. It connects to user-selected media sources, provides a personalized For You feed and fullscreen viewing, and lets people organize their own accessible media, likes, downloads and recommendations. The optional Create tab runs supported image workflows locally. Wrapped gives users a private, visual recap of their own likes with transparent, evidence-based taste insights.

The user's priorities are native playback, fast first paint, responsive scrolling, reliable offline files, accessible controls and a cinematic interface that maximizes media area. Changes should be incremental, measurable and compatible with existing saved data. Respect authorization, provider access rules, privacy, content rights and the user's explicit filters. Never commit private media, credentials, session tokens, signing material, personal recommendation exports, or MEGA keys/share fragments. Use synthetic test fixtures.


### Recommendation quality and visual recognition — highest-priority workstream

- Treat personalized recommendation relevance, rapid adaptation and provider isolation as first-class product requirements alongside native playback and responsiveness. Each provider must have independent learned preferences, short-term session feedback, retrieval/ranking context and evaluation; never silently transfer learned tastes between providers. Preserve explicit interests, exclusions and filters above inferred preferences.
- Aim for immediate, bounded updates from deliberate feedback (like/unlike, replay, completion and explicit dislike) to the next unseen candidates in the same provider, without waiting for background model inference. Separate durable tastes from temporary session intent; avoid treating one passive skip as a lasting dislike. Keep already-visible items stable and preserve diversity, cold-start behavior and playback performance.
- **Current visual stack (source inspected at build 76; device/model availability and accuracy not yet verified):** Apple Vision image feature prints and image classification for general visual similarity and scene/object observations; optional MobileCLIP2-S0 then MobileCLIP-S0 Core ML image encoders when installed and eligible, otherwise Vision; bundled WD Tagger v3 for its supported illustration domain, subject to resource availability and routing. Visual analysis uses bounded sampled video frames where eligible; poster-only evidence is not motion recognition. BGE Micro is a text/metadata semantic encoder, not an image recognizer. JoyTag/RAM++ tooling and the Facet-inspired pairwise ranker are experiments, not established live model replacements.
- **Continuously improve, but verify:** inspect `VisualAppearanceEncoder.swift`, `MobileCLIPRealLifeEncoder.swift`, `WDAnimeTagger.swift`, `VisualAnalysisService.swift`, `VisualPreferences.swift`, `SemanticRecommender.swift`, `RecommendationEngine.swift` and `RECOMMENDER-DESIGN.md` before changes. Benchmark alternative model versions and confidence-aware routing on general, non-explicit synthetic or consented fixtures. Compare against current metadata-only and visual baselines, track false positives and abstentions, keep embedding spaces/versioned caches separate, and retain a safe fallback. Do not infer sensitive identity, upload personal media or make claims of recognition accuracy from model names alone.
- **Acceptance checks:** measure feedback-to-unseen-tail latency, per-provider Recall@20/NDCG@10, cross-provider leakage, exclusion leakage, diversity, recognition precision/recall on held-out fixtures, first-frame time, scrolling, inference latency, memory and thermal impact. Add regression tests for provider switching, conflicting preferences, immediate feedback, model unavailability and cache migration. Keep inference local, deferred and bounded; no model loading or network image fetches on the ranking/scrolling path. Make measurable improvements rather than unverified claims.


## 2. Start here — active development

Build 90 targets PR #51 on feat/quicktick-build85-local-onlybops. Build 89 source 42d4456, #969 / 51956946406 job 160641311634 observed archiving for iPhone, artifact and attempt number unverified. See latest entry below.

Build 86 on PR #51 supersedes the historical table below. Parent d2eb4fa, run 51788514302 observed in progress. See latest entry.

<!-- BEGIN LIVE STATUS -->
**Snapshot: 25 December 2026 (Europe/Berlin), checked against GitHub.**

Build 87 source `bd938d0b1879cb45dd7953342b39112c283a49c0` on PR #51, [workflow #967 / 51815083870 attempt 1](https://github.com/Robertloggiar34yyeeez/Dxzcc/actions/runs/51815083870), [job 160188795037](https://github.com/Robertloggiar34yyeeez/Dxzcc/actions/runs/51815083870/job/160188795037): archive, package and IPA upload passed (26–28); step 29 simulator compilation in progress at inspection. [Unsigned IPA 17861703215](https://github.com/Robertloggiar34yyeeez/Dxzcc/actions/runs/51815083870/artifacts/17861703215) listed, unexpired. No test or device pass verified. Build 87 later completed with failure at step 29 (Compile native app and simulator tests); compiler diagnostic not yet retrieved. Build 88 is based on this exact head.

| Item | Current value |
|---|---|
| Repo | [Robertloggiar34yyeeez/Dxzcc](https://github.com/Robertloggiar34yyeeez/Dxzcc) |
| Active branch | feat/quicktick-build85-local-onlybops stacked on #50 at 85c7ec793ee280ae28924b1470269cb6aa4b734d |
| Build 84 CI | [#964](https://github.com/Robertloggiar34yyeeez/Dxzcc/actions/runs/51788140690), attempt unknown, resolving packages at step 24, no artifacts yet. |
| Build 83 CI | #963 / 51782066232, attempt unknown, IPA uploaded, step 29 compiling simulator tests. |
| Build 82 CI | #962 / 51780997723, step 24 resolving packages, attempt unknown, no artifacts at inspection. |
| Build 82 branch | `feat/quicktick-build82-onlybops` stacked on #47 at dba4ff9156f4e19ae9c519550129c15f589bca28 |
| Parent CI | #961 / 51772445340, job 160052806993, step 31 running, IPA 17845425089 available. Attempt unknown. |
| Build 81 branch | `feat/quicktick-build80-archive-pager` |
| Build 81 PR | [#47](https://github.com/Robertloggiar34yyeeez/Dxzcc/pull/47), open, unmerged |
| Build 81 source | `59856fab86a67045a8ae896c97b1b03e2c41678e` |
| Build 80 source | [1b3a36c](https://github.com/Robertloggiar34yyeeez/Dxzcc/commit/1b3a36c1c0b798e4c6fa8d44fe16d132eee4d09c) |
| Native iOS | [#960 / 51759274264](https://github.com/Robertloggiar34yyeeez/Dxzcc/actions/runs/51759274264), Build 80 job 160010429105 failed in iPhone tests. IPA 17839203573 uploaded. Log 17841724628 shows five passing Coomer tests and failures in immersive snapping, download actions, hiding AI and edge navigation. Native results 17842308850. |
| Parent pull request | [#46](https://github.com/Robertloggiar34yyeeez/Dxzcc/pull/46), open, unmerged |
| PR base | `feat/quicktick-build62-mega-gallery` |
| Parent app-source commit | [b5575cb](https://github.com/Robertloggiar34yyeeez/Dxzcc/commit/b5575cbbcee1b5a33e83c98bbc438180fc004699) |
| Version / build | 1.4 / 83 (verified in `project.yml` and both app project configurations) |
| Parent native iOS workflow | [#959 / 51752654774](https://github.com/Robertloggiar34yyeeez/Dxzcc/actions/runs/51752654774), attempt 1, [ios · 159988904692](https://github.com/Robertloggiar34yyeeez/Dxzcc/actions/runs/51752654774/job/159988904692). Swift/project validation (6) and package resolution (24) passed. Archive, packaging, IPA upload, simulator compilation and unit gate passed (26–30). First failure at iPhone step 31. iPad (33) and screenshot export (34) passed. [Unsigned IPA](https://github.com/Robertloggiar34yyeeez/Dxzcc/actions/runs/51752654774/artifacts/17837147711) listed, unexpired. |
| Runner / toolchain | Apple Silicon `macos-15`, Xcode 26.3 (workflow also allows `macos-26`) |
| Build 77 job | [ios · 159631887019](https://github.com/Robertloggiar34yyeeez/Dxzcc/actions/runs/51643318095/job/159631887019), attempt 1 |
| Build 77 last observed gate / first failure | Archive, packaging, IPA upload and simulator test compilation passed (26–29). First failure at step 30 (`Native unit tests gate`) on 24 Dec 2026 at 19:18:37 UTC. iPhone tests cancelled (31), iPad skipped (33). Run cancelled. |
| Build 77 evidence | [QuickTick-1.4-unsigned-IPA](https://github.com/Robertloggiar34yyeeez/Dxzcc/actions/runs/51643318095/artifacts/17793541880), [native-test-results](https://github.com/Robertloggiar34yyeeez/Dxzcc/actions/runs/51643318095/artifacts/17799354260) and [iphone-test-log](https://github.com/Robertloggiar34yyeeez/Dxzcc/actions/runs/51643318095/artifacts/17800347253) listed, unexpired. Unit log retrieved from native-test-results. See Build 79. Screenshots and device validation pending. |
| Last earlier observed IPA | [#951](https://github.com/Robertloggiar34yyeeez/Dxzcc/actions/runs/51573373629) had an unsigned IPA artifact, but unit and iPhone UI test gates failed |

Recent runs (numbers are workflow run numbers, not app builds):

- 25 Dec 2026 · `b5575cb` · [#959 attempt 1](https://github.com/Robertloggiar34yyeeez/Dxzcc/actions/runs/51752654774/attempts/1) passed steps 26–30, including the unit gate that failed on #957. Run and job failed first at step 31 (Build and test native iOS app). iPad and screenshot export passed. Job log unavailable here. IPA, iPhone log and native results verified by metadata only. Identify the failing test or launch error before changing code, confirm iOS 26 runtime and review screenshots and device behavior.

| Build / run | Observed outcome |
|---|---|
| 78 / [#958](https://github.com/Robertloggiar34yyeeez/Dxzcc/actions/runs/51665993246) | Attempt 1 failed. Only job cancelled, no steps or artifacts listed. |
| 77 / [#957](https://github.com/Robertloggiar34yyeeez/Dxzcc/actions/runs/51643318095) | Attempt 1 failed the unit gate after successful compilation and IPA upload. Run cancelled during iPhone testing. |
| 76 / [#956](https://github.com/Robertloggiar34yyeeez/Dxzcc/actions/runs/51614275533) | Attempt 1 cancelled after unit failure. [Unsigned IPA](https://github.com/Robertloggiar34yyeeez/Dxzcc/actions/runs/51614275533/artifacts/17781049541) listed. See incident below. |
| 75 / [#955](https://github.com/Robertloggiar34yyeeez/Dxzcc/actions/runs/51613426279) | Cancelled; no steps returned. |
| 74 / [#954](https://github.com/Robertloggiar34yyeeez/Dxzcc/actions/runs/51612897394) | Cancelled; no steps returned. |
| 73 / [#953](https://github.com/Robertloggiar34yyeeez/Dxzcc/actions/runs/51599274264) | Run failure, iOS job cancelled; no steps returned. |
| 72 / [#952](https://github.com/Robertloggiar34yyeeez/Dxzcc/actions/runs/51594231169) | Run failure, iOS job cancelled; no steps returned. |
| [#951](https://github.com/Robertloggiar34yyeeez/Dxzcc/actions/runs/51573373629) | Native unit and iPhone UI gates failed. Log download was unavailable on this check; test artifacts still existed at check time. |

Confirm archive, IPA upload and simulator compilation (26–29). Check simulator runtime and launch on Build 79, then verify all unit and UI gates. #957 native-test-results (17799354260) confirms dyld aborted before XCTest on iOS 18.5 because /usr/lib/swift/libswiftWebKit.dylib was missing. #958 had no recorded steps.

Historical README badges and GITHUB-BUILD-STATUS.md are older snapshots. Do not infer current build or branch from them. A docs-only commit may be newer than the app-source commit above; verify its diff and identify the source actually tested by CI.
<!-- END LIVE STATUS -->

Live links: [Actions](https://github.com/Robertloggiar34yyeeez/Dxzcc/actions), [iOS builds](https://github.com/Robertloggiar34yyeeez/Dxzcc/actions/workflows/ios.yml), [PR #46](https://github.com/Robertloggiar34yyeeez/Dxzcc/pull/46).

### Before any edit

1. Obtain the live PR/branch head and base, latest relevant workflow runs, job steps and artifact metadata. For a fresh clone, fetch the active branch and check out that actual head; the default branch is behind this stack.
2. Read this file and any closer AGENTS.md, then inspect the current code and tests for the affected subsystem. Resolve discrepancies before implementing.
3. Use the remote tree as the base. Some agent workspaces contain only a handoff or partial snapshot. Never upload a complete tree assembled from an incomplete workspace. Use an atomic commit with the observed parent and non-forced expected-head update; on a changed head, fetch again and reconcile.
4. Follow the user's stacked PR workflow. Normal authorized changes can be pushed to the active branch; do not merge without explicit authorization. No force-push or rewriting published history.
5. Prefer focused changes. Preserve unrelated prior fixes. Check the active workflow before starting a new run, because new app commits can cancel an existing run for this branch.

## 3. Repository map

Native app: `ios-starter/QuicktickNative/`. Swift 6, SwiftUI/UIKit, AVFoundation, Core ML, iOS 17+. No website UI replacement.

| Area | Key paths (relative to native app) |
|---|---|
| App shell, navigation, dock and weekly Wrapped trigger | `Views/RootView.swift`, `Views/AppTheme.swift`, `Views/SupportingViews.swift` |
| Feed state, filters, favorites, pagination | `Stores/AppStore.swift`, `Views/HomeFeedView.swift`, `Views/NativeSearchBar.swift`, `Models/FeedPresentation.swift` |
| Fullscreen/inline media, gestures | `Views/ImmersiveFeedView.swift`, `Views/PostCardView.swift`, `Views/NativePlayerSurface.swift`, `Services/PlayerPool.swift`, `Services/FeedPerformance.swift` |
| Media resolution and images | `Services/MediaResolver.swift`, `Services/MediaImagePipeline.swift`, `Models/Post.swift`, `Views/AnimatedGIFSurface.swift` |
| Provider routing and metadata | `Models/Provider.swift`, `Services/QuicktickAPIClient.swift`, `Services/NativeProviderAPI.swift`, `Services/QueryParser.swift` |
| Folder media and local imports | `Views/MegaGalleryView.swift`, `Views/DownloadsFeedView.swift`, `Services/DownloadManager.swift`, `Models/DownloadRecord.swift`, sibling `MegaRuntime/` |
| Background audio | `Services/BackgroundAudioPlayer.swift`, `Views/FloatingPiPView.swift` |
| Taste/ranking | `Services/RecommendationEngine.swift`, `Services/SemanticRecommender.swift`, `Services/VisualPreferences.swift`, `Services/VisualAnalysisService.swift`, `Services/TasteConcepts.swift` |
| Local settings/state and optional sync | `Services/LocalStateStore.swift`, `Services/KeychainStore.swift`, `Services/QuicktickSyncService.swift`, `Services/QuicktickSyncCrypto.swift`, `Views/SettingsView.swift` |
| Image Studio | `Views/ImageStudioView.swift`, `Services/LocalImageStudio.swift`, `Services/DrawThingsAnimaBridge.swift`, sibling `MirageRuntime/` |
| Wrapped | `TasteWrappedView` and `TasteWrappedSummary` in `Views/SupportingViews.swift`; favorites and weekly metadata from `Stores/AppStore.swift`; manual entry in Settings and weekly cover in RootView |

Project configuration: `ios-starter/project.yml`, `ios-starter/QuicktickNative.xcodeproj/project.pbxproj`, and `ios-starter/Config/`. Tests: `ios-starter/QuicktickNativeTests/` and `ios-starter/QuicktickNativeUITests/NavigationTests.swift`. Read `ARCHITECTURE.md`, `ios-starter/RECOMMENDER-DESIGN.md`, `ios-starter/IMAGE_STUDIO.md`, `DOWNLOADS.md`, and `SYNC-COMPATIBILITY.md` for deeper context; verify historical assumptions against source.

## 4. Build and test

The canonical workflow is `.github/workflows/ios.yml` (Native iOS build and IPA). PR updates run CI on the feature branch; pushes to main and manual workflow dispatch are supported. The workflow uses Xcode 26.3 on an ARM64 macOS host, an architecture requirement for the pinned native frameworks. It prepares the MEGA SDK and model assets, validates Swift syntax and Xcode project, resolves SwiftPM dependencies, archives the device app, packages/verifies an unsigned IPA, compiles simulator tests, runs unit/iPhone/iPad tests, exports screenshots and log artifacts. Do not substitute Intel/Linux for the native gate.

On a compatible macOS development machine, use the committed Xcode project and exact workflow steps for reproducible builds. Example preflight from repository root:

```bash
git status --short
git diff --check
xcodebuild -version
test "$(uname -m)" = arm64
plutil -lint ios-starter/QuicktickNative.xcodeproj/project.pbxproj
find ios-starter/QuicktickNative -name '*.swift' -type f -print0 | xargs -0 xcrun swiftc -frontend -parse
```

These preflight checks do not replace compilation and XCTest. Follow the workflow to prepare required dependencies before an archive; preserve lock/pin versions unless specifically upgrading. For simulator tests, use an available simulator UDID and scheme `QuicktickNative`, with the workflow's explicit signing and SwiftPM settings. `scripts/package-archive-ipa.sh` produces the IPA from the real Xcode archive.

For an app change, keep CURRENT_PROJECT_VERSION in project.yml and both applicable project.pbxproj configurations in agreement; check the live version and increment for a new build. Do not increment for a documentation-only update. For user installation use the correct run's `QuickTick-1.4-unsigned-IPA` artifact; uploading an artifact before tests does not imply success. The IPA is unsigned. The retention workflow `keep-three-builds.yml` removes older artifacts, so confirm availability at time of download. Other artifacts: `iphone-test-log`, `native-test-results`.

Validation checklist:
- Swift syntax, compile, unit tests, UI tests, package validation and relevant targeted regression tests.
- Verify on a small iPhone, larger iPhone, and iPad / landscape where applicable; simulator coverage does not verify hardware memory, model resources or live network access.
- For performance changes, measure startup/first-frame time, memory, active players and request count versus a comparable previous build; do not claim a speedup from code changes alone.
- If Xcode or a device is absent locally, record which checks were actually run and defer the native checks to CI. Never fabricate a test pass.

## 5. Design and engineering invariants

- Keep navigation intuitive and controls within safe, hit-testable areas; test with dock, mini player, keyboard, portrait/landscape and larger Dynamic Type. Preserve transparent on-media overlays instead of occupying the viewing area.
- Keep the active player and nearby preparation bounded. Cancel obsolete work on swipes and tab/feed transitions, deduplicate requests, release inactive resources, use poster-first loading and avoid decoding/preparing a whole feed at once.
- Persist local state atomically and maintain stable media/creator identity. Search/filter state must stay consistent with the visible selection; explicit filters win over recommendations. Never silently expand an explicit query.
- Save complete, validated file bytes; preserve originals for still images; show accurate local video first-frame artwork when available. Never label preview, partial file or inaccessible stream as a finished download.
- Use provider-scoped credentials and authorized paths only. Keep availability failures honest. Do not bypass access controls, rights restrictions or transfer limits. Treat network/host/authorization issues separately from native UI issues.
- Recommendation inference should be local/idle/bounded, preserve visible ordering and honor user exclusions. Never infer sensitive identity or present a guess as a fact. Use observable, repeat-count-backed taste themes.
- Wrapped is an original cinematic editorial experience: full-bleed liked artwork, dark luxury palette, artwork-driven blur/color, large headings, slow zooms, crossfades, minimal controls, private reveal and a Reduce Motion path. Use actual available metadata and liked posts, retain clear period and evidence. Keep sample/mockup data separate from real likes; never expose private posts automatically or in public build artifacts.

## 6. Recent implementation record and unresolved verification

Build 81 on PR #47. Test typing user1 and pressing Return before predictions on both tabs. Only submit a unique creator route, retain exclusions, and clear previous posts on commit even if loading fails. Check ambiguous names, missing names, provider denial, changing text during lookup and pagination. Verify keyword mode rejects unrelated rows. Build 80 source and CI are recorded above.

| Build | Landed changes | Verification / next check |
|---|---|---|
| 72–73 | Adjacent poster warming, inactive-player release, selected-page-only folder gallery, cancellation on fast swipes, local still originals and first-frame video artwork, action reachability and search improvements. | Recheck swipe/vertical scroll, real authorized folder playback, offline complete files, first-frame generation, filters and memory. No global player/memory ceiling established. |
| 74 | Bulk Share/Delete occupy real layout above scrolling content; both visible, 44pt targets; selection toolbar conflict reduction, explicit delete cancellation and UI regression. Runner default switched to macOS 15. | Runs #954 and later #955 cancelled before recorded steps. Verify selection with dock/mini player, large Dynamic Type; share sheet and delete confirm/cancel. |
| 75 | Wrapped cover privacy, personalized count, up to five sampled likes, complete liked gallery, category rankings and recurring taste summary; canonical duplicates counted once per post. | Cancelled #955; check empty, one and many likes, weekly versus all-time behavior and accurate counts. |
| 78 | QuicktickAPIClient awaits Coomer directory for cold name searches. NativeProviderAPI uses user_id for null user. ImmersiveFeedView guards separate edge-back action and seek interaction. MegaGalleryView tracks buffer growth and extends remote buffering on waits. Version bumped in both project files. | [38a238b](https://github.com/Robertloggiar34yyeeez/Dxzcc/commit/38a238b4c1bbe4343506dd110824e3abbaf22267), [#958 / 51665993246](https://github.com/Robertloggiar34yyeeez/Dxzcc/actions/runs/51665993246) attempt 1 failed with a cancelled job and no recorded steps. Cause unknown. Added NativeProviderAPITests for cold submit and wrapped identity. Verify on iPhone with mixed creator results, edge gestures, secondary viewers and constrained network playback. |
| 77 | Secondary-viewer gesture scoping, MEGA buffering and wrapped creator response handling (files and device checks above). | [22e1071](https://github.com/Robertloggiar34yyeeez/Dxzcc/commit/22e10719924bfc5d4f26f636144dd0125e5881ee), [#957 / 51643318095](https://github.com/Robertloggiar34yyeeez/Dxzcc/actions/runs/51643318095) attempt 1. IPA uploaded and simulator tests compiled. Step 30 failed at 19:18:37 UTC on 24 Dec 2026. Step 31 and run cancelled, step 33 skipped. Test identity and cause unverified. Do not assume the same failure as #956. |
| 76 | Full-bleed Wrapped art, blurred extension, editorial counts/headings, crossfade/slow zoom, grain and translucent controls; Reduce Motion support (`Views/SupportingViews.swift`). | [#956](https://github.com/Robertloggiar34yyeeez/Dxzcc/actions/runs/51614275533) attempt 1, app source `a6b6deb`: as of 24 Dec 2026, archive/IPA package and upload, and native app/simulator-test compilation passed. Unsigned IPA metadata listed; unit gate failed at 16:24:30 UTC, iPhone gate cancelled, iPad skipped, screenshots unverified (see incident below). Current app navigation swipe/manual; autoplay preview shown in chat is illustrative and not committed app behavior. Validate text legibility, aspect ratios, accessibility and memory during recap. |

**Build 76 CI incident (24 Dec 2026, 16:24:30 UTC):** [source `a6b6deb`](https://github.com/Robertloggiar34yyeeez/Dxzcc/commit/a6b6deb3b9eaa10e9eeaa894bf79dcbaadaf3305), [#956 / 51614275533, attempt 1, job 159533957307](https://github.com/Robertloggiar34yyeeez/Dxzcc/actions/runs/51614275533/job/159533957307). Expected native unit gate pass; first failed step is 30 (`Native unit tests gate`), after successful archive/IPA upload and simulator test compilation. Job log retrieval previously failed. Step 31 cancelled, run cancelled, iPad skipped. Screenshot export step passed but contents unverified. [iPhone log](https://github.com/Robertloggiar34yyeeez/Dxzcc/actions/runs/51614275533/artifacts/17790624201), [native results](https://github.com/Robertloggiar34yyeeez/Dxzcc/actions/runs/51614275533/artifacts/17791257498) and unsigned IPA listed and unexpired by metadata only. Inspect results before corrective work. Test name, assertion and cause remain unknown. No retry or device validation performed.

Open issues from user reports or previous handoff (do not claim fixed without reproduction):
- Slow startup / too many concurrent video loads and crashes: compare measured first-frame, memory and active-player counts with earlier builds.
- Folder media startup and offline playback: verify authorized test folder, one selected page, vertical/horizontal gesture balance, and no leaked keys.
- Download preview accuracy and reachability: run on-device offline play/seek and share/delete tests, include still images, HLS or nonzero track starts where permitted.
- Artist search and filters: confirm exact creator identity and selection state, empty cache and error recovery using synthetic/authorized fixtures.
- Workflow #951 test failures: old handoff mentioned an Eporner candidate and adaptive landscape viewport failure; verify artifact diagnostics before attributing a root cause. Current job log retrieval unavailable; do not copy unverified hypotheses into the failure record as facts.
- Wrapped visual changes: no native visual verification yet.

## 7. Incident procedure

When a build fails, inspect the run's head SHA, run attempt, job status, runner allocation, first non-success step, relevant logs and artifacts. Distinguish:
- **No runner/queued/cancelled with no steps:** scheduling or cancellation, no evidence of a compiler error; check concurrency and runner availability. Retry only when appropriate and preserve stable ARM64/Xcode configuration.
- **Compiler/package/archive failure:** capture the first actionable error and exact file/line if available; fix the actual cause, add a targeted check and rerun.
- **Unit/UI test failure:** capture test names and assertions from the relevant log/xcresult; compare to user-facing regression. Do not weaken tests to make CI green.
- **IPA emitted but tests failed:** available unsigned binary is unverified; do not label it a successful tested build.
- **Live provider/device failure:** collect reproducible steps, authorized fixture, app version, offline/online context, expected and actual behavior. Do not log secrets or user content.

## 8. Mandatory living-document maintenance

**Every coding agent must update this repository-root AGENTS.md.** It is the handoff, not a static README.

- Before coding, refresh section 2 against the live branch and CI, including source SHA/run number/run ID/attempt, status, first failing gate or last verified gate and artifact availability.
- In the same app-code commit, update section 6 (or append one compact entry) with version, what changed, relevant paths, tests and outstanding checks. Update product/architecture sections when the scope changes. Do not duplicate old prose or claim success prematurely.
- After push, check the newly associated workflow and record its actual ID/link and observed result. On later success, cancellation or failure, refresh the status and incident details. If the agent cannot stay until completion, explicitly record pending work and where to resume.
- For a new incident add: UTC or local timestamp/timezone, build and source SHA, run/attempt/job URL, expected vs actual, first diagnostic, evidence availability, root cause confidence, corrective action, test and remaining validation. Keep historical records compact and accurate; do not erase unresolved issues.
- Only use `[skip ci]` on follow-up commits proven to modify documentation alone, so status-only writes do not unnecessarily cancel active build jobs or consume macOS capacity. This can leave required checks pending on the documentation head; before any final merge, obtain authorization and run the required checks for the intended merge commit. Never skip CI for code/config/dependency changes.
- For docs-only status maintenance preserve the last app-bearing commit SHA and its real run. Do not invent a new build number or workflow number. Never modify other files from a status-only job or force an update.
- If an external status check discovers a new run/failure, update only the verified status/history lines; skip the commit when nothing meaningful changed. Re-fetch before a write and stop on branch conflicts. If the active PR closes or moves, verify the new intended branch rather than guessing.
- Deliver a concise final report to the user with changed behavior, actual commit/run links, test status and what remains unverified.

### New entry template

```markdown
- Build NN / app source SHA / workflow #NNN (run ID, attempt):
  - Changed: ...
  - Files: ...
  - Checks actually run: ...
  - CI evidence / first failure: ...
  - Artifact and device verification: ...
  - Next: ...
```

### Build 79

SupportingViews, AppStore and ImmersiveFeedView fit foreground previews, mix stills with video posters and show session views separately from liked tag rankings. Up to 80 previewable views remain in memory until reset or exit. HomeFeedView, QuicktickAPIClient and NativeProviderAPI load archive details on expansion, include sibling images and alternate file arrays, and preserve Pawchive source-only posts. Added synthetic NativeProviderAPITests. CI selects the newest available iOS 26 simulator for each device class after #957. Check simulator boot, recap layout, filters and attachment selection on device. No local Xcode available.


- 25 Dec 2026 · `b5575cb` · [#959 attempt 1](https://github.com/Robertloggiar34yyeeez/Dxzcc/actions/runs/51752654774/attempts/1) reached archive after successful package resolution. No failed step observed. Verify IPA availability, iOS 26 launch, unit and both UI gates, then review screenshots and device behavior.

### Build 80

HomeFeedView groups visible Coomer and Pawchive images and videos in source order, preserving filters and separate audio. PostCardView centers Home media, uses a shared selection in inline and fullscreen pagers and mounts only the selected expanded player. NativeProviderAPITests covers mixed rows and singletons. Based on #46 a320ef0. No local Swift toolchain. Verify horizontal paging, zoom, returning to the same page, centered portrait media and vertical feed pagination on iPhone and iPad.

Coomer Search defaults to Creators only. Disable this toggle for general keyword searches. NativeSearchBar, NativeProviderAPI and AppStore preserve creator routes with extra terms, validate service and user on refresh and pagination, and prevent unrelated warm fallback. Added synthetic pagination and identity checks. Verify live directory availability and search results on device.

### Build 82
Home provider menu → OnlyBops opens a native SwiftUI screen. Public newest/trending and creator-order schemas from user. Folder responses unverified. Shorts uses videos from those lists, not site ranking. No web view, account requests or engagement writes. Separate from shared likes/downloads and recommendations. Test creator switching, preview labels, swipe playback and dismissal on device. Browser got 403. Synthetic OnlyBopsTests.

### Build 83
Erome search scans up to 24 album links in batches of three, recognizes lazy video sources and canonicalizes album URLs. Only settled active cards resolve previews automatically. Pornhub handles lazy posters, srcset, encoded definitions and malformed metadata. Five synthetic tests added. Verify device playback, real search results, swipe cancellation and thumbnail loads. No live provider validation yet.

### Build 84
HomeFeedView switches to a native OnlyBops catalog in place. Home's underlying provider remains selected for return. No shared likes, downloads or recommendation integration yet. Test pagination merging in NativeProviderAPITests and verify rapid swipes, creator changes, long names, dock clearance and playback on iPhone/iPad. No local Xcode or live playback verification.

### Build 85
HomeFeedView maps catalog entries to QuickTick Posts, uses local favorites and DownloadManager, and ranks unseen candidates by OnlyBops creator and format likes on catalog load. NativeProviderAPI accepts same-site HTTPS media routes without file extensions. Added synthetic ranking and identity tests. Check persistence, Downloads playback, preview handling and compact layouts on device. No OnlyBops engagement API. Provider enum filters remain separate.

## Build 86 · 25 December 2026

RootView reserves actual dock height on nonimmersive screens. DownloadsFeedView uses a bottom selection bar, numbered rows and deletion summary. HomeFeedView uses compact Rule34 topics, a reduced-motion aware loader and shared creator search field. Post persists preview status. DownloadManager resolves OnlyBops previews against the exact full catalog item, checks video payloads and uses MIME extensions. Static source and version checks only. Verify small phone, mini player, selection and offline files, live Rule34 connectivity and creator lookup on device. App source f6e317fbb88fbe5e1663d270284aa3e967586120. [iOS run 51798740641](https://github.com/Robertloggiar34yyeeez/Dxzcc/actions/runs/51798740641) pending at last check. No verified IPA yet.

## Build 87 · 25 December 2026

Build 86 source f6e317f, [job](https://github.com/Robertloggiar34yyeeez/Dxzcc/actions/runs/51798740641/job/160137472818) produced an unsigned IPA but steps 31 and 33 failed. Job log retrieval failed. Diagnose both simulator gates before release.

HomeFeedView uses themed tabs, a stationary action bar above the dock, cached thumbnails, a shorter swipe delay, looping video and local OnlyBops tag ranking with creator and format fallback. NativeSearchBar updates niche search. ImmersiveFeedView reserves retry and action space. SupportingViews plays muted video on revealed Wrapped pages. Added synthetic tag coverage in NativeProviderAPITests. Static checks only. Verify Swift 6 compilation, live tag availability, swipe frame timing, compact and landscape layouts, Wrapped transitions and both simulator gates in CI/on device.

## Build 88 · 25 December 2026

HomeFeedView restores the exact pre-Build-86 suggested-theme row rendering via the existing HomeArtworkChip: 182 × 210 pt cards, artwork, gradient, rounded corners and selection border, with the original placeholder for missing artwork. Existing topic data, filtering, ranking, See more and image caching are unchanged. Static comparison confirms the restored row matches the historical d2eb4fa implementation and the card component is unchanged; version fields agree at 88. No local Swift/Xcode available. Verify artwork availability, selected state, horizontal scrolling, missing-art fallback, and small-device rendering in CI/on device. App source `23f606516bd2ce46774dbac7958d60fd7c520752`. [Workflow #968 / 51821523284 attempt 1](https://github.com/Robertloggiar34yyeeez/Dxzcc/actions/runs/51821523284), [job 160209352559](https://github.com/Robertloggiar34yyeeez/Dxzcc/actions/runs/51821523284/job/160209352559), running: checkout and Xcode selection passed (steps 1–3), runner verification (4) in progress, no artifact yet. Verify the step 29 regression before release.


## Build 89 · 26 December 2026

Parent app source 23f6065, run #968 completed with failure first at simulator compilation step 29. Build 89 uses the actual PR #51 head aaa640f. ImageStudioView adds compact lazy catalog previews (only explicitly general-rated image metadata), model-family filtering at version level, matching-version download, catalog errors and improved render failure controls. LocalImageStudio makes the estimated peak advisory, retains a weight-loading floor and measured post-load allocation guard; optional post-render upscaling no longer increases inference preflight. DrawThings bridge converts LoRAs before creating the inference pipeline. Zero-strength LoRAs are omitted. Tests cover catalog version selection and near-estimate memory preflight. No Swift/Xcode available locally; CI and real-device peak memory, latency, preview metadata and catalog verification pending. Do not claim 6 GB model fits every device.

Build 89 app source `42d4456b2f7c3bf23c8f61ed4533ac6c98d372e1`; [workflow #969 / 51956946406](https://github.com/Robertloggiar34yyeeez/Dxzcc/actions/runs/51956946406) observed queued on 26 Dec 2026. No new artifact or test result verified.

Build 90 on PR #51 follows 44c28f9. Prior workflow #969 observed in progress. Direct CircleStone Labs HF checkpoint with streamed SHA256 verification, separate v12 conversion cache. Existing installs can upgrade explicitly. Lightning requires user-imported merged SDXL safetensors with both encoders and VAE. Select the exact family and distillation step count. SDXL tensor checks cannot prove training lineage. Family scoped adapters, Euler A trailing, CFG 1. Generated images use local Downloads and retain Codable settings independently of Studio. Test import/export/delete and preset identities in PersistenceTests. No local Xcode. Verify CI, conversion RAM, cancellation, both iPhone layouts and actual renders before release.

Build 90 source 11f52ddbe07fbdf40c48f70cc610c2e91237857b, [workflow #970](https://github.com/Robertloggiar34yyeeez/Dxzcc/actions/runs/51961022961), job 160654239197 in progress on 26 Dec 2026. All ten pushed files verified by readback. Build 89 job ended cancelled. Check #970 compilation, tests and IPA before installation. Device validation pending.
