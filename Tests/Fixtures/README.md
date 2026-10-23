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
