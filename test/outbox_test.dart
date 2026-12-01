// Offline queue: nothing is lost without internet, rows upload in their
// latest state, and a change leaves the device only after the database took it.
import 'package:flutter_test/flutter_test.dart';
import 'package:messege_sender/data/local/outbox.dart';
import 'package:messege_sender/data/remote/sms_channel.dart';
import 'package:messege_sender/data/models.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('offline changes survive a restart and upload merged, in order', () async {
    final offline = Outbox(send: (_) async => throw Exception('no internet'), storageKey: 'q');
    await offline.add(
      DbOp.insert('campaigns', [
        {'id': 'c', 'state': 'running'},
      ]),
    );
    await offline.add(
      DbOp.insert('delivery_logs', [
        {'id': 'l', 'status': 'pending'},
      ]),
    );
    await offline.flush();
    await offline.add(DbOp.update('delivery_logs', 'l', {'status': 'sent', 'sender_number': '03001234567'}));
    await offline.flush();
    expect(offline.pending, 2);
    expect(offline.isUnsent('delivery_logs', 'l'), isTrue);
    offline.dispose();

    final sent = <DbOp>[];
    final online = Outbox(send: (op) async => sent.add(op), storageKey: 'q');
    await online.load();
    expect(await online.flush(), isTrue);
    expect(sent.map((o) => o.table), ['campaigns', 'delivery_logs']);
    expect(sent.last.rows.single, {'id': 'l', 'status': 'sent', 'sender_number': '03001234567'});
    expect((await SharedPreferences.getInstance()).getString('q'), isNull, reason: 'uploaded data is removed');
    online.dispose();
  });

  test('a refused change is set aside on the device and does not block the rest', () async {
    final errors = <Object>[];
    final sent = <String>[];
    final box = Outbox(
      send: (op) async {
        if (op.table == 'groups') throw const PostgrestException(message: 'duplicate', code: '23505');
        sent.add(op.table);
      },
      storageKey: 'q',
      onRejected: errors.add,
    );
    await box.add(
      DbOp.insert('groups', [
        {'id': 'g'},
      ]),
    );
    await box.add(
      DbOp.insert('contacts', [
        {'id': 'c'},
      ]),
    );
    await box.flush();
    expect(sent, ['contacts']);
    expect(errors, hasLength(1));
    expect((await SharedPreferences.getInstance()).getString('q'), contains('groups'));
    box.dispose();
  });

  test('server trouble is retried, a database without the migration still records the result', () {
    expect(Outbox.isRefusal(const PostgrestException(message: '', code: '503')), isFalse);
    expect(Outbox.isRefusal(const PostgrestException(message: '', code: 'PGRST301')), isFalse);
    final op = DbOp.update('delivery_logs', 'l', {'status': 'failed', 'reason': 'carrierRejected', 'error_code': 'x'});
    expect(op.forOldSchema('PGRST204')!.values, {'status': 'failed', 'reason': 'lowBalance'});
  });

  test('the radio result becomes the matching reason', () {
    expect(SmsSendResult.failReasonForCode('genericFailure:38'), FailReason.carrierRejected);
    expect(SmsSendResult.failReasonForCode('noService'), FailReason.noService);
    expect(SmsSendResult.failReasonForCode('radioOff'), FailReason.radioOff);
    expect(SmsSendResult.failReasonForCode('limitExceeded'), FailReason.deviceLimit);
    expect(SmsSendResult.failReasonForCode('timeout'), FailReason.timeout);
  });
}
