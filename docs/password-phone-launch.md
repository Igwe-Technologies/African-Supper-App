# Phone and email signup without OTP

Both signup paths create a password-protected account and an authenticated device:
`POST /api/v1/auth/phone/register/` and `/auth/email/register/`. Supply
`phone_number` or `email`, `password`, `display_name`, `device_id`, and `platform`.
Phone input requires a country code; spaces, parentheses and hyphens are removed,
and an international `00` prefix is converted to `+`. Local numbers are not guessed.
Signup does not mark phone/email ownership verified and does not send an OTP.
Phone password login remains `/auth/login/`; email login is `/auth/email/login/`.

Signed-in users may inspect `GET /auth/identities/` and link a missing identity
with `POST /auth/identities/`: `current_password` plus `phone_number` and/or `email`.
Both credentials then reach the same account, messages and contacts. Conflicts are
rejected; linking does not merge accounts, replace existing identities, reset a
password, or make a verified ownership claim. The update is atomic. Existing
verification flags are preserved unless a new, unverified identity is added.

The app exposes this under Account and data → Phone number and email. Passwords
remain required for sign-in and linking. Neither OTP delivery nor paid providers
are enabled by this change. Email-only recovery remains a separate unfinished flow.

People search accepts usernames (with optional `@`) or an exact international
phone number, including a number linked to an email-first account. Phone matches
require `discoverable_by_phone=True`, which remains off by default. No partial
phone search is provided. Blocked users and inactive accounts are excluded, and
search results contain no email or phone fields. Manual phone discovery also
matches opted-in unverified numbers and returns their verification status; the UI
labels these as unverified. Linking does not automatically enable discovery.

Because no ownership challenge is used, somebody can claim another person's
unused number/email. An unverified association must not be presented as proof of
identity or used to authorize financial actions. OTP ownership verification and a
safe process for disputed/recycled numbers are required before a broad launch.
