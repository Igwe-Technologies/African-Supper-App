# Privacy and security design

## Data minimization and private defaults

New profiles default to contacts-only profile details, hidden online status and contacts-only calls. Phone discovery is off. Message permission remains configurable and initially allows messages; blocking overrides sending. Posts and stories begin private. Business pages/listings remain drafts until deliberately published. Generated usernames contain random bytes, not phone-number fragments. Existing users' saved privacy choices are not silently overwritten by migrations.

Contact discovery requires explicit request consent, accepts at most 100 E.164 numbers and only returns active verified users who opted into discoverability. Unmatched numbers are not persisted. This is server-side contact matching, **not private-set-intersection**: the server processes the submitted numbers in memory. Do not log request bodies. Stronger anti-enumeration and abuse monitoring remain deployment work.

## Authentication

Access and refresh tokens reference a device session and a random session key. Relogin rotates the key and blacklists the previous refresh. Refresh requires an active matching device and user; device logout, revoke, password reset/change and deletion invalidate session access. Previously issued tokens without session claims require users to sign in again after rollout. Live sockets recheck tokens before actions and message delivery and close expired/revoked sessions during a periodic check.

OTP codes use `secrets`, hashed storage, expiration, scoped throttling, and row-locked verification. Failed attempts commit; successful codes are consumed once. Email verification is bound to the requesting user. Console OTP delivery is development-only; production startup requires signing-key and delivery configuration. Real deployments must also protect the admin with identity-provider/MFA controls, trusted proxy setup, monitoring and restricted staff permissions.

## Private media and messages

Chat attachments and avatars use authenticated download views, with membership/privacy checks and `private, no-store`. Direct media routes are removed even in development. Do not publish the media volume or configure a public bucket. Deleted messages do not expose attachments; unshared underlying attachment files are removed. Forwarded copies remain the recipient's separate copy. Deleting a message cannot retract files already downloaded by another person.

Online status is masked by viewer permissions, including realtime broadcasts. New/edit/reaction broadcasts contain message IDs and are serialized for each viewer, avoiding sender-specific flags leaking into recipients' payloads. Blocked users cannot send or join new chat subscriptions. Historical direct messages remain readable by their participants; profile details and presence are masked.

The system does **not** provide end-to-end encryption. Message content is processed by the server. Use HTTPS/WSS, encrypted disks and encrypted backups with managed keys. Do not advertise E2EE until a separately reviewed client key-management and encryption protocol exists.

## Data rights and retention

`privacy/export/` exports the current account/profile; paginated resources export authored posts, sent-message text and contacts. This is not yet a full portable archive of every product record or uploaded file.

Account deletion requires a fresh phone OTP, immediately disables the account and revokes devices, then queues `process_deletions`. The command erases profile/contact/social content and anonymizes account identifiers. Order/financial records retain pseudonymous references for integrity. The operator must define jurisdiction-specific record retention, backup expiry and legal-hold handling before launch; the code does not certify compliance. Deleted accounts cannot use the ordinary reactivation flow.

Schedule `purge_expired` daily: expired OTPs are removed after one day, expired stories immediately on the job, notifications after 90 days and ended calls after 30 days. Stories are hidden at expiry even before the job. Backups and logs need separate retention policies. Run `flushexpiredtokens` daily.

## Financial boundaries

`WALLET_TRANSFERS_ENABLED=False` by default. Internal transfers require verified, unfrozen, active wallets, an enabled country wallet flag, active currency, same currency, sufficient balance, a daily limit and an idempotency key. Row locks and one database transaction update both balances and the paired transfer journal. Financial administration is read-only. There is no API to mint funds, mark oneself verified or accept an arbitrary payment-success callback.

Live deposits, withdrawals, settlement reconciliation, KYC verification, provider-signed webhooks and creator revenue splits are not implemented. Payment endpoints fail closed with 503; never treat them as paid. Use PostgreSQL for real concurrency validation. Protect journal/balance tables with restricted database roles, audited operational procedures and reconciliation before enabling money movement.
