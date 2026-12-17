# Incorrect test-payment support procedure — draft for owner approval

SRS PAY-06: no editing, deleting, refunding, reversing or replacing a payment in Phase 1. Before live financial use, owner and platform operator must approve this procedure and name responsible support contacts.

1. Stop collecting against the affected obligation if the outcome is uncertain; do not ask for the same cash again. Preserve the original request UUID and receipt number. Use existing payment recovery as the original collector for ambiguous submissions. NOT_FOUND is point-in-time, not proof no cash was received.
2. Owner creates a restricted support case with institute code, receipt number, transaction ID, collection date/time, collector membership ID, reported issue and relevant non-sensitive evidence. Do not include JWTs, passwords, QR tokens, raw contacts or unrelated student data. Use synthetic entries only during testing.
3. Authorized owner verifies receipt/details, allocations, cash count and audit evidence through read-only interfaces; record discrepancy, investigator, date and findings. Escalate permission conflicts or unreconciled ledger to authorized platform support through approved access; no routine cross-tenant access.
4. Preserve immutable transaction, allocations, card and notification history. Document resolution externally in restricted support record (no direct SQL repair). If a test entry is incorrect, retain it and label the case as test discrepancy; isolate test institutes from live reporting. If a live entry is incorrect, escalate and suspend affected processing until approved future financial correction policy exists. Never issue compensating fake cash, grant grace/credit or manipulate attendance.
5. Owner reviews and closes case only when evidence and permitted operational outcome are recorded. Review repeated incidents and reconcile cash/ledger reports. Approve retention/access rules before production.

Proposed procedure, not a deployed support-ticket module or approved refund workflow. Owner sign-off required before live financial use.
