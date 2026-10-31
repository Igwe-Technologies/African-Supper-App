# Sankofa Connect — Product Master Plan and Roadmap

**Status:** Living product requirements and development roadmap  
**Recorded:** 2026-10-26  
**Market:** Sierra Leone first; Africa-wide expansion planned  
**Technology direction:** Flutter client; Python/Django REST + Channels backend; PostgreSQL and Redis  
**Source of truth:** This document records product decisions and proposed work, **not** a claim that every feature is implemented.

## 1. Vision

Build an Africa-first super-app connecting communication, short-form/social content, creator income, commerce, and everyday utility. Prioritize affordability, low-bandwidth operation, local relevance, accessible UX, and privacy by design. Launch a focused Sierra Leone MVP before expanding to other countries and payment ecosystems.

## 2. Implementation baseline (verified from repository on 2026-10-26)

- Sprint 1: Django modular-monolith foundation, country configuration, database/cache, API versioning and CI scaffolding.
- Sprint 2: authentication with phone/email registration and verification, password/OTP login, password management, device/session management, JWT rotation/blacklisting and throttling.
- Sprint 3: profiles (username, avatar, privacy, discovery, presence, blocking) and contacts management.
- Sprint 4: 1:1 REST messaging, attachments, replies, forwarding, reactions, search, read states, JWT-authenticated Django Channels WebSocket events (presence/typing/messages), and console/SMTP/Twilio/combined OTP provider adapters.
- **Limitations:** Provider adapters do not establish live SMS/email delivery. WSGI-only production configuration does not serve WebSockets. Future modules listed below are not verified as complete. Client phone-book syncing is not implied by backend contacts CRUD.

## 3. Communication and social roadmap

- Phone-contact discovery with explicit permission, opt-in matching, minimal retention and safe handling of non-users' phone numbers; user-friendly messaging for known contacts.
- 1:1 messaging refinement, group conversations, voice notes, media sharing, privacy controls and abuse reporting.
- Voice/video calls subject to SDK selection, cost review, security and consent.
- Social home feed: photo/video posts, reactions, comments, shares, follows, stories, discovery, creator profiles, live sessions where feasible.
- Music for posts requires licenses/rights clearance, including short clips; do not assume 30–60 seconds are copyright-free.
- Africa-first localization, accessible interface, low-data mode and appropriate local languages.

## 4. Afri Remind — reminders and scheduling (planned)

Users can create a reminder for a personal activity, event, birthday, meeting, chat or call; select date, local time/timezone, optional recurrence, lead time and notification preferences; snooze, complete, edit or cancel. Push notifications should work when the app is closed where OS permissions/network permit, with in-app fallback. Reminders may later link to chats, events, orders and permitted payment obligations.

**Privacy and safety:** Store only essential reminder content, enforce owner-only access, avoid revealing sensitive reminder text on lock screens without consent, provide retention/deletion controls, protect scheduling endpoints from abuse and handle timezone/DST changes.

**Acceptance criteria:** authorized CRUD; reliable timezone-aware scheduler; idempotent delivery; retry/backoff; no cross-user disclosure; opt-in push; notification permission flows; repeat/snooze/cancel tests.

## 5. Creator economy — confirmed virtual gift split

**Confirmed allocation of eligible virtual gift distributable revenue:**
- **70%** to the receiving creator.
- **20%** to Sankofa Connect.
- **10%** to the **Creator Monetization Fund**, a separately tracked pool for creator rewards.

Example: NLe 100 of eligible distributable virtual-gift revenue allocates NLe 70 / NLe 20 / NLe 10 respectively. **Open policy detail:** Define whether processor fees, applicable taxes, chargebacks and refunds are deducted before the split; this must be resolved before payouts. Do not promise gross-receipt distributions until the calculation basis is approved.

The 10% fund supports eligible creator-performance rewards, shared equally **per qualifying video, not per creator**, within each reward period. Performance determines qualification; each qualifying video receives the same share. A creator with three qualifying videos receives three shares. Watch quality, retention, genuine shares/saves/comments and authenticity must inform qualification rather than likes alone. Thresholds and reward period remain to be defined. It is **not** automatically paid to the same gift recipient and must be accounted for distinctly from creator payable balances and platform revenue. A creator earning two million likes is an illustration of potential scale, **not** a fixed payout promise.

