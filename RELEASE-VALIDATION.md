# ReLay validation record

## Layout Library candidate — 2026-10-23

Installed at `/Applications/ReLay.app`, version 1.1.0 build 3. Executable SHA-256:
`0d9d6e49f55b3a0af8876331485740bdef52f28d7ec4f260ec598b9faf69741b`.
Strict signature verification, the existing installation's designated requirement,
and built/installed executable comparison passed. Accessibility was not reset.
Fresh installed startup has not yet been checked: ReLay remains stopped pending
an unlocked desktop for the final live run.

- Final standard suite: 196 tests, 18 opt-in skips, zero failures.
- New input regressions first failed, then passed: key-capable panel, accessibility
  card activation, preview-only workspace selection, slot removal, and Return not
  restoring a workspace while its text field is being edited.
- Native AppKit save-sheet / persisted-name reload / saved-card preview / explicit
  Restore / missing-fixture-app relaunch flow passed repeatedly. The temporary
  store and dedicated fixture app prevented personal window or workspace changes.
- The final combined live rerun was blocked before the save flow because fixture
  windows were unavailable. Read-only system diagnostics confirmed
  `IOConsoleLocked=Yes` and `CGSSessionScreenIsLocked=Yes`. It is not a passing
  final live gate. Computer viewing also failed with ScreenCaptureKit error -3811.
- One AppKit conflicting-constraints warning remains during the native save flow.
  Functional assertions passed, but its visible impact has not been inspected.
  Optional automatic card scrolling and an unsuccessful deferred-refresh experiment
  were removed. Do not claim this warning is fixed or visual polish is signed off.
- An independent read-only review found no important functional regressions.

Final logs: `/tmp/relay-library-offline-final.log`,
`/tmp/relay-library-offline-final-install.log`. Passing native-flow evidence:
`/tmp/relay-library-final-validation.log`. Locked-desktop failure evidence:
`/tmp/relay-library-release-gate.log`, `/tmp/relay-library-final-gate.log`.
Pre-Library rollback: `archives/ReLay.app.bak-20261023-122321`.
Latest intermediate backup: `archives/ReLay.app.bak-20261023-124555`.
These Library changes have not been pushed or published as a new GitHub release.

## Historical installed validation — 2026-10-22

Installed application: `/Applications/ReLay.app`

Executable SHA-256: `f67db0faf1ca2488d6e61fd513f815e852e1de627ca337ea85b7dcd459606a7d`

## Verified

- Release build and installation completed with `./build.sh --install`.
- Installed executable matches the signed build output byte-for-byte.
- Signature passes strict verification and the previous installation's designated requirement.
- The updated Applications-path launch logged Accessibility trusted, input capture started, and runtime active. No permission reset was performed. The preceding build also passed two consecutive trusted launches.
- Latest standard suite: 189 tests, 17 opt-in skips, zero failures.
- Extended-display gate: 11 tests, zero skips, zero failures, including missing-app named workspace restores on both physical displays.
- Installed inset-fix build launched at 23:18 UTC; startup confirmed Accessibility trusted, input capture started, window runtime started, and runtime active. Executable comparison and strict signature verification passed.
- Workspace/Library/Stage Manager geometry/sizing/browser live release gate: 31 tests, one real-app opt-in skip, zero failures. The prior Safari-specific 800-point reflow validation remains recorded below.
- Responsive WebKit fixture reached an 800-point viewport without horizontal overflow and received intermediate native resize events.
- New swipe cancellation has a live regression test; fixed-size windows and adaptive companion layouts have isolated coverage.
- Real Safari local-page validation reached an 800-point native window and viewport with an 800-point document, no horizontal overflow, and four intermediate resize events. Its original window frame was restored and only the created fixture tab was closed.
- Stage Manager now prefers rendered WindowServer thumbnail bounds over the oversized AX tracking region. The measured case reclaims approximately 70 points, leaving four points of boundary clearance plus four points of layout padding. Dock/menu-bar exclusions and AX/conservative fallback remain intact.
- Safari fixture is retained at `Tests/Fixtures/SafariResponsive.html`. Native activation and bounded readiness checks prevent background Stage Manager groups from invalidating live tests.
- Named workspaces reuse the backward-compatible `SavedLayout` model and `saved-layouts.json`; writes are atomic and failures are reported instead of retained as apparent successes.
- Restore launches missing apps through `NSWorkspace`, waits for distinct windows per slot, then fits the complete arrangement before placement. Missing windows, unavailable apps, cancellation, and rejected fits do not count as a successful restore.
- A real temporary app bundle was launched through the production launcher in `WorkspaceRestoreLiveTests`, resolved to two distinct windows, placed, and terminated without moving personal app windows.
- Library templates, recent layouts, saved-workspace availability, and occupied-slot previews use native size-aware fitting. Unknown saved-workspace readiness is labeled “Check fit”; known incompatible saved arrangements are hidden.
- Review fixes cover restore-operation identity, fresh assignment resolution, role consistency, sparse previews, count-based window readiness, and persistence failure.

## Rollback

Previous signed app retained at `archives/ReLay.app.bak-20261022-191816`. Quit ReLay before replacing the installed app with that preserved bundle; do not re-sign or reset Accessibility.

## Validation limits / separate follow-up

### Extended-display check — 2026-10-22

The top-edge regression is now reproduced and corrected using AppKit's native
document-window constraints, queried through a hidden never-ordered window on
the main thread. The external display measured a 30-point native top inset.
The corrected `(1874, 34, 800, 1042)` frame landed exactly, without clamping.

Fresh physical gate: 11 tests, zero skips, zero failures. All fitting templates
landed on the built-in 1710×1107 Retina display and the 1920×1080 AirPlay display.
A persisted named workspace restored distinct windows on both screens, launching
its missing fixture app once. No personal app windows were moved.
Two 800-point browser windows fit externally but not within the built-in usable
width, confirming display-specific fit filtering.

Fresh standard suite: 189 tests, 17 opt-in skips, zero failures. Broader live gate:
19 tests, one opt-in skip; all placement/Library/sizing/cancellation checks passed,
but the browser fixture missed intermediate resize events once. Two unchanged
isolated reruns passed with 5 and 7 events, respectively, and no horizontal overflow.
This intermittent rendering/timing result is recorded, not claimed fixed by the
display-inset change. Logs: `/tmp/relay-reconnected-displays.log`,
`/tmp/relay-final-standard.log`, `/tmp/relay-final-live.log`,
`/tmp/relay-reflow-repeat.log`, `/tmp/relay-reflow-confirm.log`.

Real Codex and Firefox frame placement/restoration previously passed with Stage Manager enabled. Safari validation covers the controlled responsive page, not arbitrary websites that impose their own content widths. Physical trackpad feel and other display configurations remain separate follow-ups. Workspaces save app assignments and layout, not documents, tabs, or macOS Space/Stage Manager group membership. The native Library menu-only UI could not be visually inspected in the final build because the computer-use tool timed out on the accessory app; source-level, unit, and isolated native-window restore checks passed.

The first release live run failed the browser fixture's five-second cold-start deadline. Only initial WebKit readiness now allows 30 seconds; viewport, overflow, intermediate-resize, and native-frame assertions remain unchanged. The subsequent complete live gate passed.
