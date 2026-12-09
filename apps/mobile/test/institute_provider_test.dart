import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:tuition_mobile_app/features/institute/data/institute_context_repository.dart';
import 'package:tuition_mobile_app/features/institute/data/models/institute_context.dart';
import 'package:tuition_mobile_app/features/institute/presentation/providers/institute_provider.dart';

class FakeSource implements InstituteContextSource {
  List<InstituteContext> items = [];
  Completer<List<InstituteContext>>? pending;
  bool fail = false;
  @override
  Future<List<InstituteContext>> load(String userId) async {
    if (fail) throw StateError('network');
    return pending == null ? items : await pending!.future;
  }
}

InstituteContext item(String id, {bool owner = true}) => InstituteContext(
  id: id, code: id, name: id, timezone: 'Asia/Colombo',
  membershipId: 'm$id',
  role: owner ? InstituteRole.ownerAdmin : InstituteRole.adminStaff,
  grants: {'REPORT_VIEW', 'STAFF_MANAGE'},
);

void main() {
  test('permissions deny unknown codes and staff owner-only powers', () {
    expect(item('a').hasPermission('STAFF_MANAGE'), isTrue);
    expect(item('a').hasPermission('UNKNOWN'), isFalse);
    final staff = item('b', owner: false);
    expect(staff.hasPermission('REPORT_VIEW'), isTrue);
    expect(staff.hasPermission('REPORT_EXPORT'), isFalse);
    expect(staff.hasPermission('STAFF_MANAGE'), isFalse);
  });

  test('select single, switch multiple, clear revoked access', () async {
    final source = FakeSource()..items = [item('a')];
    final provider = InstituteProvider(source);
    provider.bindUser('user');
    await provider.refresh();
    expect(provider.active?.id, 'a');
    source.items = [item('a'), item('b', owner: false)];
    await provider.refresh();
    provider.select('b');
    expect(provider.active?.isOwner, isFalse);
    provider.select('unknown');
    expect(provider.active?.id, 'b');
    source.items = [item('a')];
    await provider.refresh();
    expect(provider.active?.id, 'a');
    source.fail = true;
    await provider.refresh();
    expect(provider.active, isNull);
    expect(provider.state, InstituteLoadState.failed);
    provider.dispose();
  });

  test('late response cannot restore access after logout', () async {
    final source = FakeSource()..pending = Completer<List<InstituteContext>>();
    final provider = InstituteProvider(source);
    provider.bindUser('user');
    provider.bindUser(null);
    source.pending!.complete([item('a')]);
    await Future<void>.delayed(Duration.zero);
    expect(provider.active, isNull);
    expect(provider.institutes, isEmpty);
    provider.dispose();
  });
}
