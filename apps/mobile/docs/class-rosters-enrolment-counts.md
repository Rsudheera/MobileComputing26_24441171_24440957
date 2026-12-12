# MOB-12.2 — Class rosters and student enrolment counts

This Flutter slice uses the deployed ENR-02.2 `class_roster` and extended `student_directory` RPCs. Class roster appears only when the current institute member has ENROLMENT_MANAGE; class catalogue remains accessible according to existing permissions. Server RLS and RPC checks remain authoritative.

Class detail now shows roster coverage at a selected institute-local YYYY-MM-DD date, literal search by student code or name, and paginated rows using the server's next_after_code unchanged. Search, class, tenant and date changes reset cursor and discard stale responses. Rows show student code, current name, archived flag, stored status, start date and exclusive end date. A future-withdrawn period can still appear because status and coverage differ. No attendance, payments, contact data or fees are inferred. Historical rosters may include archived students or classes; names/codes reflect current records, not a historical snapshot.

Student directory/list/detail shows current_class_count and upcoming_class_count from the server. Both are distinct-class counts based on institute-local today, not an attendance, payment or roster total. Null configured_purposes still means recipient summary unauthorized. This PR adds no backend writes or schema changes, and preserves MOB-12.1 enrolment lifecycle.

Run `flutter analyze` and `flutter test`. Verify on development with synthetic data: distinct rosters for two classes, future withdrawal coverage before/at cutoff, archived historical student, as-of date search and cursor resets, 50+ page, separate current/upcoming counts, staff without ENROLMENT_MANAGE, institute switching and network failures.
