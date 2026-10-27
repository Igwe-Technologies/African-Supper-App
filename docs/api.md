# API overview

All routes are under `/api/v1/`. Authenticated calls use `Authorization: Bearer <access>`. Errors use a safe JSON envelope. New collection endpoints are paginated (`count`, `next`, `previous`, `results`); direct-message history uses cursors. UUIDs are identifiers, not permission grants.

| Prefix | Operations |
|---|---|
| `auth/` | Existing registration/login/OTP/password/session routes; registration confirmation is `register/verify/` |
| `profiles/` | Own profile/privacy, username, avatar upload, presence, search, block list |
| `profiles/{user_id}/avatar/` | Authenticated privacy-checked download |
| `contacts/discover/` | POST `consent: true`, `phone_numbers: [...]`; does not automatically save contacts |
| `messaging/` | Direct conversations/messages/history/reply/forward/react/read/search |
| `messaging/attachments/{id}/` | Authenticated download; `?thumbnail=true` for thumbnails |
| `social/posts/` | CRUD; owner controls changes; `audience` private/contacts/public; nested `like/`, `comments/` |
| `stories/` | Text stories; private/contacts; expire after 24 hours |
| `businesses/` | Owner-managed draft/published business pages; verified flag is read-only |
| `marketplace/listings/` | Owner-managed listings; price/currency/stock; private draft by default |
| `orders/` | POST listing, quantity, idempotency_key; GET own purchases/sales; `/{id}/transition/` |
| `groups/` | Create/list private groups; `invite/`, `accept/`, `leave/`, `members/{user_id}/`, `messages/`; pending `invitations/` |
| `notifications/` | Own inbox, `/{id}/read/` |
| `reminders/` | Own scheduled reminders (title, due_at) |
| `moderation/reports/` | Create/list own reports; target_type, target_id, reason |
| `administration/moderation/` | Permission-gated review/dismiss/hide; audit record; reporter identity excluded from queue response |
| `analytics/overview/` | Superuser-only aggregate counts |
| `calls/` | Call invitation/consent metadata; `/{id}/transition/`; no media stream |
| `wallets/` | Own balances; `history/`; gated `send/` with sender, recipient, amount, idempotency_key |
| `gifts/` | Active catalogue; `/{id}/send/` returns 503 until confirmed 70/20/10 settlement is implemented |
| `payments/availability/` | Explicit unavailable status; POST fails closed |
| `privacy/export/` | Own profile by default; `resource=posts|sent_messages|contacts&offset=0` |
| `privacy/deletion/code/` | Send account-deletion OTP to own phone |
| `privacy/deletion/` | POST code to disable account and queue personal-data deletion |

WebSockets use `/ws/messaging/?token=...`; `join_conversation`, `leave_conversation`, `typing`, `send_message`, `mark_read` actions remain supported. Clients must reconcile with REST history after reconnect or missed events. No message content belongs in push payloads or analytics.
