# Release status and remaining work

This branch fixes the audited backend defects and adds working backend foundations for the empty modules. It is a draft integration change, not a claim that the entire super-app is finished.

## Requires external services or owner decisions

- Live Orange Money/Afrimoney or other deposits/withdrawals: provider contract, credentials, signing specification, settlement/reversal/reconciliation and audited KYC rules. Payment availability deliberately remains false. No secret should be pasted into a chat or committed.
- Audio/video calls: select a media provider or operate TURN/SFU infrastructure, implement authenticated signaling/media tokens, then verify ringing/background behavior on devices. The current API only implements invitation/accept/decline/end records.
- Device push: configure APNs/FCM and notification permissions. In-app reminder delivery is implemented; phone notification delivery is not.
- Creator payouts: implement the confirmed 70% receiver / 20% Sankofa / 10% Creator Monetization Fund allocation. The fee/tax/refund calculation basis remains a policy decision. Gift sending fails closed until allocation and settlement are implemented; the catalogue is available. See product-master-plan.md.
- Production hosting, TLS, monitoring, backups, data retention policy and native app signing/store accounts.

## Engineering still required

- Configure the deployed API URL and verify the connected Flutter screens on real devices. Native signing, offline synchronization, built-in audio/video playback and recording, call media and device push remain. The frontend now implements pagination, file attachments, account-data controls and the working backend flows; see frontend-coverage.md and mobile/README.md. CI validates the client separately.
- PostgreSQL/Redis concurrency and multi-worker tests plus full Docker/staging execution. Local checks use SQLite/in-memory backends; the workflow is configured for PostgreSQL. Local package installation for PostgreSQL was blocked by environment permissions.
- Full portable data archive covering all product records/files, backup erasure and legal-hold workflows. Current export covers profile, authored posts, sent message text and contacts.
- Independent security assessment; robust upload malware scanning; end-to-end encryption if required (not currently implemented); native permission/accessibility/device testing.
- Live group messaging and group media; story video/image uploads and processing; marketplace checkout/fulfilment integrations; advanced business/admin analytics. New APIs currently provide text groups/stories, basic catalogue/orders and operational metrics.
- Private S3 storage if needed for horizontal scaling. The implemented media backend is private persistent filesystem storage.
- Product roadmap decisions for parental controls and additional social/creator features. Do not infer that empty modules have become complete commercial products merely because models and APIs exist.

## Rollout notes

Existing sessions must log in again after the session-key migration. New defaults apply to new accounts; existing saved privacy preferences are preserved. Deploy migrations and the updated client together in staging. Keep financial transfers disabled. Review the full PR before merge; no production deployment has been performed.
