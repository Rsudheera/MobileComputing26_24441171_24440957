# MOB-10.1 Teacher management

Owner-only More > Teachers. Uses tenant-scoped teachers SELECT, 200-row teacher_code cursor pages, and teacher_operation CREATE_TEACHER, UPDATE_TEACHER, ARCHIVE_TEACHER. Full replacement sends all editable fields. Optional subjects are represented as an empty array when blank. No direct writes, automatic write retries, offline storage, or teacher login. Backend validates and audits mutations. Refresh after every attempted write; ambiguous failures require checking the directory before retrying. Assignments are MOB-10.2; archive guard is enforced by server.

## Verification
Run flutter pub get, flutter analyze, flutter test from apps/mobile. With synthetic owner data test create, search by code/name/subject, active/archive/all filters, edit including clearing optional contacts, duplicate code, local/international phone, archive confirmation and archived read-only details. Test archive rejection for a teacher with current/future assignments, staff navigation denial, tenant switching and logout, network failure and retry. Regress class modules. No live data until security acceptance. Flutter and hosted tests were not run by the implementation agent.
