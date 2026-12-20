import 'package:flutter_test/flutter_test.dart';
import 'package:paperdeck/features/push/push_notifications.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  test('concurrent deliveries claim an event once', () async {
    sqfliteFfiInit();
    final db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    addTearDown(db.close);
    await db.execute('CREATE TABLE seen (event TEXT UNIQUE)');
    expect(await Future.wait([claimEvent(db, 'a'), claimEvent(db, 'a')]), [
      true,
      false,
    ]);
    expect(await claimEvent(db, 'b'), isTrue);
  });
}
