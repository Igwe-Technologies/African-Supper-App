# Architecture

The backend remains a modular Django monolith. Domain models reside in their own `apps` packages. Shared initial product API viewsets live in `apps/core/features.py`; shared visibility predicates are in `apps/core/access.py`. Authentication, direct messaging, ledger transfer services, private downloads and data-rights commands are separate modules. Further feature development should move expanded viewsets into their domain packages as they grow.

Daphne serves HTTP and Channels WebSockets. PostgreSQL owns durable state; Redis owns throttles and channel delivery. REST message history is authoritative when a realtime event is missed. Local filesystem media is private and accessed through authorized views, not public URLs. JWTs are tied to database sessions so revocation is checked on access.

Finance is deliberately isolated: transfers have paired source/destination records, serialized wallet locks and an enablement gate. No client may credit balances or mark payments successful. Third-party settlement is not implemented.
