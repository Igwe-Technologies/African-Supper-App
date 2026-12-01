# Frontend and backend coverage

The Flutter app in `mobile/` is the user client. It is not the Django admin site and does not replace that site's operator configuration tools.

| Backend area | Connected frontend | Boundary |
| --- | --- | --- |
| Authentication | Phone/email password and OTP, registration, reset, reactivation | Live SMS/email delivery depends on server provider configuration |
| Profiles/contacts | Edit/avatar/privacy, discovery consent, search, aliases, blocking | No automatic address-book upload |
| Direct messages | Chat, WebSocket events, file attachments, reply/edit/delete/forward/react/search/read | Media files can be exported; no built-in video/audio player or recording yet |
| Social/stories | Audience-aware text composer, likes/comments/reporting, owner edits | Text stories only, matching the current backend |
| Marketplace/orders | Text/area/distance search, listing details/editor, draft/publish, quantity request, order transitions | Does not take payments or promise delivery integration |
| Groups | Create/rename/delete, invite/accept, members/remove/leave, text chat | Group messages use HTTP polling; no group media transport |
| Reminders/notifications | Private linked reminders, long-press actions, local-time editor, completion/rescheduling, inbox/read, Android push opt-in | Delivery workers and Firebase configuration required; real-device push unverified |
| Privacy rights | Export supported pages, verified deletion, deactivate, revoke devices | Backend export is not yet a complete archive |
| Wallet/gifts | Balances/history, gated transfers, gift catalogue | Disabled transfers remain disabled; no live money provider or gift settlement |
| Calls | Invitation history and dismiss | No simulated audio/video calls |
| Moderation/analytics | Own reports, permission-gated moderation and aggregate counts | Backend enforces all permissions independently |

New read fields supply privacy-masked creator identities, engagement state, listing titles and current-account capabilities. Group member discovery requires accepted membership, excludes blocked users and only exposes pending invitations to the group owner.

`API_BASE_URL` remains a release build setting. The owner chose to configure the deployment URL later. Neither CI artifacts nor passing tests mean this client has been connected to an unprovided live server. See `mobile/README.md` for run/build instructions and staging requirements.
