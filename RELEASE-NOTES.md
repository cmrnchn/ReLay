# ReLay 1.1.0 beta 1

Apple silicon · macOS 14 or later

## Changes

- Save named workspaces and launch missing apps when restoring them.
- Offer layouts using the current display's usable area and each app's size limits.
- Preserve relative window positions when filling space left by closed windows.
- Use coordinated, subtle real-window motion, with cancellation and Reduce Motion support.
- Improve Stage Manager spacing and respect native external-display top-edge constraints.
- Preserve the installed signing identity when building updates so Accessibility trust is not unnecessarily reset.

## Validation and limitations

The standard release suite passes 189 tests with 17 opt-in tests skipped. The
2026-10-22 physical two-display gate passed 11 checks without skips, including
named workspace restores and missing-app launch on both displays.

One broader live run missed intermediate browser resize events. Two unchanged
isolated reruns passed with 5 and 7 events and no horizontal overflow. This
intermittent animation timing behavior remains under investigation.

Workspaces save app assignments and arrangements, not documents, browser tabs,
or macOS Space/Stage Manager group membership. Apps or websites may impose their
own size and content constraints. The accessory app's Library UI has not received
final automated visual signoff.

## Download and security status

The ZIP contains `ReLay.app` for Apple silicon only. An accompanying SHA-256
checksum file allows download integrity verification. Move the app to Applications
and use that copy consistently; ReLay requires Accessibility access to manage windows.

This beta is Apple Development-signed, **not Developer ID-signed or notarized**.
macOS Gatekeeper rejects it for normal downloaded-app distribution. It is provided
as a development preview, not a frictionless public installer. Do not disable
Gatekeeper or reset Accessibility permissions to work around this limitation.

Build from source with Xcode's command-line tools and a stable signing identity
using `./build.sh`. `./build.sh --install` backs up and replaces an existing local
installation while verifying its signing requirement.
