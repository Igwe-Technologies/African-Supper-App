# Balanced spacing and offline media

**Connecting Beyond Our Imaginary Boundaries.**

## Interface changes

Chats and Groups use the same 72 logical pixel minimum conversation row, up
from 64. Rows can grow with accessibility text. Community keeps its earlier
widths, media geometry and one-line engagement controls. The author, writing,
media and counts have more vertical separation. The composer, clip settings,
marketplace forms and You settings use the same spacing scale. Active navigation
uses Echo's deep orange in light mode and the existing high-contrast orange in
dark mode. You keeps Family Link immediately above Wallet. Chat downloads and
Automatic downloads are under Data and storage.

## What disconnected older downloads

The previous client identified downloads by their complete URL and located the
download index under a scope tied to the persisted session. A new URL for the
same attachment could miss the local copy, and some session rejection paths
cleared the scope along with stored media. The old source does not perform an
unconditional deletion on Android update. An affected installation may have
retained files with disconnected references or may have already removed them.

## Storage and access

| Data | How Echo handles it |
| --- | --- |
| Downloads | App-private application support directory. A stable attachment, Echo media, group voice-note or Echo Card page ID indexes each saved copy. |
| Download index | Scope by API origin and account. Records hold the associated conversation or Echo where available, media type, relative path, byte counts, SHA-256, dates, availability and schema version. |
| Protection | The downloads, index, partial ranges and new drafts use AES-256-GCM. An account-specific key is stored through Flutter Secure Storage with Android Keystore-backed encrypted preferences. |
| Older files | Migrate recognized routes only from the current account's known legacy scope. Check the old byte count, write and read back the encrypted copy, record its hash and commit the new index before deleting the old copy. Known chat attachments can recover unindexed files of matching size. |
| Temporary cache | Public feed and Marketplace cache is separate. It has a 24-hour freshness limit. Clearing the temporary cache leaves downloads and drafts in place. |
| Interrupted downloads | Chat attachments and group voice notes with a stable server validator resume in 1 MiB authenticated ranges. Other downloads restart on retry. Offline copies are limited to 48 MiB per file in this release. |
| Permissions | A device with an established session can open a verified copy offline for up to 30 days after its last authorization. Echo checks access online when the file is opened. On Wi-Fi, it can also check a small batch of older entries when the app reconnects. A denied file is removed from offline access. |
| Removing data | Signing out explicitly removes the active account's app-private offline data and key. A rejected session locks it until the same account signs in again. Uninstalling or clearing Android app data can erase app-private downloads. Copies exported outside Echo cannot be revoked. |

An offline device cannot see a server-side permission change until it reconnects.
Downloads previously deleted or created under a lost storage scope cannot be
reconstructed from the index. Before a first rollout, confirm old-account data
still exists on the test device and keep an independent count and checksums.

### Download and publishing controls

- Chat downloads shows permanent, temporary and incomplete storage, and reports
  Android free space when available. It filters by type and conversation. Remove
  downloads using the explicit deletion confirmation. A content hash identifies
  identical files without granting permissions across conversations.
- Automatic downloads are opt-in by connection, type and file-size limit on
  supported Android devices. They run in open conversations, respect Data Saver
  and stop when the configured connection changes. Explicit downloads retain
  progress where byte ranges are available.
- Unfinished Echoes save locally during editing. Pending video uploads retain
  the original selection, editor settings and any already staged attachments.
  Open Echo Drafts to resume, retry or discard. Echo confirms publication after
  Django replies. Django deduplicates retries for each staged media file and
  each listing submission under the owning account. Existing Echo publication
  keys continue to guard the final publish request.
- Video upload recovery works between staged attachments. The current server
  sends a whole file per upload, so an interrupted file retries from the start.
  There is no background Android upload or byte-level video upload recovery in
  this release. Marketplace drafts cover the listing fields the API supports.

## Build and verify

1. Run Flutter analyze/tests and Django tests with the migrations applied.
   Django migrations `social.0006` and `marketplace.0005` are additive. The
   `signed Android test release` workflow keeps the app ID
   `org.sankofa.sankofa_connect`, release certificate and 16 KB alignment.
2. On an Android device running the current public APK, use dedicated test
   accounts and retain one or more pictures, voice notes, videos and documents
   in Chats and Groups wherever supported. Save a passing Echo Card export,
   start one pending video upload and keep existing drafts. Record the test
   asset IDs, sizes and hashes, and confirm the old app can open them offline.
3. Install the candidate over the existing app with a higher version code and
   the same release certificate. Leave application storage intact. Reopen in
   airplane mode, launch each media viewer, and verify drafts and bytes. Repeat
   after reboot and after clearing only Echo's temporary cache.
4. Reconnect and test revoking group membership, deleting a message and turning
   off export permissions. Confirm denial on the next online open. Test other
   accounts and logout separately. Use two Android versions where available.
5. Verify the backend deployment, signed APK checksum and the public download
   page. Publish version-specific release notes after the upgrade check passes.

Storage migration and interrupted download tests are in
[`balanced_offline_test.dart`](../mobile/test/balanced_offline_test.dart). These
exercise real on-disk writes. They do not substitute for installing a signed
update over the current public release and playing the retained media offline.
