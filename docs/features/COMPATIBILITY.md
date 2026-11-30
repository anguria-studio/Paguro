# Compatibility fixture

Status: ready for manual WebKit checks

## Purpose

The compatibility fixture is a local HTTPS service.
It exercises the public WebKit paths that Paguro depends on.

The fixture provides these controls:

- page, destination, provider-shaped, and service worker notification calls;
- document title unread counts;
- same-origin and cross-origin frames;
- a pop-up window;
- file upload and download;
- camera and microphone capture;
- a loopback WebRTC call;
- a persistent session marker;
- a simulated WebKit process failure.

## Safety boundary

The server listens only on `127.0.0.1`.
It creates a temporary self-signed certificate each time it starts.
The run script removes the certificate and key when it stops.
It does not add a certificate to the system trust store.

The `Paguro Compatibility` scheme uses the `Compatibility` build configuration.
This configuration uses the `studio.anguria.paguro.compatibility` bundle ID
and adds the `--paguro-compatibility-fixture` argument.
It is a debug build, so it can use the fixture argument or its exact bundle ID.
The bundle ID keeps the fixture enabled when macOS opens this build from a
notification and does not restore the Xcode scheme argument.
Paguro then accepts the temporary certificate on ports 8443 and 8444 only.

A Release build cannot enable this behavior.

Notification tests need a signed Compatibility build.
An ad-hoc signed app can load the fixture, but macOS rejects its notification request.
Follow the local signing steps in `CONTRIBUTING.md` before you test notifications.

The separate bundle ID keeps fixture permissions and data out of the normal
Debug app. It also gives notification authorization tests a stable identity.

## Start the fixture

Run this command from the repository root:

```sh
scripts/run_compatibility_fixture.sh
```

The command starts these origins:

- primary: `https://localhost:8443`;
- secondary: `https://127.0.0.1:8444`.

Keep the command running during the test.

In a second terminal, run this command:

```sh
scripts/capture_compatibility_logs.sh
```

The command saves the latest native trace in
`.project/logs/compatibility-latest.log`.
The `.project` directory is private and Git ignores it.

## Open the fixture in Paguro

1. Run `xcodegen generate`.
2. Select the `Paguro Compatibility` scheme in Xcode.
3. Run Paguro.
4. Add a custom service named `Paguro Fixture`.
5. Set its URL to `https://localhost:8443`.
6. Open the service.

Do not open the fixture in the normal Paguro scheme.
The normal scheme does not accept its temporary certificate.

## Manual checklist

| Check | Expected result |
|---|---|
| Page notification | Paguro receives one native notification request |
| Destination notification | Clicking the alert opens the fixture destination page in the same service |
| Cold destination notification | After Command-Q, clicking the alert relaunches Paguro and opens the destination without a certificate error |
| Page-handler notification | Clicking the alert asks the live page's original handler to open the destination |
| Provider-shaped notification | The provider probe reports nested field names and types without their values |
| Service worker notification | Paguro receives the page call through the worker registration |
| Delayed notification | Paguro receives the event after 10 seconds unless the app quits |
| Title badge | The service unread count follows the document title |
| Same-origin frame | Paguro accepts the frame notification |
| Cross-origin frame | Paguro rejects the frame notification |
| Pop-up | Paguro opens a separate window that shares the service session |
| Upload | A native file panel opens and the fixture reports the received bytes |
| Download | Paguro saves `paguro-fixture.txt` in Downloads |
| Camera | Paguro asks for permission and shows the local preview when allowed |
| Microphone | Paguro asks for permission and starts an audio track when allowed |
| Loopback call | WebRTC connects and Paguro marks the service as call-active |
| Session marker | The marker remains after a Paguro relaunch |
| Process failure | Paguro calls its recovery path and reloads the fixture |

Record each result in the service matrix or the related backlog item.

## Test two accounts on one origin

Use two Paguro services for this test.
The URL query labels each fixture page.
It does not change the web origin.