### Performance monetization (planned)
- Creator eligibility: identity/age and payout checks where legally required, account standing, originality, content-policy compliance and region eligibility.
- Qualifying signals: authentic views, watch time, retention and engagement; apply fraud/duplicate/bot detection and disqualify manipulated activity.
- Periodic reward pool with transparent formulas, caps and a published settlement schedule; no guaranteed reward per like.
- Earnings dashboard: gross qualifying activity, gift income, pool-based rewards, pending/available balance, deductions, payout history, disputes and appeals.
- Future revenue options: creator subscriptions, live gifts, brand partnerships/marketplace, sponsored content and referral programs with anti-abuse rules.
- Withdrawals through supported regulated payment partners, subject to minimums, KYC/AML where required, settlement, tax and consumer-protection review.
- Ledger: immutable double-entry records, reconciliation, hold/reversal/refund flows and auditable fund allocation. Never commingle customer balances and company operating funds.

## 6. Marketplace, wallet and businesses (planned)

Product/service listings, merchant/business profiles, orders, dispute resolution, promotions and local payment methods. Consider Orange Money, Afrimoney and compliant regional payment aggregators after commercial and regulatory due diligence. Do not launch stored value, remittances or money exchange without a suitable licensed arrangement and jurisdiction-specific legal review.

## 7. Family Center and youth safety (planned)

Parent-child linking with verified authorization, age-appropriate discovery, messaging/contact controls, screen-time/quiet-hours and spending limits. Provide transparent controls and safeguards without automatically exposing private message content to parents. Include reporting, moderation, child-protection escalation and data-minimization measures.

## 8. Privacy-by-design and security requirements

- Document lawful purpose, data minimization, retention, deletion, user consent and access rights per feature.
- Enforce authorization on every REST/WebSocket action, block rules, rate limits, secure upload validation, encryption in transit/at rest and secret rotation.
- Keep OTPs/tokens out of production logs; query-string WebSocket JWTs require WSS, redaction, short lifetimes and explicit logging/proxy review.
- Explicitly consent to contact discovery; never upload entire address books by default.
- Separate private communications from public creator analytics; avoid leaking sensitive contacts, locations or financial information.
- Audit payment and moderation actions; add incident response, backups, restore tests, vendor due diligence and abuse prevention.
- Conduct privacy/security reviews before launching each new module, especially child accounts, creator payouts and payments.

## 9. Proposed future sprint sequence (not previously approved sprint numbering)

| Phase | Focus | Exit gate |
|---|---|---|
| A | Stabilize Sprint 2–4; tests, API docs, ASGI deployment, OTP delivery verification | CI, security review, integration tests |
| B | Group messaging, voice notes, contact opt-in sync | Permission and privacy tests |
| C | Afri Remind MVP | Scheduler, push and timezone acceptance tests |
| D | Social feed, posts, moderation and creator profiles | Abuse and content-safety review |
| E | Virtual gifts, 70/20/10 ledger, creator dashboard | Reconciled test transactions and approved payout policy |
| F | Creator Monetization Fund and performance rewards | Anti-fraud, eligibility and transparent formula |
| G | Marketplace/business features | Merchant protections and dispute workflows |
| H | Payment partner integration and withdrawals | Regulatory, KYC/AML and financial audits |
| I | Calls, Family Center and regional rollout | Safety, load and jurisdictional reviews |

Sequence and scope can change with user research, budget and regulatory dependencies. Do not label proposed phases as delivered.

## 10. Documentation and decision backlog

- Reconcile existing README, API/security/architecture/deployment references and any roadmap files against actual repository structure.
- Publish complete REST and WebSocket schemas, examples and versioning rules.
- Document notification infrastructure, queueing, delivery guarantees and opt-out handling.
- Approve gift revenue calculation base, fee/tax treatment, refund/chargeback priority, withdrawal thresholds and creator-fund governance.
- Define creator reward formula, minimum eligibility, anti-fraud thresholds and appeals.
- Confirm content licensing approach and payment-provider contracts.
- Record test evidence, deployment architecture, data retention schedules, child safety and incident procedures.

**Change control:** Keep product decisions (confirmed), proposals (planned) and implemented/verified status clearly separate. Update this plan with dates and links when decisions or code change.
