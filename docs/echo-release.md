# Echo deployment and acceptance checks

**Connecting Beyond Our Imaginary Boundaries.**

Deploy the Django API before distributing the Echo client. The database changes
add export permissions and an optional notification actor. They do not rename
models, tables or keys, and existing permission values for video downloads are
retained. Picture exports and sharing original text or Echo Cards are opt-in.
Creators can share the text of their own Echoes directly or generate a card from it.

## Backend

1. Back up PostgreSQL and verify private object storage is reachable. Keep the
   current signing-related secrets, auth configuration, database and Redis.
2. Build the existing Render service from the release commit. On the first start of a Git revision,
   Render runs migrations and seeds countries and roles before serving requests.
   PostgreSQL records that revision only after setup succeeds. Later starts on the
   same database skip setup. An interrupted setup is retried on the next start.
   For manual or container deployment, run
   `python manage.py migrate --noinput` once before routing traffic.
3. Verify `/api/v1/health/`, the signed-in inbox, and access to preview and
   download media. Route `/ws/notifications/` and `/ws/messaging/` to ASGI.
   Keep query strings out of access logs because the existing socket
   authentication uses short-lived access tokens in the handshake.
4. Test a video request with a single byte range over the private storage
   configuration. The response should be HTTP 206 and require an authorized
   account. Use the existing private S3 storage setup. Rendering watermarked
   exports uses the bundled FFmpeg dependency and bounded processing. A busy
   encoder returns a retryable response.
5. Verify the existing SMTP sender address, which the app displays as Echo,
   and notification device registrations. Public policy pages are at `/privacy/`
   and `/terms/`.

## Client and distribution

- Generate platform files using the project identifiers already in distribution.
  Apply branding using [the platform steps](../mobile/BRANDING.md). Preserve the
  Android app ID `org.sankofa.sankofa_connect`, the existing iOS bundle ID, and
  the release signing material. Keep the API base URL and existing `sankofa://`
  deep links. Both `/community/posts/<id>/` and `/community/echoes/<id>/` resolve
  the same Echo without bypassing its audience.
- Use the signed Android workflow and a higher version code than build 111. Verify
  its certificate against build 111 and check both 4 KB and 16 KB APK alignment.
  On a Mac, apply the iOS branding to the generated Runner project and verify
  the bundle identifier and signing before distributing. Never regenerate a
  release signing key to change branding.
- Test an in-place install over build 111 and verify that both a saved session and
  chat downloads remain usable. Test on a 16 KB Android device and a 4 KB device.
  Verify the iOS launcher name on an actual iOS build.

## Connectivity sign-off for a public Android download

Install the exact signed candidate on Android and record its version code and
SHA-256. Use the production API and disposable QA accounts. Before posting that
APK or changing the public download link, record the device, Android version,
connection type and observed outcome for each step.

1. From the app, create a new account. Complete or skip profile setup, open
   Chats, then sign out. Sign in to the same account with its password and
   verify the account identity. Also sign in with an existing QA account.
2. On Wi-Fi and mobile data, load Chats, Groups and Community. Exchange a
   message with another QA account and confirm it arrives. Download a private
   attachment the test account can access.
3. Enable airplane mode and open the saved attachment. Restore connectivity
   with Echo still open. Send another message and confirm delivery on the
   receiving device. Force-close and reopen Echo, then refresh the inbox.
4. Repeat sign-in after the production service has been idle. Record the time
   to reach the signed-in screen. Keep account credentials and tokens out of
   release notes.

Keep the build in testing if signup, sign-in or reconnection fails or remains
unverified. A browser health response or successful API script is diagnostic
evidence only. Repeat the device checks if the APK changes.

## Feature acceptance

- Create a private Echo, then a public mixed-media Echo. Play the video, open the
  gallery and check zoom, thumbnails, cover, filters, captions and multi-photo
  to full screen transitions. Save and reopen a native Echo Draft.
- With another account, ReEcho twice, undo and ReEcho again. The count stays
  accurate and the notification opens the original. Verify live count updates
  with an open feed. Confirm restricted or deleted Echoes cannot be fetched via
  a ReEcho or a copied link.
- With export access enabled, download a picture and video and verify the Echo
  mark and original creator's handle. Verify the mark changes corners in a
  longer clip. From Share, send the original writing as text and then generate and
  share a long Echo Card set. Check the avatar,
  original author, text order, page numbers and optional date. Turn export
  access off and confirm the server denies new copies.
- Reopen recently cached public material with connectivity disabled and test a
  newly opened video on a throttled connection. On native clients, `Keep video
  offline` saves a creator-authorized copy in protected download storage if it
  fits the offline limit. See the [offline media guide](echo-balanced-offline.md)
  for storage limits and the in-place update checklist.

On rollback, keep the additive schema. Reverting the backend and client
together restores the earlier flow while retaining existing records. Do not
downgrade an installed app by changing the package identity or signing key.

## Slow or unreachable production routes

Echo checks the public health endpoint on the configured production host. If it
has not answered after two seconds, the client also checks the official Echo
website's API route. Both terminate at the same Django service. Only public
health checks race. The client sends account details through one selected HTTPS
route and keeps the existing canonical storage keys for saved sessions and
downloads. A slow first attempt can take up to 47 seconds to select a route.
When both probes fail, sign-in returns to the form and preserves its contents.

A failed saved-session restore gets one scheduled retry per opening or manual
retry. The user can then retry or sign in with account details. Switching to
the sign-in form leaves the saved session in place until the server confirms
the new credentials. The alternate route can help when a network cannot reach
the Render hostname directly. Both routes still depend on Render and PostgreSQL.

Run the Flutter connection, session and offline tests before publication. For
a device check, block the direct host on the test network, leave the official
website reachable, and verify account identity after sign-in. Then block both
hosts and check the form returns control without repeated submissions.