1. Add a custom service named `Fixture account A`.
2. Set its URL to `https://localhost:8443/?account=A`.
3. Add a custom service named `Fixture account B`.
4. Set its URL to `https://localhost:8443/?account=B`.
5. Store `account-a` in account A.
6. Store `account-b` in account B.
7. Use `Command-Q` to quit Paguro.
8. Start Paguro with the `Paguro Compatibility` scheme again.
9. Open both fixture accounts.
10. Confirm that each page shows only its own stored marker.
11. Clear the marker in account A.
12. Confirm that account B still shows `account-b`.

The fixture reads the marker when the page loads.
You do not have to select **Read marker** after the new launch.

The diagnostic report contains the fixture account label and a marker-present flag.
It does not contain the marker value.

## Test links from other apps

1. Add the GitHub service. In a rich text TextEdit document, add a link to
   `https://github.com/anguria-studio/Paguro`.
2. Quit Paguro. Control-click the link and choose Open With > Paguro. Check that
   the GitHub service opens the repository. Repeat with Paguro running.
3. Add both accounts from "Test two accounts on one origin". In a Mail message,
   link **View conversation** to `https://localhost:8443/?source=mail#reply`.
4. Select the link and choose Mail > Services > Open in Paguro Compatibility.
   Check that Paguro offers both accounts and opens the full address. Repeat with
   the window closed, then with app lock on.
5. With Chrome as the default, repeat on the App Store and Developer ID Release
   builds. Send an unconfigured HTTP and HTTPS deep link to each build at
   launch and while it runs. Check the page and the full address in the Paguro
   window. Click an ordinary link in TextEdit and check that Chrome opens it.
6. On the welcome screen, choose Open Link and enter a web address before
   adding a service. Check that it opens in an isolated window.

## Read the diagnostic trace

A macOS banner is only the final presentation step.
macOS can group banners or delay their visual presentation.
Do not use the number of visible banners as the event count.

The fixture log records the control click and the page result.
The native log records these later stages:

- Paguro accepted or rejected the frame;
- the service policy accepted or suppressed the event;
- the notification center accepted or rejected the request;
- the foreground delegate asked for a banner and sound;
- the title badge value changed;
- the media permission delegate allowed or denied a request.

Each native notification request has a short trace identifier.
Use it to follow one request through the native stages.

The title badge poll runs at an interval.
The active polling interval starts at five seconds and can grow to 15 seconds.
A title change requests a read on the next one-second loop tick. WebKit or page
delays can extend the visible wait. See [Notification system](NOTIFICATIONS.md).
Notification events do not increment the unread count.
The page title or the service DOM is the unread count source.
This rule prevents duplicate alerts from increasing a badge that the service cannot clear.

Select **Prepare diagnostic report** after a test.
The page selects a JSON report that you can copy with Command-C.
The report contains page state and fixture events.
It does not contain cookies, page content, or the session marker.

The page reports `Notification.permission` as `granted` because Paguro supplies the
page notification bridge.
This value does not describe the macOS notification permission.
Use the native `center settings authorization` value for the macOS state.

For a microphone test, start the microphone and speak.
The level meter must move when WebKit receives an audio signal.
For a WebRTC test, use headphones and start the loopback call.
The call state must become `connected`.

## Stop the fixture

Press Control-C in the fixture terminal.
The server stops both origins and removes its temporary TLS files.

## Automated checks

Run the fixture server tests with this command:

```sh
scripts/test_compatibility_fixture.sh
```

The tests check static route safety, the notification destination, the required
controls, uploads, downloads, and both request methods.
The application tests check the debug runtime identity and loopback certificate policy.
They also use two identifier-based data stores for one cookie origin.
The test rebuilds the manager, reads both values, clears one value, and checks the other value.

## Limits

The service worker control calls `showNotification` from the page.
It does not emulate a push event that runs only inside a worker.

WebKit has no public API that terminates a content process for a test.
The failure control calls Paguro's normal recovery handler in a Debug build.
It does not kill a real WebKit process.

Apple silicon Mac laptops and Intel Mac laptops with a T2 chip disconnect the
built-in microphone when the lid closes.
Use an external microphone for a closed-lid media test.
