# Four-window Accessibility smoke

The ordinary suite runs with `swift test -c release`. Live tests are opt-in.
The isolated grid smoke creates four windows in a temporary fixture process,
assigns four distinct windows from the same app, applies the grid through
`LayoutMotion`, and reads back every frame. The fixture process is terminated
when the test finishes. Existing user windows are not moved by the test.

To avoid the installed ReLay auto-tiling the temporary windows, quit ReLay
before running this smoke and reopen it afterwards:

```sh
swiftc Tests/Fixtures/FourWindowFixture.swift -o /tmp/relay-four-window-fixture
pkill -x ReLay
RELAY_LIVE_SMOKE=1 RELAY_GRID_FIXTURE_EXECUTABLE=/tmp/relay-four-window-fixture \
  swift test -c release --filter FourWindowLiveTests
open -a /Applications/ReLay.app
```

Accessibility must be granted to the test runner. The other live tests operate
on the actual desktop; do not enable all live tests when you only want the
isolated fixture smoke.

## Workspace launch / restore

`WorkspaceRestoreLiveTests` builds a temporary app bundle from the locally
compiled four-window fixture. It exercises the production macOS app-launch
adapter, waits for Accessibility windows, resolves two distinct windows from
the same newly launched app, and applies the size-aware layout. It terminates
only that fixture app afterwards. It does not launch or move personal apps.

```sh
RELAY_WORKSPACE_LIVE=1 RELAY_GRID_FIXTURE_EXECUTABLE=/tmp/relay-four-window-fixture \
  swift test -c release --filter WorkspaceRestoreLiveTests
```

The Library's named workspaces reuse `saved-layouts.json` (older saved layouts
remain compatible). They save template and app assignments, not documents,
browser tabs, or macOS Space membership. Known-incompatible layouts are hidden;
saved workspaces with unopened apps are marked “Check fit” and validated after
their app windows become available, before frame placement.

The fixture suite also enforces a 600-point minimum height in one window to
exercise adaptive grid rows and three-peer arrangements. To additionally test
a representative document window from each eligible currently running app,
add `RELAY_LIVE_APPS=1`. Those app frames are saved and restored after each
case. This changes window geometry briefly; it does not interact with content.

## Native Library save / restore flow

`LayoutLibrarySaveRestoreLiveTests` exercises the real AppKit save sheet, a
temporary history store, persisted named-workspace cards, preview-only selection,
and the explicit Restore button. It quits and relaunches only the disposable
fixture app `com.relay.library-validation`, which must already be registered and
running. Build that app from `FourWindowFixture.swift`; name its executable in
its bundle's Info.plist and place the bundle in a normal application directory
so the Library can resolve its app identity. Keep the installed ReLay stopped
during the test to avoid its auto-layout watcher competing with fixture writes.

```sh
RELAY_LIBRARY_UI_LIVE=1 swift test -c release --filter LayoutLibrarySaveRestoreLiveTests
```

The test saves no personal workspace data and never assigns personal app windows.
It validates native controls, persistence, and actual AX frames; it does not
substitute for a visual screenshot or physical keyboard/trackpad signoff.

## Floating panels: manual placement only

Stop the running ReLay watcher before this isolated check. It creates a disposable
document and an always-on-top panel, checks that only the document is eligible for
automatic tiling, resolves an explicit panel title-bar hit, places/restores only
that panel, and verifies the document did not move. It does not synthesize a
physical swipe or change another app's window level / Space membership.

```sh
swiftc Tests/Fixtures/FloatingWindowFixture.swift -o /tmp/relay-floating-fixture
RELAY_FLOATING_LIVE=1 RELAY_FLOATING_FIXTURE_EXECUTABLE=/tmp/relay-floating-fixture \
  swift test -c release --filter FloatingWindowLiveTests
```
