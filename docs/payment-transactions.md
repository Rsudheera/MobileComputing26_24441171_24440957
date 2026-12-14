# PAY-03.1 — Cash payment transaction header

Deployed to development (header schema only). This is the first slice of tracker PAY-03 (transaction/allocation management), implementing the header portion of SRS v1.1 §8 PAY-02, with structural support for PAY-03/PAY-04 and immutability under PAY-06. The SRS requires physical payment recording, student/class/period, amount, collection time, method, optional reference, collector and unique receipt number; full itemised settlement across classes/periods, atomic allocation, retry idempotency and no silent edit/delete. Class and period belong to the future allocation items, not the transaction header. No frontend or live cash recording in this slice.

## Schema

| Field | Contract |
|---|---|
| id | Server-generated UUID primary key |
| institute_id, student_id | Tenant-safe student reference; one student per transaction |
| collected_by_membership_id | Same-institute collector membership; trusted insert guard requires active institute and active owner or PAYMENT_RECORD membership |
| idempotency_key | UUID, required; unique within institute, not a receipt identifier or authentication secret |
| receipt_number | Generated stored RCPT- plus uppercase hyphen-free transaction UUID; globally unique and stable; no sequential numbering promised |
| amount | Positive exact numeric LKR, max 999999999999.99, rejects fractions below cents rather than silently rounding; future writer computes total from valid allocations |
| currency, method | LKR and CASH only |
| external_reference | Optional trimmed 1–120 character text, no control characters; no uniqueness claim |
| collected_at, recorded_at | Server time defaults, finite timestamps, collected_at <= recorded_at |

Composite unique keys (institute_id,id) and (institute_id,student_id,id) support later allocation references. Collector and student FKs restrict deletion. History indexes support student, collection time and collector queries. RLS grants SELECT only to authenticated users with PAYMENT_RECORD; no client DML or truncate. Trigger functions reject UPDATE, DELETE and TRUNCATE, and are not directly executable by clients. Trusted insert acquires institute then collector locks in existing order. The future writer must use lock_people_actor to validate the actual user, live session and permission and derive the collector; a database membership reference is not caller authorization. Do not introduce a service key into the mobile app.

## Design choices and remaining gates

One student per transaction may have multiple full class/period allocations. Receipt numbers are opaque and UUID-derived, not sequential; receipt document generation is separate. UUID request keys reserve uniqueness only: replay result, mismatch detection and concurrent settlement still need the trusted recording API/PAY-04. Optional reference limit and transaction amount bound are technical choices. Timestamps default to server time; rules for manually recording earlier collection times remain undecided, so the future API should use server time unless an explicit policy is agreed.

**No payment recording RPC exists. Do not insert actual transactions directly.** PAY-03.2 must create the allocation table and enforce that every committed header has one or more same-student, same-tenant, positive full-obligation allocations whose sum equals the header. Enforce at commit, including trusted inserts; protect against duplicate allocation and over/underpayment. PAY-03.1 alone cannot enforce those cross-table rules. PAY-03.3 will expose the atomic cash writer with collector resolution, audit and retry semantics, then update balance queries only after settlement integration. Zero-value obligations never produce zero-value cash transactions; card entitlement treatment remains to be agreed. Discounts, partial payments, waivers, refunds, reversal and grace remain out of Phase 1. Receipt rendering, delivery and card activation are downstream; notifications cannot undo a committed payment.

Rollback-only SQL tests cover exact decimal amounts, zero/negative/fractional-cent/NaN rejection, method/currency constraints, receipt identity, tenant request-key uniqueness, foreign student/collector rejection, delegated vs restricted collectors, timestamps, immutable mutation/truncate, owner/staff RLS isolation, revocation and client grants. Tests are wired to existing isolated SQL CI; pre-merge and post-merge CI passed. No hosted transaction or allocation created. Review and merge before development deployment, then reconcile actual migration version. PR #50 merged; PAY-02 core backend handoff closure recorded. Do not release collection functionality until the ledger and security gates pass and the incorrect-test-entry support procedure is agreed.

## Verified deployment — 2026-12-14

PR #51 merged at ce2664f0480f0ba53d09056f002a45c73fa74d7a. Both pre-merge and post-merge CI checks passed (post-merge 49216755334 / 49216755307). Applied exact blob 9517ee50dfe1b9c0aa01ff615fed32ba79daecc7 as 20261214051221_pay_03_payment_transactions; candidate filename reconciled unchanged. Verified zero transactions, 2 unchanged synthetic obligations, 297 unchanged audit events, enabled RLS, no anonymous SELECT or authenticated INSERT, and three enabled guard triggers. Advisor reports authenticated GraphQL discoverability for 19 tables, existing private registration no-policy info and leaked-password protection warning. No actual payment or production change.
