# Floating Exclusion Implementation Plan

> **For agentic workers:** Use superpowers:executing-plans. Track each task below; user explicitly approved build, test, and installation.

**Goal:** Reserve the exact visible floating-window footprint, leave the floater untouched, and adapt current-stage documents within Stage Manager usable bounds.

**Architecture:** Pure obstacle-aware free-rectangle planner; a settled floating-frame watcher triggers current-stage reflow; the shared motion boundary prevents other layout paths from covering floaters. Infeasible plans perform no writes and display “Not enough space.”

**Tech Stack:** Existing Swift/AppKit, Accessibility, Quartz window metadata; no dependencies or new permissions.

**Spec:** Approved chat: floater never moves/resizes; preserve other windows' relative positions; wait until dragging stops; active stage only; no minimizing on failure; leave unchanged and show Not enough space.

## Global Constraints
- Preserve dirty existing changes and signing identity. Do not reset Accessibility.
- Screen inputs already exclude Dock/menu bar/Stage Manager; obstacle clipping cannot expand them.
- No mutations to floating windows, background stages, or documents during tests outside the disposable fixture.
- Native min/max limits respected. No writes before a complete feasible plan exists.

## Review Focus
- Floater crossing display/usable-area boundary, or disappearing during stage switch.
- Mouse held still mid-drag: no reflow before release.
- Impossible native limits: unchanged document frames and visible notice.
- Motion constraint recovery must not reintroduce overlap.
- Stable geometry and focus changes must not cause repeated layouts.

### Task 1: Pure planner
- [ ] RED tests in FloatingExclusionPlannerTests: right-side square, central obstacle, multiple obstacles, display clipping, min/max rejection, stable relative ordering.
- [ ] Implement FloatingExclusionPlanner.frames(current:minimumSizes:maximumSizes:obstacles:screen:gap:) -> [CGRect]?; disjoint free rectangles, bounded assignment search, existing spatial planner within regions.
- [ ] GREEN planner tests and full suite.

### Task 2: Collection, settled watcher, motion safety
- [ ] RED tests in FloatingReflowWatcherTests: settle, held drag, focus-only change, disappearance, and affected current-stage screens.
- [ ] Implement FloatingWindowCollector (visible regular-app panels only), FloatingReflowWatcher (0.35s settle, no drag writes), and nonactivating LayoutNotice.
- [ ] Extend LayoutMotion.apply with optional avoiding rectangles; default collection excludes explicitly moved windows. Validate before writes and retain exclusions during recovery.
- [ ] Connect runtime start/stop; reflow only resolved current-stage standard windows. Preserve infeasible original frames and notify once per settled change.
- [ ] GREEN watcher and boundary tests.

### Task 3: Live verification and install
- [ ] Disposable floating fixture: adapt document around panel, panel unchanged, impossible fit unchanged, return false and notice callback.
- [ ] Full release suite; separate review; diff check.
- [ ] Increment build, install with existing signature, restart, verify installed bytes and startup trust.

## Execution ledger
Ruling: reuse current codex feature checkout; earlier authorized changes are uncommitted and must not be discarded/copied selectively. No commit/publish in this task.
Ruling: user already approved the complete behavior and immediate execution; no additional planning checkpoint.

Task 1: complete — seven planner tests RED (8 assertions) to GREEN; first integrated release suite 254 tests / 20 skipped / zero failures. Added later coverage for focus permutation, six documents, and clipped display boundaries.
Task 2: complete — settling gate RED (8 assertions) to GREEN; motion preflight rejection RED to GREEN. Visible-panel collection caches only resolved metadata and keeps floats out of the document set. Watcher retains old/new affected display footprints without an unbounded drag history.
Task 3: live fixture passed — documentAvoids=true, floaterUnchanged=true, usableScreen=true, noFitAtomic=true, noticeVisible=true. Final review and final full suite in progress; installed watcher paused to protect real user windows during fixture tests.

Final review: Pascal (read-only independent reviewer) identified small-panel exclusion, partial resolution, unverified native rollback, and side-swapped fits as Important. Each was reproduced: narrow native panel and unresolved document live tests failed; fixed-size reversed placement test failed; rollback status/geometry unit tests failed. Fix pass addresses all four; hidden native minimum fixture verifies final original geometry and unchanged panel.
Ruling: native apps may hide their true limits until a write. Known infeasible geometry is rejected before writes; unknown clamping may briefly attempt placement, then original geometry is restored and verified before the unchanged notice. If restoration itself fails, show Layout interrupted rather than claim unchanged. Cost: a hidden native limit can cause a brief attempted resize; no public AX guarantee eliminates it.
Ruling: performance regraded Important after measured 129 ms cold collection; known window classifications now persist until window identity/layer changes, unresolved reads back off 0.5s, and geometry-only stage changes receive a native-frame match check. Cost: an app changing only AX subrole without identity/layer change may require rediscovery.
Final tests before last stage guard: 266 tests, 19 skipped, zero failures. Live cold collection 136 ms and five-call warm average 1.61 ms on this desktop. Logs /tmp/relay-exclusion-shipping-full.log.
Deferred minor: one shared/throttled notice across displays; extended unresponsive-app stress testing; actual Quick Chat/Stage Manager manual switch signoff remains unavailable through blocked ChatGPT UI control. No claim that a physical swipe or ChatGPT's own Space behavior was changed.

Task 3: complete for build/test/install — final fresh suite 268 tests, 19 skipped, zero failures, including four live floating fixture cases. Stage thumbnail and native-frame mismatch tests RED→GREEN; cache policy RED→GREEN. Logs /tmp/relay-exclusion-release-gate.log and /tmp/relay-exclusion-install.log. Installed build 7, strict signature and previous designated requirement verified; installed/built executables compare byte-for-byte. SHA256 14a05043bd4cbf9ace148b32eb48d019904061200b3104b0dc8962b127b40b91. Backup archives/ReLay.app.bak-20261104-152729.
Restart blocker: desktop tool stalled for an extended period while opening Finder, so no subsequent UI launch was attempted. Final process check found no running ReLay; user must open the installed app from Applications. Accessibility was not reset or regranted. No publish or commit.
