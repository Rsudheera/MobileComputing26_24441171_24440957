# MOB-15.2 — Read-only session attendance register

## Access

Open **Scan** (ATTENDANCE_RECORD only), choose institute class and dated session, then **View session register**. Uses the authenticated Supabase `get_session_attendance_register` RPC. PAYMENT_RECORD alone does not grant access. The selected institute/class/session is required and checked against every server response. No direct attendance table reads or writes.

## Current functionality

- Server-side case-insensitive student name/code search (max 120 characters, literal "%" and "_"). Explicit Search action avoids sending a request for every keystroke.
- Page size 50 with paired keyset cursor `after_student_code`/`after_student_id`; Load more retrieves the next page. Duplicate IDs are not displayed twice.
- Refresh clears loaded rows and restarts at the first page; changing search does the same. Responses from old requests or changed session/account are discarded; app backgrounding clears register data.
- Whole-register summary: roster, date-eligible, Present, Not marked, Absent; these totals are **not** derived from loaded pages or from the filtered search and are not an official attendance rate.
- Separate attendance status and **current** payment status: PAID, UNPAID, ZERO_FEE, NOT_GENERATED. Paid status does not authorize check-in, and no unpaid/zero-fee override is available.
- Recorded method/time and correction version when provided. Replaced/revoked QR cards do not erase a historical Present. For corrected records, original method/time remain original evidence.
- Cancelled/rescheduled sessions have unavailable registers with no denominator. Finalised sessions are available to read; no automatic Absent inferred from Not marked.
- QR attendance recording in MOB-15.1 remains a distinct action; register is read-only and suitable for reconciling uncertain network outcomes.

## Test and release acceptance

Run from `apps/mobile`: `flutter pub get`, `flutter analyze`, `flutter test`, `flutter run`.

Verify with a synthetic development institute and ATTENDANCE_RECORD user:
1. Choose a session, open register, verify roster/Present/Not marked/Absent totals and separate payment statuses.
2. Search name or code; use Search; clear search and refresh. Confirm literal percent/underscore semantics and >50 students pagination with last keyset cursor.
3. Verify cancelled/rescheduled no roster denominator, finalised register read, archived historical student and saved attendance after card replacement/revocation.
4. Record a QR attendance, return to register and refresh; confirm Present and original server timestamp. Disconnect during a QR write and use register to reconcile.
5. Switch tenant/account, deny permission and background app; old roster data must not be visible. No permission through PAYMENT_RECORD alone.
6. Confirm there are no manual marking, finalisation, correction, notification, or direct table write actions in this PR.

The backend uses an institute lock for a coherent **per-page** projection. Multiple pages are not one atomic historical snapshot. Changes while paging may shift counts or pages; refresh from the first page when attendance changes. Search results are only current and payment settlement is current, not historical payment-at-closure proof.

No Supabase migrations, financial fixtures, attendance mutations or notification delivery are introduced.
