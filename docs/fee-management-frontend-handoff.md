# PAY-02.6 / PAY-02.7 — Fee management development verification and frontend handoff

## Evidence — 2026-12-14

Core PAY-02 backend implemented, merged and deployed to development only. All 21 repository migration filenames match the hosted migration history. No production deployment. PR #49 merged at 9adf09e1157bf4b12bcabaa0a0d272117bbb3d18; SQL regression 49215218668 and repository checks 49215218688 succeeded after merge. Developer reported all Postman tests passed; the collection contains 64 requests, but the exact executed assertion count and Runner export were not provided. Read-only verification independently confirmed two retained test obligations on one archived synthetic class with archived students: 1/2 eligible days, 60%, LKR 1200; 2/2 days, 100%, LKR 2000. One generation audit per obligation, total LKR 3200. Both monthly_fee_policies and fee_obligations have RLS enabled; anon SELECT and authenticated direct INSERT/UPDATE/DELETE denied. The retained synthetic data must not be modified or deleted. No real-student obligation observed in the verified count.

| Migration | Development version |
|---|---|
| Configurable policy and preview | 20261212102720 |
| Obligation schema | 20261212103508 |
| Confirmed generation | 20261214042932 |
| Outstanding query | 20261214044528 |

Security advisors still report authenticated GraphQL schema discoverability for 18 tables (not evidence of unauthorized row access), RLS-enabled private registration table with no policy (intentional client-deny design, review separately), and leaked-password protection disabled. [GraphQL advisor](https://supabase.com/docs/guides/database/database-linter?lint=0027_pg_graphql_authenticated_table_exposed), [password protection](https://supabase.com/docs/guides/auth/password-security#password-strength-and-leaked-password-protection). No claim of production readiness, load testing, parallel stress testing, or device acceptance. No database changes during final verification.

## Flutter / admin UI handoff (Ruwan)

Follow existing institute-scoped repositories and capability gating. These are proposed UI integration tasks, not completed frontend changes. Use signed-in user JWT and publishable key, never a service key. Owner administrators can configure and issue; PAYMENT_RECORD staff may preview and list only. Clear previous tenant state on switch/logout or permission change, discard late asynchronous results, and avoid logging student data or tokens. Financial writes online only; no optimistic success or offline queue for issuing obligations in this slice.

| Suggested operation | RPC | Input / output |
|---|---|---|
| Read policy | get_monthly_fee_policy | institute, optional class UUID (explicit null for institute), month_start; effective source/version, enabled, threshold and reduced rate |
| Save policy | set_monthly_fee_policy | institute, class UUID or null, effective_month, policy_mode, reduced_enabled, threshold_percent, reduced_percent; new version and resolved policy |
| Preview fee | monthly_fee_preview | institute, class, student, month_start; full preview JSON including status, policy, dates, counts and amount |
| Confirm issuance | generate_monthly_fee_obligation | same identity/month, unmodified confirmed_preview JSON and schedule_confirmed; CREATED / EXISTING / NO_ELIGIBLE_DAYS |
| List generated fees | list_fee_obligations | institute, from_month, to_month_exclusive, optional student/class, fee_filter, page_size and cursor; items, summary, has_more, next_cursor, balance_basis |

Exact request keys and responses: [policy and preview](monthly-fee-preview.md), [generation](fee-generation.md), [query](outstanding-fees.md). All endpoints under /rest/v1/rpc/. Use date-only strings in institute timezone; billing months YYYY-MM-01. Use fixed-point decimal/cents or decimal-safe display for monetary values, not independent client billing calculations.

### Suggested frontend implementation order

1. Owner fee policy settings: institute default and class override, show effective source, enabled switch, whole percentages 0–100, effective month, version history (owner RLS), explicit restore inheritance. Policy start must be prospective month boundary; versions append chronologically. Confirm before save; refresh on success and reconcile history if a timeout occurs. Defaults 50% threshold/60% reduced, full fee 100% for positive coverage above threshold, zero eligible dates no charge. Equality uses reduced rate. No backdating or editing existing policy versions.
2. Fee preview and issuance: select student/class/month, show distinct eligible scheduled dates, total dates, effective policy and amount. NO_SCHEDULE is not free; NO_ELIGIBLE_DAYS has no obligation. Owner confirms all intended sessions are present (manual attestation, not system proof of completeness). Send entire server preview unchanged with schedule_confirmed true. Disable duplicate taps. CREATED and EXISTING both present the immutable obligation; on uncertain network result query/replay identity before retry. Staff cannot generate. No batch issuance or future/backdated new issue.
3. Generated-fee screen: select month range up to 12 months, student/class, ALL/OUTSTANDING/OVERDUE/DUE_TODAY/UPCOMING/ZERO_FEE; default page size 50, maximum 100. Both cursor fields required for next page. Reset cursor when scope changes. Summary totals already cover all filtered rows, not just page. Use server as_of_date and due_status. Show historical archived records. No generated obligation does not mean the student owes zero.
4. Error and state handling: 42501 permission/session denied, 22023 invalid request; FEE_PREVIEW_CHANGED refresh/reconfirm, SCHEDULE_CONFIRMATION_REQUIRED confirm calendar, NO_SCHEDULE generate dated sessions first, BILLING_MONTH_NOT_CURRENT limit issuance, FEE_VERSION_POLICY_REQUIRED and LATE_JOIN_DUE_DATE_POLICY_REQUIRED explain blocked cases and refer to administrator. Do not offer bypass. Network uncertainty must not show success; no client direct table writes.
5. Add injectable typed repository tests, model decoding, role gating and widget tests; test state reset, stale results and pagination. Run flutter analyze and flutter test, then synthetic device acceptance. Do not create real obligations for UI tests.

## Explicit downstream boundaries

The outstanding query returns balance_basis GENERATED_OBLIGATIONS_ONLY and payments_supported false. Label it generated fees; do not enable payment recording, receipts, settled badges, QR card authorization or financial reporting as final receivables. PAY-03 must add atomic full cash settlement and allocation, then replace provisional balances with ledger-derived balances, preserving immutable obligation history and zero-fee semantics. PAY-04 will harden retries/concurrency. Discounts/waivers/adjustments, multiple fee versions within a month and late-join due dates are not silently decided by this handoff. Current generation blocks ambiguous fee versions and late-join deadlines; policy decisions remain before wider production release. The original SRS and external tracker are not edited by this documentation PR.

## Completion gate

PAY-02.5 user-reported hosted acceptance passed; PAY-02.6 verified by read-only inspection; PAY-02.7 handoff authored here, pending merge and frontend implementation. Once this documentation PR merges, close the core backend PAY-02 slice (with the above limitations), proceed with PAY-03, and coordinate the frontend handoff. No additional migration or production deployment is required for this documentation.
