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
2. Build the existing Render service from the release commit. Its startup script
   runs migrations. For manual or container deployment, run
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
  offline` saves an eligible clip in the temporary public feed cache. The cache
  can retain public material for up to 24 hours, with a 64 MiB media limit.
  Permissions are rechecked for external exports. Once a file is exported,
  Echo cannot revoke copies stored outside the app.

On rollback, keep the additive schema. Reverting the backend and client
together restores the earlier flow while retaining existing records. Do not
downgrade an installed app by changing the package identity or signing key.
